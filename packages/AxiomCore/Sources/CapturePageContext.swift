import Foundation

public enum DraftAssemblyError: Error, Equatable, Sendable {
    case invalidContext, invalidDraft, invalidPageOrder
}

/// Written at capture time, not inferred from OCR completion or file timestamps.
public struct CapturePageContext: Codable, Equatable, Sendable {
    public let pageID: UUID
    public let sessionID: UUID
    public let sequence: Int
    public let mode: CaptureMode

    public init(pageID: UUID, sessionID: UUID, sequence: Int, mode: CaptureMode) {
        self.pageID = pageID
        self.sessionID = sessionID
        self.sequence = sequence
        self.mode = mode
    }

    public func validate() throws {
        guard sequence >= 0,
              mode != .singlePage || (sequence == 0 && sessionID == pageID)
        else { throw DraftAssemblyError.invalidContext }
    }

    private static func metadataURL(for photo: URL) -> URL {
        photo.deletingPathExtension().appendingPathExtension("capture.json")
    }

    public func save(beside photo: URL) throws {
        try validate()
        guard UUID(uuidString: photo.deletingPathExtension().lastPathComponent) == pageID
        else { throw DraftAssemblyError.invalidContext }
        try JSONEncoder().encode(self).write(to: Self.metadataURL(for: photo), options: .atomic)
    }

    public static func load(beside photo: URL) throws -> CapturePageContext? {
        let url = metadataURL(for: photo)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let context = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try context.validate()
        guard UUID(uuidString: photo.deletingPathExtension().lastPathComponent) == context.pageID
        else { throw DraftAssemblyError.invalidContext }
        return context
    }
}
