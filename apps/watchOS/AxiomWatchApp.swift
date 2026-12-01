import AxiomCore
import AxiomReader
import Combine
import SwiftUI

@main
struct AxiomWatchApp: App {
    var body: some Scene {
        WindowGroup { WatchRoot() }
    }
}

@MainActor
private final class WatchModel: ObservableObject {
    @Published var catalog = SessionCatalog()
    @Published var error: String?
    private let root = URL.applicationSupportDirectory.appendingPathComponent("AXIOM", isDirectory: true)
    private lazy var store = SessionCatalogStore(file: root.appendingPathComponent("catalog.json"))
    private var activated = false
    private lazy var transport = PairedWatchTransport(
        store: store, outbox: root.appendingPathComponent("outbox")
    ) { [weak self] event in
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch event {
            case .catalogChanged: await self.reload()
            case .failure(let message): self.error = message
            default: break
            }
        }
    }

    func start() async {
        if !activated {
            activated = true
            transport.activate()
        }
        await reload()
    }

    private func reload() async {
        do {
            catalog = try await store.load()
            error = nil
        } catch {
            self.error = "Historique indisponible."
        }
    }
}

private struct WatchRoot: View {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        CorrectionReader(catalog: model.catalog)
            .task { await model.start() }
            .onChange(of: phase) { _, newValue in
                if newValue == .active { Task { await model.start() } }
            }
            .alert("AXIOM", isPresented: Binding(
                get: { model.error != nil },
                set: { if !$0 { model.error = nil } }
            )) {
                Button("OK") { model.error = nil }
            } message: {
                Text(model.error ?? "")
            }
    }
}
