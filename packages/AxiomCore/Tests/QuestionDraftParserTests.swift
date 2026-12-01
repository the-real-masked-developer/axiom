import Foundation
import Testing
@testable import AxiomCore

struct QuestionDraftParserTests {
    private func page(_ lines: [String]) -> CapturedPage {
        var page = CapturedPage(id: UUID())
        page.ocr = .completed
        page.recognizedLines = lines.map {
            RecognizedLine(text: $0, confidence: 1, x: 0, y: 0, width: 1, height: 0.1)
        }
        return page
    }

    @Test func separatesNumberedPromptsAndChoicesWithoutAssumingCompleteness() throws {
        let source = page(["1. Choose a prime.", "A. Four", "B. Five",
                           "2. Explain why ice floats."])
        let archive = QuestionDraftParser.archive(for: source)
        try archive.validate()
        #expect(archive.entries.count == 2)
        #expect(archive.entries[0].question.originalNumber == "1")
        #expect(archive.entries[0].question.originalText == "1. Choose a prime.")
        #expect(archive.entries[0].question.choices.map(\.text) == ["Four", "Five"])
        #expect(archive.entries[1].question.originalText == "2. Explain why ice floats.")
        #expect(archive.entries.allSatisfy { !$0.question.isComplete && $0.correction == nil })
        #expect(QuestionDraftParser.archive(for: source) == archive)
    }

    @Test func preservesAmbiguousWrappedOptionsAndLeadingFragment() throws {
        let source = page(["continued from previous page", "3. Select all:",
                           "A. A long option", "continued text", "B. Other"])
        let archive = QuestionDraftParser.archive(for: source)
        try archive.validate()
        #expect(archive.entries.count == 2)
        #expect(archive.entries[0].question.originalText == "continued from previous page")
        #expect(archive.entries[1].question.choices.isEmpty)
        #expect(archive.entries[1].question.originalText.contains("continued text"))
    }

    @Test func keepsUnnumberedAndDuplicateLabelsWithoutInventingStructure() throws {
        let source = page(["What is this?", "A. One", "A. Two"])
        let archive = QuestionDraftParser.archive(for: source)
        try archive.validate()
        #expect(archive.entries.count == 1)
        #expect(archive.entries[0].question.choices.isEmpty)
        #expect(archive.entries[0].question.originalText == "What is this?\nA. One\nA. Two")
    }
}
