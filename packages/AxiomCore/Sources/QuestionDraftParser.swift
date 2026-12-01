import CryptoKit
import Foundation

/// Deliberately conservative, offline segmentation of OCR lines.
/// This is not a layout reconstruction or completeness verifier.
/// Ambiguous fragments remain visible, and every candidate is unverified.
public enum QuestionDraftParser {
    private static let numberPattern = #"^\s*(\d{1,4})[.)]\s+(.+)$"#
    private static let choicePattern = #"^\s*([A-Ha-h])[.)]\s+(.+)$"#

    private struct Block {
        let number: String?
        var lines: [String]
    }

    public static func archive(for page: CapturedPage) -> CorrectionArchive {
        var blocks: [Block] = []
        var current = Block(number: nil, lines: [])
        // Preserve the OCR engine's sequence: geometry remains in the page journal.
        for observation in page.recognizedLines {
            for part in observation.text.components(separatedBy: .newlines) {
                guard !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if let match = groups(numberPattern, in: part) {
                    if !current.lines.isEmpty { blocks.append(current) }
                    current = Block(number: match[0], lines: [part])
                } else {
                    current.lines.append(part)
                }
            }
        }
        if !current.lines.isEmpty { blocks.append(current) }

        let entries = blocks.enumerated().map { position, block in
            var choices: [Choice] = []
            var labels = Set<String>()
            var ambiguous = false
            var prompt: [String] = []
            for line in block.lines {
                if let match = groups(choicePattern, in: line) {
                    let label = match[0]
                    if !labels.insert(label.uppercased()).inserted { ambiguous = true }
                    choices.append(.init(label: label, text: match[1]))
                } else {
                    if !choices.isEmpty { ambiguous = true }
                    prompt.append(line)
                }
            }
            // No silent loss of wrapped options or ambiguous content.
            // An unnumbered block can be an introductory passage or a fragment.
            let extractChoices = block.number != nil && choices.count >= 2 &&
                !ambiguous && !prompt.isEmpty
            let text = (extractChoices ? prompt : block.lines).joined(separator: "\n")
            let question = Question(
                id: stableID(page: page.id, position: position),
                sessionID: page.id, position: position, originalNumber: block.number,
                pageIDs: [page.id], originalText: text, kind: .unknown,
                choices: extractChoices ? choices : [], isComplete: false
            )
            return SessionEntry(question: question, correction: nil)
        }
        return CorrectionArchive(sessionID: page.id, entries: entries)
    }

    private static func groups(_ pattern: String, in text: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3 else { return nil }
        return (1...2).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }.count == 2 ? (1...2).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        } : nil
    }

    private static func stableID(page: UUID, position: Int) -> UUID {
        let digest = SHA256.hash(data: Data("axiom.draft.v1:\(page.uuidString):\(position)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80 // application-defined UUID v8
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
                           bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
