import Foundation

public enum SessionError: Error, Equatable, Sendable {
    case wrongSession, duplicatePosition, conflictingQuestion, unknownQuestion
}

/// Holds one session's corrections in original question order.
/// No UI navigation state or network transport is owned by this actor.
public actor CorrectionSession {
    public let id: UUID
    private var questions: [UUID: Question] = [:]
    private var positions: [Int: UUID] = [:]
    private var corrections: [UUID: Correction] = [:]

    public init(id: UUID = UUID()) {
        self.id = id
    }

    public func register(_ question: Question) throws {
        try question.validate()
        guard question.sessionID == id else { throw SessionError.wrongSession }
        if let existing = questions[question.id] {
            guard existing == question else { throw SessionError.conflictingQuestion }
            return
        }
        guard positions[question.position] == nil else { throw SessionError.duplicatePosition }
        questions[question.id] = question
        positions[question.position] = question.id
    }

    public func record(_ correction: Correction) throws {
        guard let question = questions[correction.questionID] else {
            throw SessionError.unknownQuestion
        }
        try correction.validate(for: question)
        corrections[question.id] = correction
    }

    public func snapshot() -> [SessionEntry] {
        positions.keys.sorted().compactMap { position in
            guard let id = positions[position], let question = questions[id] else { return nil }
            return SessionEntry(question: question, correction: corrections[id])
        }
    }
}

public struct SessionEntry: Codable, Equatable, Sendable {
    public let question: Question
    public let correction: Correction?

    public init(question: Question, correction: Correction?) {
        self.question = question
        self.correction = correction
    }
}
