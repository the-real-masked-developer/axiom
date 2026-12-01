import Foundation

public enum CaptureMode: String, Codable, Sendable {
    case singlePage, multiPage, liveSession
}

public enum QuestionKind: String, Codable, Sendable {
    case singleChoice, multipleChoice, trueFalse, open, unknown
}

public struct Choice: Codable, Equatable, Sendable {
    public let label: String
    public let text: String

    public init(label: String, text: String) {
        self.label = label
        self.text = text
    }
}

public struct Question: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sessionID: UUID
    public let position: Int
    public let originalNumber: String?
    public let pageIDs: [UUID]
    public let originalText: String
    public let kind: QuestionKind
    public let choices: [Choice]
    public let isComplete: Bool

    public init(
        id: UUID = UUID(),
        sessionID: UUID,
        position: Int,
        originalNumber: String? = nil,
        pageIDs: [UUID],
        originalText: String,
        kind: QuestionKind,
        choices: [Choice] = [],
        isComplete: Bool
    ) {
        self.id = id
        self.sessionID = sessionID
        self.position = position
        self.originalNumber = originalNumber
        self.pageIDs = pageIDs
        self.originalText = originalText
        self.kind = kind
        self.choices = choices
        self.isComplete = isComplete
    }
}

public enum CorrectionStatus: String, Codable, Sendable {
    case proposed, corroborated, uncertain, insufficientInformation
}

public struct Correction: Codable, Equatable, Sendable {
    public let questionID: UUID
    public let status: CorrectionStatus
    public let selectedLabels: [String]
    public let answer: String
    public let explanation: String
    public let sourceReferences: [String]

    public init(
        questionID: UUID,
        status: CorrectionStatus,
        selectedLabels: [String] = [],
        answer: String,
        explanation: String,
        sourceReferences: [String] = []
    ) {
        self.questionID = questionID
        self.status = status
        self.selectedLabels = selectedLabels
        self.answer = answer
        self.explanation = explanation
        self.sourceReferences = sourceReferences
    }
}

public enum ValidationError: Error, Equatable, Sendable {
    case invalidQuestion, incompleteQuestion, mismatchedQuestion
    case invalidChoices, missingAnswer, missingEvidence, unsupportedQuestion
}

public extension Question {
    func validate() throws {
        guard position >= 0,
              !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Set(pageIDs).count == pageIDs.count else {
            throw ValidationError.invalidQuestion
        }

        let labels = choices.map(\.label)
        guard Set(labels).count == labels.count,
              choices.allSatisfy({
                  !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else {
            throw ValidationError.invalidChoices
        }
        if isComplete {
            switch kind {
            case .singleChoice, .multipleChoice, .trueFalse:
                guard choices.count >= 2 else { throw ValidationError.invalidChoices }
            case .open:
                guard choices.isEmpty else { throw ValidationError.invalidChoices }
            case .unknown:
                break
            }
        }
    }
}

public extension Correction {
    func validate(for question: Question) throws {
        try question.validate()
        guard questionID == question.id else { throw ValidationError.mismatchedQuestion }
        let answers = Set(selectedLabels)
        guard answers.count == selectedLabels.count,
              answers.isSubset(of: Set(question.choices.map(\.label))) else {
            throw ValidationError.invalidChoices
        }

        if status == .insufficientInformation {
            guard answers.isEmpty,
                  answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError.invalidChoices
            }
            return
        }

        guard question.isComplete else { throw ValidationError.incompleteQuestion }
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.missingAnswer
        }

        switch question.kind {
        case .singleChoice, .trueFalse:
            guard answers.count == 1 else { throw ValidationError.invalidChoices }
        case .multipleChoice:
            guard !answers.isEmpty else { throw ValidationError.invalidChoices }
        case .open:
            guard answers.isEmpty else { throw ValidationError.invalidChoices }
        case .unknown:
            throw ValidationError.unsupportedQuestion
        }
        if status == .corroborated {
            guard sourceReferences.contains(where: {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else { throw ValidationError.missingEvidence }
        }
    }
}
