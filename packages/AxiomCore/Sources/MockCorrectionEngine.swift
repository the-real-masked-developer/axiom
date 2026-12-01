import Foundation

public protocol CorrectionEngine: Sendable {
    func correct(_ question: Question) async throws -> Correction
}

/// Fixture-only engine. Does not access the network or infer an answer.
/// An unmatched or incomplete question is explicitly unanswered.
public struct MockCorrectionEngine: CorrectionEngine {
    private let fixtures: [UUID: Correction]

    public init(fixtures: [UUID: Correction] = [:]) {
        self.fixtures = fixtures
    }

    public func correct(_ question: Question) async throws -> Correction {
        try Task.checkCancellation()
        try question.validate()
        if question.isComplete, let fixture = fixtures[question.id] {
            try fixture.validate(for: question)
            return fixture
        }
        return Correction(
            questionID: question.id,
            status: .insufficientInformation,
            answer: "",
            explanation: question.isComplete
                ? "No matching mock fixture. Live analysis is disabled."
                : "The question is incomplete."
        )
    }
}
