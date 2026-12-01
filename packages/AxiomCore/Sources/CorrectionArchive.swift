import Foundation

public enum ArchiveError: Error, Equatable, Sendable {
    case unsupportedVersion, invalidSession, duplicateQuestion
}

public struct CorrectionArchive: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let sessionID: UUID
    public let entries: [SessionEntry]

    public init(sessionID: UUID, entries: [SessionEntry]) {
        self.schemaVersion = 1
        self.sessionID = sessionID
        self.entries = entries.sorted { $0.question.position < $1.question.position }
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw ArchiveError.unsupportedVersion }
        guard Set(entries.map(\.question.id)).count == entries.count,
              Set(entries.map(\.question.position)).count == entries.count else {
            throw ArchiveError.duplicateQuestion
        }
        for entry in entries {
            guard entry.question.sessionID == sessionID else { throw ArchiveError.invalidSession }
            try entry.question.validate()
            try entry.correction?.validate(for: entry.question)
        }
    }
}

/// Single writer, atomic file replacement. A corrupt file is reported, not overwritten
/// by a silent empty fallback. Callers must choose an appropriate private directory.
public actor CorrectionArchiveStore {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func save(_ archive: CorrectionArchive) throws {
        try archive.validate()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(archive)
        try data.write(to: file, options: .atomic)
    }

    public func load() throws -> CorrectionArchive? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let archive = try JSONDecoder().decode(CorrectionArchive.self, from: Data(contentsOf: file))
        try archive.validate()
        return archive
    }
}
