#if os(iOS) || os(watchOS)
import Foundation
@preconcurrency import WatchConnectivity

public enum WatchTransportEvent: Sendable {
    case activated
    case catalogChanged
    case queued(sessionID: UUID, revision: UInt64)
    case acknowledged(sessionID: UUID, revision: UInt64)
    case failure(String)
}

public enum WatchTransportError: Error, Sendable {
    case unsupported, notOriginatingDevice
}

/// Initial phone-to-paired-watch transport. One instance owns WCSession per app.
/// Durable outbox files are retained until an application-level acknowledgement.
/// The transport never changes UI navigation or sends photos or API credentials.
public final class PairedWatchTransport: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "axiom.watch.transport")
    private let store: SessionCatalogStore
    private let directory: URL
    private let event: @Sendable (WatchTransportEvent) -> Void
    private var attempted: Set<String> = []
    private var acknowledged: [UUID: UInt64] = [:]
    private let ackType = "axiom.snapshot.ack.v1"

    public init(store: SessionCatalogStore, outbox: URL,
                event: @escaping @Sendable (WatchTransportEvent) -> Void) {
        self.store = store
        self.directory = outbox
        self.event = event
        super.init()
    }

    public func activate() {
        queue.async { [self] in
            guard WCSession.isSupported() else {
                event(.failure("WatchConnectivity indisponible sur cet appareil."))
                return
            }
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// The caller publishes to its catalog first. Recovery of a crash between
    /// catalog publication and enqueue requires replaying the catalog on launch.
    public func enqueue(_ snapshot: SessionSnapshot) async throws {
        #if os(iOS)
        let bytes = try SyncPacket(snapshot: snapshot).encoded()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = fileURL(sessionID: snapshot.archive.sessionID, revision: snapshot.revision)
                    if FileManager.default.fileExists(atPath: url.path) {
                        let existing = try Data(contentsOf: url)
                        guard try SyncPacket.decode(existing).snapshot == snapshot else {
                            throw CatalogError.conflictingRevision
                        }
                    } else {
                        try bytes.write(to: url, options: .atomic)
                    }
                    event(.queued(sessionID: snapshot.archive.sessionID, revision: snapshot.revision))
                    flush()
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
        #else
        throw WatchTransportError.notOriginatingDevice
        #endif
    }

    /// Re-attempt persisted pending snapshots on foreground activation/reconnection.
    /// No tight-loop retry. An app-level recovery policy can invoke this later.
    public func retryPending() {
        queue.async { [self] in
            attempted.removeAll()
            flush()
        }
    }

    private func fileURL(sessionID: UUID, revision: UInt64) -> URL {
        directory.appendingPathComponent("\(sessionID.uuidString)-\(revision).json")
    }

    private func flush() {
        #if os(iOS)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
                .filter { $0.pathExtension == "json" }
            let outstanding = Set(session.outstandingFileTransfers.compactMap {
                $0.file.metadata?["packetID"] as? String
            })
            for file in files {
                let key = file.lastPathComponent
                let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard length > 0, length <= SyncPacket.maximumBytes else {
                    event(.failure("Paquet de synchronisation invalide."))
                    continue
                }
                let data = try Data(contentsOf: file)
                let snapshot = try SyncPacket.decode(data).snapshot
                if let revision = acknowledged[snapshot.archive.sessionID], revision >= snapshot.revision {
                    if !outstanding.contains(key) { try FileManager.default.removeItem(at: file) }
                    continue
                }
                guard !outstanding.contains(key), !attempted.contains(key) else { continue }
                attempted.insert(key)
                // Small immediate message + durable file backup. The internal cap
                // is conservative; actual WCSession limits must be tested on hardware.
                if session.isReachable, data.count <= 32 * 1024 {
                    session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
                }
                session.transferFile(file, metadata: ["packetID": key])
            }
        } catch { event(.failure("Synchronisation : \(error.localizedDescription)")) }
        #endif
    }

    private func receive(_ data: Data) {
        #if os(watchOS)
        do {
            let snapshot = try SyncPacket.decode(data).snapshot
            Task { [self] in
                do {
                    let result = try await store.receive(snapshot)
                    if result == .applied { event(.catalogChanged) }
                    // Ack only after validation and successful durable merge,
                    // or proof that this revision is already persisted/superseded.
                    queue.async { [self] in
                        guard WCSession.default.activationState == .activated else { return }
                        WCSession.default.transferUserInfo([
                            "type": ackType,
                            "sessionID": snapshot.archive.sessionID.uuidString,
                            "revision": String(snapshot.revision)
                        ])
                    }
                } catch { event(.failure("Correction non enregistrée : \(error.localizedDescription)")) }
            }
        } catch { event(.failure("Correction reçue invalide.")) }
        #endif
    }
}

extension PairedWatchTransport: WCSessionDelegate {
    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                        error: (any Error)?) {
        if let error { event(.failure(error.localizedDescription)) }
        if activationState == .activated {
            event(.activated)
            retryPending()
        }
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { retryPending() }
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        receive(messageData)
    }

    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // WCSession owns the temporary file; read it before returning.
        do {
            let size = try file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= SyncPacket.maximumBytes else { throw SyncPacketError.packetTooLarge }
            receive(try Data(contentsOf: file.fileURL))
        } catch { event(.failure("Fichier reçu invalide : \(error.localizedDescription)")) }
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        #if os(iOS)
        guard userInfo["type"] as? String == ackType,
              let raw = userInfo["sessionID"] as? String, let id = UUID(uuidString: raw),
              let revisionString = userInfo["revision"] as? String,
              let revision = UInt64(revisionString), revision > 0 else { return }
        queue.async { [self] in
            // Do not accept an arbitrary ack beyond any locally staged revision.
            guard FileManager.default.fileExists(atPath: fileURL(sessionID: id, revision: revision).path)
                    || (acknowledged[id] ?? 0) >= revision else { return }
            acknowledged[id] = max(acknowledged[id] ?? 0, revision)
            event(.acknowledged(sessionID: id, revision: revision))
            flush()
        }
        #endif
    }

    public func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer,
                        error: (any Error)?) {
        if let error { event(.failure("Transfert non terminé : \(error.localizedDescription)")) }
        // Transport completion is not an application-level acknowledgement.
        queue.async { [self] in flush() }
    }

    #if os(iOS)
    public func sessionDidBecomeInactive(_ session: WCSession) {}

    public func sessionDidDeactivate(_ session: WCSession) {
        queue.async { [self] in
            attempted.removeAll()
            acknowledged.removeAll()
            WCSession.default.activate()
        }
    }
    #endif
}
#endif
