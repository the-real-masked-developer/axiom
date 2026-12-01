import Foundation
import Testing
@testable import AxiomCore

struct DraftAssemblyTests {
    private func draft(_ id: UUID, text: String) -> CorrectionArchive {
        var page = CapturedPage(id: id)
        page.ocr = .completed
        page.recognizedLines = [
            .init(text: text, confidence: 1, x: 0, y: 0, width: 1, height: 1)
        ]
        return QuestionDraftParser.archive(for: page)
    }

    @Test func lateFirstPageKeepsStableQuestionIDsAndOriginalOrder() throws {
        let session = UUID(), first = UUID(), second = UUID()
        let a = draft(first, text: "1. Explain ice.")
        let b = draft(second, text: "2. Explain water.")
        var catalog = SessionCatalog()
        let secondContext = CapturePageContext(pageID: second, sessionID: session, sequence: 1, mode: .multiPage)
        let firstContext = CapturePageContext(pageID: first, sessionID: session, sequence: 0, mode: .multiPage)
        let early = try catalog.appendDraftPage(b, context: secondContext)
        let complete = try catalog.appendDraftPage(a, context: firstContext)
        #expect(early.revision == 1)
        #expect(complete.revision == 2)
        #expect(complete.archive.entries.map(\.question.id) == [a.entries[0].question.id, b.entries[0].question.id])
        #expect(complete.archive.entries.map(\.question.position) == [0, 1])
        #expect(complete.archive.entries.allSatisfy { !$0.question.isComplete && $0.correction == nil })
        let duplicate = try catalog.appendDraftPage(b, context: secondContext)
        #expect(duplicate == complete)
        try catalog.validate()
    }

    @Test func pageOrderSurvivesReopeningAndRejectsOrdinalCollision() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("catalog.json")
        let session = UUID(), a = UUID(), b = UUID()
        let first = CapturePageContext(pageID: a, sessionID: session, sequence: 0, mode: .liveSession)
        let second = CapturePageContext(pageID: b, sessionID: session, sequence: 0, mode: .liveSession)
        let saved = try await SessionCatalogStore(file: file).appendDraftPage(draft(a, text: "1. Define A."), context: first)
        let reopened = SessionCatalogStore(file: file)
        do {
            _ = try await reopened.appendDraftPage(draft(b, text: "2. Define B."), context: second)
            Issue.record("Duplicate sequence accepted")
        } catch {
            #expect(error as? DraftAssemblyError == .invalidPageOrder)
        }
        let catalog = try await reopened.load()
        #expect(catalog.snapshot(for: session) == saved)
    }

    @Test func metadataRoundTripAndLegacyAbsence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let photo = dir.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
        #expect(try CapturePageContext.load(beside: photo) == nil)
        let context = CapturePageContext(pageID: id, sessionID: UUID(), sequence: 5, mode: .multiPage)
        try context.save(beside: photo)
        #expect(try CapturePageContext.load(beside: photo) == context)
    }

    @Test func legacyCatalogDecodesWithoutPageMetadata() throws {
        let data = Data(#"{"schemaVersion":1,"sessions":[]}"#.utf8)
        let catalog = try JSONDecoder().decode(SessionCatalog.self, from: data)
        try catalog.validate()
        #expect(catalog.sessions.isEmpty)
    }
}
