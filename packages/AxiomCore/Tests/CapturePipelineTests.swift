import Foundation
import Testing
@testable import AxiomCore

private enum FixtureFailure: Error { case expected }

private actor CallCounter {
    var count = 0
    func increment() { count += 1 }
}

struct CapturePipelineTests {
    @Test func photosFailureDoesNotPreventOCRAndOriginalSurvives() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let file = dir.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
        try Data([1, 2, 3]).write(to: file)
        let calls = CallCounter()
        let line = RecognizedLine(text: "Example", confidence: 1, x: 0, y: 0, width: 1, height: 1)
        let pipeline = CapturePipeline(directory: dir, savePhoto: { _ in
            await calls.increment()
            throw FixtureFailure.expected
        }, recognize: { _ in [line] })
        let first = try await pipeline.process(file: file)
        #expect(first.photos == .failed)
        #expect(first.ocr == .completed)
        #expect(first.recognizedLines == [line])
        #expect(FileManager.default.fileExists(atPath: file.path))
        let second = try await pipeline.process(file: file)
        #expect(second == first)
        let count = await calls.count
        #expect(count == 1)
        let restored = try await CapturePipeline(directory: dir, savePhoto: { _ in },
                                                recognize: { _ in [] }).record(for: id)
        #expect(restored == first)
    }

    @Test func OCRFailureDoesNotPreventPhotosAndCompletedSaveIsNotRepeated() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        try Data([1]).write(to: file)
        let calls = CallCounter()
        let pipeline = CapturePipeline(directory: dir, savePhoto: { _ in await calls.increment() },
                                       recognize: { _ in throw FixtureFailure.expected })
        let first = try await pipeline.process(file: file)
        #expect(first.photos == .completed)
        #expect(first.ocr == .failed)
        let second = try await pipeline.process(file: file, retryPhotos: true, retryOCR: true)
        #expect(second.photos == .completed)
        let count = await calls.count
        #expect(count == 1)
    }
}
