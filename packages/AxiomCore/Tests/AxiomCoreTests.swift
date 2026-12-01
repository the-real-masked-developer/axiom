import Foundation
import Testing
@testable import AxiomCore

struct AxiomCoreTests {
    private func question(
        session: UUID = UUID(), position: Int = 0, complete: Bool = true
    ) -> Question {
        Question(
            sessionID: session, position: position, originalNumber: "7",
            pageIDs: [UUID()], originalText: "Choose the prime number.",
            kind: .singleChoice,
            choices: [.init(label: "A", text: "4"), .init(label: "B", text: "5")],
            isComplete: complete
        )
    }

    private func correction(for q: Question, labels: [String] = ["B"]) -> Correction {
        Correction(questionID: q.id, status: .proposed, selectedLabels: labels,
                   answer: "B. 5", explanation: "Five has exactly two positive divisors.")
    }

    @Test func preservesOriginalQuestionThroughSerialization() throws {
        let q = question()
        let decoded = try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(q))
        #expect(decoded == q)
        #expect(decoded.originalNumber == "7")
    }

    @Test func rejectsUnknownOrMultipleSingleChoiceLabels() throws {
        let q = question()
        #expect(throws: ValidationError.invalidChoices) {
            try correction(for: q, labels: ["C"]).validate(for: q)
        }
        #expect(throws: ValidationError.invalidChoices) {
            try correction(for: q, labels: ["A", "B"]).validate(for: q)
        }
    }

    @Test func incompleteQuestionCannotBeAnswered() async throws {
        let q = question(complete: false)
        #expect(throws: ValidationError.incompleteQuestion) {
            try correction(for: q).validate(for: q)
        }
        let result = try await MockCorrectionEngine().correct(q)
        #expect(result.status == .insufficientInformation)
        #expect(result.selectedLabels.isEmpty)
        try result.validate(for: q)
    }

    @Test func openAnswerDoesNotRequireChoiceLabels() throws {
        let q = Question(
            sessionID: UUID(), position: 0, pageIDs: [UUID()],
            originalText: "Explain why ice floats.", kind: .open, isComplete: true
        )
        let c = Correction(questionID: q.id, status: .proposed, answer: "Ice is less dense than liquid water.",
                           explanation: "Hydrogen bonding creates a more open crystal lattice.")
        try c.validate(for: q)
    }

    @Test func corroboratedStatusRequiresReference() throws {
        let q = question()
        let c = Correction(questionID: q.id, status: .corroborated, selectedLabels: ["B"],
                           answer: "B. 5", explanation: "Prime number.")
        #expect(throws: ValidationError.missingEvidence) { try c.validate(for: q) }
    }

    @Test func mockDoesNotInventMissingAnswer() async throws {
        let q = question()
        let result = try await MockCorrectionEngine().correct(q)
        #expect(result.status == .insufficientInformation)
        #expect(result.answer.isEmpty)
        let fixture = correction(for: q)
        let matched = try await MockCorrectionEngine(fixtures: [q.id: fixture]).correct(q)
        #expect(matched == fixture)
    }

    @Test func sessionOrdersOutOfOrderCorrectionsAndDeduplicatesRegistration() async throws {
        let id = UUID()
        let session = CorrectionSession(id: id)
        let first = question(session: id)
        let second = question(session: id, position: 1)
        try await session.register(second)
        try await session.register(first)
        try await session.register(first)
        try await session.record(correction(for: second))
        let partial = await session.snapshot()
        #expect(partial.map(\.question.id) == [first.id, second.id])
        #expect(partial.first?.correction == nil)
        try await session.record(correction(for: first))
        let complete = await session.snapshot()
        #expect(complete.count == 2)
        #expect(complete.allSatisfy { $0.correction != nil })
    }
}
