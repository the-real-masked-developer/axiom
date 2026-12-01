import Foundation

/// Store preferences in app-private storage; callers decide when to persist.
public actor PreferencesStore {
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    public func load() throws -> CapturePreferences {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return CapturePreferences()
        }
        return try JSONDecoder().decode(CapturePreferences.self, from: Data(contentsOf: file))
    }

    public func save(_ preferences: CapturePreferences) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(preferences).write(to: file, options: .atomic)
    }
}
