import Foundation

public enum CatalogError: Error, Equatable, Sendable {
    case unsupportedVersion, invalidRevision, conflictingRevision, revisionExhausted
}

/// One authoritative writer per session; a replica accepts strictly newer snapshots.
/// A session created on another device must have its own identifier.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    public let revision: UInt64
    public let archive: CorrectionArchive

    public init(revision: UInt64, archive: CorrectionArchive) {
        self.revision = revision
        self.archive = archive
    }

    public func validate() throws {
        guard revision > 0 else { throw CatalogError.invalidRevision }
        try archive.validate()
    }
}

public enum MergeOutcome: Equatable, Sendable {
    case applied, duplicate, stale
}

public struct SessionCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public private(set) var sessions: [SessionSnapshot]

    public init() {
        schemaVersion = 1
        sessions = []
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw CatalogError.unsupportedVersion }
        guard Set(sessions.map(\.archive.sessionID)).count == sessions.count else {
            throw ArchiveError.invalidSession
        }
        for snapshot in sessions {
            try snapshot.validate()
        }
    }

    public func snapshot(for id: UUID) -> SessionSnapshot? {
        sessions.first { $0.archive.sessionID == id }
    }

    @discardableResult
    public mutating func merge(_ incoming: SessionSnapshot) throws -> MergeOutcome {
        try incoming.validate()
        if let index = sessions.firstIndex(where: { $0.archive.sessionID == incoming.archive.sessionID }) {
            let existing = sessions[index]
            if incoming.revision < existing.revision { return .stale }
            if incoming.revision == existing.revision {
                guard incoming == existing else { throw CatalogError.conflictingRevision }
                return .duplicate
            }
            sessions[index] = incoming
        } else {
            sessions.append(incoming)
        }
        return .applied
    }

    /// Called only by the originating writer; replicas must use merge instead.
    public mutating func publish(_ archive: CorrectionArchive) throws -> SessionSnapshot {
        let previous = snapshot(for: archive.sessionID)?.revision ?? 0
        guard previous < UInt64.max else { throw CatalogError.revisionExhausted }
        let next = SessionSnapshot(revision: previous + 1, archive: archive)
        try merge(next)
        return next
    }
}

/// A single actor owns the file and performs read/merge/write without suspension.
/// A failed write does not acknowledge the incoming revision.
public actor SessionCatalogStore {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func load() throws -> SessionCatalog {
        guard FileManager.default.fileExists(atPath: file.path) else { return SessionCatalog() }
        let catalog = try JSONDecoder().decode(SessionCatalog.self, from: Data(contentsOf: file))
        try catalog.validate()
        return catalog
    }

    public func publish(_ archive: CorrectionArchive) throws -> SessionSnapshot {
        var catalog = try load()
        let snapshot = try catalog.publish(archive)
        try save(catalog)
        return snapshot
    }

    @discardableResult
    public func receive(_ snapshot: SessionSnapshot) throws -> MergeOutcome {
        var catalog = try load()
        let result = try catalog.merge(snapshot)
        if result == .applied { try save(catalog) }
        return result
    }

    private func save(_ catalog: SessionCatalog) throws {
        try catalog.validate()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(catalog).write(to: file, options: .atomic)
    }
}
