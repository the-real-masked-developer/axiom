import Foundation

public enum CatalogError: Error, Equatable, Sendable {
    case unsupportedVersion, invalidRevision, conflictingRevision, revisionExhausted
    case questionChanged, conflictingCorrection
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
    // Optional for compatibility with existing local catalogs and watch replicas.
    private var draftPageOrder: [UUID: [UUID: Int]]?

    public init() {
        schemaVersion = 1
        sessions = []
        draftPageOrder = nil
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw CatalogError.unsupportedVersion }
        guard Set(sessions.map(\.archive.sessionID)).count == sessions.count else {
            throw ArchiveError.invalidSession
        }
        for snapshot in sessions {
            try snapshot.validate()
        }
        for (sessionID, order) in draftPageOrder ?? [:] {
            guard let snapshot = snapshot(for: sessionID),
                  order.values.allSatisfy({ $0 >= 0 }),
                  Set(order.values).count == order.count,
                  snapshot.archive.entries.allSatisfy({ entry in
                      entry.question.pageIDs.count == 1 &&
                      entry.question.pageIDs.allSatisfy { order[$0] != nil }
                  }) else { throw DraftAssemblyError.invalidPageOrder }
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

    /// Atomically append a page draft, ordered by capture sequence rather than
    /// OCR completion time. Never replace a previously published page or answer.
    public mutating func appendDraftPage(_ page: CorrectionArchive,
                                         context: CapturePageContext) throws -> SessionSnapshot {
        try context.validate()
        try page.validate()
        guard page.sessionID == context.pageID, !page.entries.isEmpty,
              page.entries.allSatisfy({
                  $0.question.pageIDs == [context.pageID] &&
                  !$0.question.isComplete && $0.correction == nil
              }) else { throw DraftAssemblyError.invalidDraft }
        var orders = draftPageOrder ?? [:]
        var order = orders[context.sessionID] ?? [:]
        let previous = snapshot(for: context.sessionID)
        if let oldSequence = order[context.pageID] {
            guard oldSequence == context.sequence, let previous else {
                throw DraftAssemblyError.invalidPageOrder
            }
            return previous
        }
        guard !order.values.contains(context.sequence),
              previous == nil || !order.isEmpty,
              !orders.contains(where: { $0.key != context.sessionID && $0.value[context.pageID] != nil })
        else { throw DraftAssemblyError.invalidPageOrder }
        order[context.pageID] = context.sequence
        let all = (previous?.archive.entries ?? []) + page.entries
        guard all.allSatisfy({ $0.question.pageIDs.count == 1 && order[$0.question.pageIDs[0]] != nil })
        else { throw DraftAssemblyError.invalidPageOrder }
        let sorted = all.sorted { lhs, rhs in
            let l = order[lhs.question.pageIDs[0]]!
            let r = order[rhs.question.pageIDs[0]]!
            return l == r ? lhs.question.position < rhs.question.position : l < r
        }
        let entries = sorted.enumerated().map { position, entry in
            let q = entry.question
            return SessionEntry(
                question: Question(id: q.id, sessionID: context.sessionID,
                                   position: position, originalNumber: q.originalNumber,
                                   pageIDs: q.pageIDs, originalText: q.originalText,
                                   kind: q.kind, choices: q.choices, isComplete: q.isComplete),
                correction: entry.correction
            )
        }
        let archive = CorrectionArchive(sessionID: context.sessionID, entries: entries)
        // Apply both changes on a temporary catalog, so errors cannot partially mutate self.
        var candidate = self
        let result = try candidate.publish(archive)
        orders[context.sessionID] = order
        candidate.draftPageOrder = orders
        try candidate.validate()
        self = candidate
        return result
    }

    /// Apply an answer against the current question content, not a stale archive.
    /// The position may change when an earlier page arrives; identity and text may not.
    public mutating func recordCorrection(_ correction: Correction,
                                          for expected: Question) throws -> SessionSnapshot {
        guard let current = snapshot(for: expected.sessionID),
              let index = current.archive.entries.firstIndex(where: { $0.question.id == expected.id })
        else { throw CatalogError.questionChanged }
        let entry = current.archive.entries[index]
        let q = entry.question
        guard q.id == expected.id, q.sessionID == expected.sessionID,
              q.originalNumber == expected.originalNumber, q.pageIDs == expected.pageIDs,
              q.originalText == expected.originalText, q.kind == expected.kind,
              q.choices == expected.choices, q.isComplete == expected.isComplete
        else { throw CatalogError.questionChanged }
        try correction.validate(for: q)
        if let existing = entry.correction {
            guard existing == correction else { throw CatalogError.conflictingCorrection }
            return current
        }
        var entries = current.archive.entries
        entries[index] = SessionEntry(question: q, correction: correction)
        return try publish(CorrectionArchive(sessionID: expected.sessionID, entries: entries))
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

    public func appendDraftPage(_ page: CorrectionArchive,
                                context: CapturePageContext) throws -> SessionSnapshot {
        var catalog = try load()
        let previous = catalog
        let result = try catalog.appendDraftPage(page, context: context)
        if catalog != previous { try save(catalog) }
        return result
    }

    public func recordCorrection(_ correction: Correction,
                                 for question: Question) throws -> SessionSnapshot {
        var catalog = try load()
        let previous = catalog
        let result = try catalog.recordCorrection(correction, for: question)
        if catalog != previous { try save(catalog) }
        return result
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
