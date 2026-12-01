import Foundation

public struct RecognizedLine: Codable, Sendable, Equatable {
    public let text: String
    public let confidence: Float
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
}


public enum PageStage: String, Codable, Equatable, Sendable {
    case pending, running, completed, failed
}

public struct CapturedPage: Codable, Equatable, Sendable {
    public let id: UUID
    public var photos: PageStage = .pending
    public var ocr: PageStage = .pending
    public var recognizedLines: [RecognizedLine] = []
    public var photoError: String?
    public var ocrError: String?

    public init(id: UUID) { self.id = id }
}

public enum CapturePipelineError: Error, Sendable {
    case invalidFile, alreadyProcessing, invalidJournal
}

/// One actor owns the per-photo journal. The original image is never deleted
/// here. An interrupted Photos operation must be checked before manual retry
/// because Photos and our journal cannot commit in a single transaction.
public actor CapturePipeline {
    public typealias SavePhoto = @Sendable (URL) async throws -> Void
    public typealias Recognize = @Sendable (URL) async throws -> [RecognizedLine]

    private let directory: URL
    private let savePhoto: SavePhoto
    private let recognize: Recognize
    private var inFlight: Set<UUID> = []

    public init(directory: URL, savePhoto: @escaping SavePhoto,
                recognize: @escaping Recognize) {
        self.directory = directory.standardizedFileURL
        self.savePhoto = savePhoto
        self.recognize = recognize
    }

    private func imageURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
    }

    private func journalURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    public func record(for id: UUID) throws -> CapturedPage {
        let url = journalURL(id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return CapturedPage(id: id)
        }
        let page = try JSONDecoder().decode(CapturedPage.self, from: Data(contentsOf: url))
        guard page.id == id else { throw CapturePipelineError.invalidJournal }
        return page
    }

    private func persist(_ page: CapturedPage) throws {
        try JSONEncoder().encode(page).write(to: journalURL(page.id), options: .atomic)
    }

    private enum Completion: Sendable {
        case photos(Result<Void, any Error>)
        case ocr(Result<[RecognizedLine], any Error>)
    }

    /// Safe initial processing or resume of unstarted work. OCR is safe to
    /// retry after interruption; Photos retries require an explicit decision.
    public func process(file: URL, retryPhotos: Bool = false,
                        retryOCR: Bool = false) async throws -> CapturedPage {
        guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
              file.standardizedFileURL == imageURL(id),
              FileManager.default.fileExists(atPath: file.path) else {
            throw CapturePipelineError.invalidFile
        }
        guard inFlight.insert(id).inserted else { throw CapturePipelineError.alreadyProcessing }
        defer { inFlight.remove(id) }
        var page = try record(for: id)
        let doPhotos = page.photos == .pending ||
            (retryPhotos && (page.photos == .failed || page.photos == .running))
        let doOCR = page.ocr == .pending || page.ocr == .running ||
            (retryOCR && page.ocr == .failed)
        if doPhotos { page.photos = .running; page.photoError = nil }
        if doOCR { page.ocr = .running; page.ocrError = nil }
        try persist(page)

        try await withThrowingTaskGroup(of: Completion.self) { group in
            if doPhotos {
                group.addTask { [savePhoto] in
                    do { try await savePhoto(file); return .photos(.success(())) }
                    catch { return .photos(.failure(error)) }
                }
            }
            if doOCR {
                group.addTask { [recognize] in
                    do { return .ocr(.success(try await recognize(file))) }
                    catch { return .ocr(.failure(error)) }
                }
            }
            for try await completion in group {
                switch completion {
                case .photos(.success):
                    page.photos = .completed
                case .photos(.failure(let error)):
                    page.photos = .failed
                    page.photoError = error.localizedDescription
                case .ocr(.success(let lines)):
                    page.ocr = .completed
                    page.recognizedLines = lines
                case .ocr(.failure(let error)):
                    page.ocr = .failed
                    page.ocrError = error.localizedDescription
                }
                try persist(page)
            }
        }
        return page
    }

    /// Discover originals even if a crash happened before journal creation.
    public func originals() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

#if os(iOS)
public extension CapturePipeline {
    static func apple(directory: URL) -> CapturePipeline {
        CapturePipeline(directory: directory,
                        savePhoto: { try await LocalPhotoLibrary.saveOriginal(at: $0) },
                        recognize: { try await LocalTextRecognizer.recognize(file: $0) })
    }
}
#endif
