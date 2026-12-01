import AxiomCore
import Foundation
import SwiftUI

/// The approved v0.6 reader. Each mounted instance has its own navigation path.
/// The application supplies the locally persisted catalog; this view owns no transport.
public struct CorrectionReader: View {
    private let catalog: SessionCatalog
    @State private var path: [ReadingKey] = []

    public init(catalog: SessionCatalog) {
        self.catalog = catalog
    }

    private struct ReadingKey: Hashable {
        let sessionID: UUID
        let questionID: UUID
    }

    private struct ReadingItem: Identifiable {
        let key: ReadingKey
        let entry: SessionEntry
        var id: ReadingKey { key }
    }

    private var items: [ReadingItem] {
        catalog.sessions.flatMap { snapshot in
            snapshot.archive.entries
                .sorted { $0.question.position < $1.question.position }
                .map { entry in
                    ReadingItem(
                        key: ReadingKey(sessionID: snapshot.archive.sessionID,
                                        questionID: entry.question.id),
                        entry: entry
                    )
                }
        }
    }

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text("Corrections")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("\(items.filter { $0.entry.correction != nil }.count)/\(items.count) disponibles")
                        .font(.caption)
                        .foregroundStyle(MineralPalette.muted)
                    if items.isEmpty {
                        Text("En attente d’un sujet.")
                            .font(.body)
                            .foregroundStyle(MineralPalette.muted)
                            .padding(.top, 8)
                    }
                    ForEach(items) { item in
                        NavigationLink(value: item.key) {
                            CorrectionRow(entry: item.entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(MineralPalette.readingBackground)
            .navigationDestination(for: ReadingKey.self) { key in
                if let item = items.first(where: { $0.key == key }) {
                    CorrectionDetail(entry: item.entry)
                } else {
                    Text("Correction indisponible.")
                        .foregroundStyle(MineralPalette.muted)
                }
            }
        }
        .foregroundStyle(MineralPalette.text)
        .tint(MineralPalette.accent)
        .preferredColorScheme(.dark)
    }
}

private extension SessionEntry {
    var questionLabel: String {
        "Question \(question.originalNumber ?? String(question.position + 1))"
    }

    var statusLabel: String {
        switch correction?.status {
        case .proposed: "Réponse proposée"
        case .corroborated: "Réponse corroborée"
        case .uncertain: "À vérifier"
        case .insufficientInformation: "Informations insuffisantes"
        case nil: "En attente"
        }
    }

    var statusColor: Color {
        switch correction?.status {
        case .corroborated: MineralPalette.success
        case .uncertain, .insufficientInformation: MineralPalette.warning
        default: MineralPalette.muted
        }
    }
}

private struct CorrectionRow: View {
    let entry: SessionEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(entry.questionLabel) · \(entry.statusLabel)")
                .font(.caption2)
                .foregroundStyle(entry.statusColor)
            Text(entry.question.originalText)
                .font(.body.weight(.medium))
                .foregroundStyle(MineralPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let correction = entry.correction, !correction.answer.isEmpty {
                Text(correction.answer)
                    .font(.subheadline)
                    .foregroundStyle(MineralPalette.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(10)
        .background(MineralPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct CorrectionDetail: View {
    let entry: SessionEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(entry.questionLabel) · \(entry.statusLabel)")
                    .font(.caption)
                    .foregroundStyle(entry.statusColor)
                Text(entry.question.originalText)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ForEach(entry.question.choices, id: \.label) { choice in
                    Text("\(choice.label). \(choice.text)")
                        .font(.subheadline)
                        .foregroundStyle(MineralPalette.muted)
                }
                if let correction = entry.correction {
                    Divider()
                    if !correction.answer.isEmpty {
                        Text(correction.answer)
                            .font(.headline)
                            .foregroundStyle(MineralPalette.accent)
                    }
                    Text(correction.explanation)
                        .font(.body)
                    if !correction.sourceReferences.isEmpty {
                        Text("Sources")
                            .font(.caption.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(Array(correction.sourceReferences.enumerated()), id: \.offset) { _, source in
                            Text(source)
                                .font(.caption)
                                .foregroundStyle(MineralPalette.muted)
                        }
                    }
                } else {
                    Text("Correction en attente.")
                        .foregroundStyle(MineralPalette.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(MineralPalette.readingBackground)
    }
}
