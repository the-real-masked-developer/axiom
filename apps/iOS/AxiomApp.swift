import AxiomCore
import AxiomReader
import AVFoundation
import Combine
import SwiftUI
import UIKit

@main
struct AxiomApp: App {
    var body: some Scene {
        WindowGroup { PhoneRoot() }
    }
}

private enum Screen { case capture, corrections, settings }

private extension CaptureMode {
    static var modes: [CaptureMode] { [.singlePage, .multiPage, .liveSession] }
    var title: String {
        switch self {
        case .singlePage: "Une page"
        case .multiPage: "Plusieurs pages"
        case .liveSession: "Projection"
        }
    }
    var hint: String {
        switch self {
        case .singlePage: "Une page, plusieurs énoncés possibles. Pause après capture."
        case .multiPage: "Détecte chaque nouvelle page jusqu’à la pause."
        case .liveSession: "Détecte les nouvelles projections jusqu’à la pause."
        }
    }
}

enum Mineral {
    static let background = Color(red: 11/255, green: 16/255, blue: 20/255)
    static let surface = Color(red: 24/255, green: 33/255, blue: 39/255)
    static let accent = Color(red: 129/255, green: 220/255, blue: 231/255)
    static let text = Color(red: 241/255, green: 244/255, blue: 242/255)
    static let muted = Color(red: 167/255, green: 184/255, blue: 188/255)
    static let good = Color(red: 135/255, green: 217/255, blue: 165/255)
    static let warning = Color(red: 242/255, green: 196/255, blue: 123/255)
    static let onAccent = Color(red: 16/255, green: 39/255, blue: 45/255)
}

@MainActor
private final class PhoneModel: ObservableObject {
    let aiSettings = AISettingsModel()
    @Published var preferences = CapturePreferences()
    @Published var catalog = SessionCatalog()
    @Published var zooms: [Double] = []
    @Published var zoom = 1.0
    @Published var status = "Initialisation…"
    @Published var armed = true
    @Published var busy = false
    @Published var saved = 0
    @Published var pending = 0
    @Published var syncStatus = "Synchronisation en attente"
    private let root = URL.applicationSupportDirectory.appendingPathComponent("AXIOM", isDirectory: true)
    private var active = false
    private var booted = false
    private var permissionGeneration = UUID()
    private var processed: [UUID: CapturedPage] = [:]
    private var processing: Set<URL> = []
    private lazy var store = SessionCatalogStore(file: root.appendingPathComponent("catalog.json"))
    private lazy var pipeline = CapturePipeline.apple(directory: root.appendingPathComponent("captures"))
    private lazy var transport = PairedWatchTransport(
        store: store, outbox: root.appendingPathComponent("outbox")
    ) { [weak self] event in
        Task { @MainActor [weak self] in self?.handleTransport(event) }
    }
    lazy var camera = NativeCamera(directory: root.appendingPathComponent("captures")) { [weak self] event in
        Task { @MainActor [weak self] in self?.handleCamera(event) }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "capturePreferences"),
           let value = try? JSONDecoder().decode(CapturePreferences.self, from: data) {
            preferences = value
        }
    }

    private func persistPreferences() {
        do { UserDefaults.standard.set(try JSONEncoder().encode(preferences), forKey: "capturePreferences") }
        catch { status = "Préférences non enregistrées." }
    }

    func boot() async {
        guard !booted else { return }
        booted = true
        do {
            catalog = try await store.load()
            transport.activate()
            Task { await aiSettings.refresh() }
            // Replay validated snapshots to recover a crash before enqueue.
            for snapshot in catalog.sessions {
                do { try await transport.enqueue(snapshot) }
                catch { syncStatus = "Synchronisation à reprendre." }
            }
            for file in try await pipeline.originals() {
                process(file)
            }
        } catch { status = "Historique indisponible : \(error.localizedDescription)" }
    }

    func setCaptureVisible(_ visible: Bool) {
        guard visible != active else { return }
        active = visible
        permissionGeneration = UUID()
        let generation = permissionGeneration
        if !visible {
            camera.stop()
            return
        }
        status = "Initialisation…"
        Task { [weak self] in
            let granted = await NativeCamera.requestAccess()
            guard let self, self.active, self.permissionGeneration == generation else { return }
            if granted {
                self.camera.start(preferences: self.preferences)
                self.armed = true
            } else {
                self.armed = false
                self.status = "Accès caméra refusé."
            }
        }
    }

    func selectMode(_ mode: CaptureMode) {
        guard !busy else { return }
        preferences.mode = mode
        persistPreferences()
        if active {
            armed = true
            camera.select(mode: mode)
        }
    }

    func selectZoom(_ value: Double, mode: CaptureMode) {
        guard preferences.setZoom(value, for: mode) else { return }
        persistPreferences()
        if active, mode == preferences.mode { camera.selectZoom(value) }
    }

    func toggleCapture() {
        guard active, !busy else { return }
        if armed {
            camera.pause()
            armed = false
            status = "Capture en pause"
        } else {
            if preferences.mode == .singlePage { camera.newSession() }
            camera.resume()
            armed = true
            status = "Mise au point…"
        }
    }

    func retryTransport() { transport.retryPending() }

    private func handleCamera(_ event: CameraEvent) {
        switch event {
        case .configured(let options, let current):
            zooms = options
            zoom = current
        case .decision(let decision):
            guard active else { return }
            switch decision {
            case .waitingForQuality: status = "Netteté · en attente"
            case .waitingForStability: status = "Stabilisation…"
            case .duplicate: status = "En attente d’un nouveau sujet"
            case .paused: armed = false; status = "Capture en pause"
            case .busy: busy = true; status = "Capture…"
            case .capture: busy = true; status = "Capture…"
            }
        case .photo(let url):
            busy = false
            if preferences.mode == .singlePage {
                armed = false
                status = "Capture en pause"
            }
            process(url)
        case .failure(let message):
            busy = false
            armed = false
            status = message
        }
    }

    private func process(_ file: URL) {
        guard processing.insert(file).inserted else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.processing.remove(file) }
            do {
                let page = try await self.pipeline.process(file: file)
                self.processed[page.id] = page
                self.saved = self.processed.values.filter { $0.photos == .completed }.count
                self.pending = self.processed.values.filter { $0.photos != .completed }.count
                guard page.ocr == .completed else { return }
                let archive = QuestionDraftParser.archive(for: page)
                guard !archive.entries.isEmpty else { return }
                let snapshot: SessionSnapshot
                if let context = try CapturePageContext.load(beside: file) {
                    snapshot = try await self.store.appendDraftPage(archive, context: context)
                } else {
                    // Older originals without capture metadata remain separate.
                    let current = try await self.store.load()
                    if let existing = current.snapshot(for: page.id) {
                        snapshot = existing
                    } else {
                        snapshot = try await self.store.publish(archive)
                    }
                }
                self.catalog = try await self.store.load()
                do { try await self.transport.enqueue(snapshot) }
                catch { self.syncStatus = "Synchronisation à reprendre." }
                await self.correctVerifiedQuestions(in: snapshot)
            } catch {
                self.status = "Traitement local interrompu : \(error.localizedDescription)"
            }
        }
    }

    private func correctVerifiedQuestions(in snapshot: SessionSnapshot) async {
        // Current OCR drafts are incomplete; never promote them just to obtain an AI answer.
        for entry in snapshot.archive.entries where entry.correction == nil &&
            entry.question.isComplete && entry.question.kind != .unknown {
            do {
                guard let correction = try await aiSettings.correct(entry.question) else { continue }
                let updated = try await store.recordCorrection(correction, for: entry.question)
                catalog = try await store.load()
                do { try await transport.enqueue(updated) }
                catch { syncStatus = "Synchronisation à reprendre." }
            } catch {
                // Unknown remote outcomes are not automatically retried.
                status = "Correction IA non confirmée."
            }
        }
    }

    private func handleTransport(_ event: WatchTransportEvent) {
        switch event {
        case .activated: syncStatus = "iPhone + Watch · liaison activée"
        case .queued: syncStatus = "Envoi Watch en attente"
        case .acknowledged: syncStatus = "Réception Watch confirmée"
        case .catalogChanged: break
        case .failure(let message): syncStatus = message
        }
    }
}

private struct PhoneRoot: View {
    @StateObject private var model = PhoneModel()
    @Environment(\.scenePhase) private var phase
    @State private var screen: Screen = .capture

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("AXIOM").font(.caption.weight(.bold)).tracking(3).foregroundStyle(Mineral.accent)
                Spacer()
                Button("Réglages") { screen = .settings }
                    .font(.subheadline)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            Group {
                switch screen {
                case .capture: capture
                case .corrections: CorrectionReader(catalog: model.catalog)
                case .settings: settings
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) {
                navigation("Capture", icon: "camera", destination: .capture)
                navigation("Corrections \(model.catalog.sessions.flatMap(\.archive.entries).filter { $0.correction != nil }.count)",
                           icon: "list.bullet", destination: .corrections)
            }
            .padding(12)
            .background(Mineral.surface)
        }
        .background(Mineral.background)
        .foregroundStyle(Mineral.text)
        .tint(Mineral.accent)
        .preferredColorScheme(.dark)
        .task {
            await model.boot()
        }
        .onAppear { updateCamera() }
        .onChange(of: screen) { _, _ in updateCamera() }
        .onChange(of: phase) { _, _ in
            updateCamera()
            if phase == .active { model.retryTransport() }
        }
        .onDisappear { model.setCaptureVisible(false) }
    }

    private func updateCamera() {
        model.setCaptureVisible(phase == .active && screen == .capture)
    }

    private func navigation(_ title: String, icon: String, destination: Screen) -> some View {
        Button {
            screen = destination
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(screen == destination ? Mineral.onAccent : Mineral.text)
                .background(screen == destination ? Mineral.accent : Mineral.background,
                            in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(screen == destination ? .isSelected : [])
    }

    private var capture: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    CameraPreview(session: model.camera.previewSession)
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(model.busy ? Mineral.good : Mineral.accent, lineWidth: 2)
                        .padding(22)
                        .allowsHitTesting(false)
                    VStack {
                        Text(model.status)
                            .font(.caption.weight(.medium))
                            .padding(8)
                            .background(.regularMaterial, in: Capsule())
                        Spacer()
                        HStack(spacing: 8) {
                            ForEach(model.zooms, id: \.self) { zoom in
                                Button {
                                    model.selectZoom(zoom, mode: model.preferences.mode)
                                } label: {
                                    Text(zoom.formatted(.number.precision(.fractionLength(0...1))) + "×")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 44, height: 44)
                                        .foregroundStyle(model.zoom == zoom ? Mineral.onAccent : .white)
                                        .background(model.zoom == zoom ? Mineral.accent : Mineral.surface,
                                                    in: Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(model.busy)
                            }
                        }
                    }
                    .padding(12)
                }
                .frame(height: 310)
                .clipShape(RoundedRectangle(cornerRadius: 23))
                HStack(spacing: 5) {
                    ForEach(CaptureMode.modes, id: \.self) { mode in
                        Button {
                            model.selectMode(mode)
                        } label: {
                            Text(mode.title)
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(model.preferences.mode == mode ? Mineral.onAccent : Mineral.text)
                                .background(model.preferences.mode == mode ? Mineral.accent : Mineral.surface,
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                    }
                }
                Text(model.preferences.mode.hint).font(.caption).foregroundStyle(Mineral.muted)
                Button {
                    model.toggleCapture()
                } label: {
                    Label(model.armed ? "Pause" : "Reprendre la capture",
                          systemImage: model.armed ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Mineral.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                Text(model.syncStatus).font(.caption).foregroundStyle(Mineral.muted)
                Text("\(model.saved) photo(s) enregistrée(s) · \(model.pending) en attente")
                    .font(.caption)
                    .foregroundStyle(model.pending > 0 ? Mineral.warning : Mineral.muted)
                Text("Version locale : OCR actif, résolution IA désactivée.")
                    .font(.caption2).foregroundStyle(Mineral.muted)
            }
            .padding(15)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Préférences").font(.title2.weight(.semibold))
                Text("Zoom initial mémorisé par mode.").font(.caption).foregroundStyle(Mineral.muted)
                ForEach(CaptureMode.modes, id: \.self) { mode in
                    HStack {
                        Text(mode.title)
                        Spacer()
                        Picker(mode.title, selection: Binding(
                            get: { model.preferences.effectiveZoom(for: mode, supported: model.zooms) ?? model.preferences.preferredZoom(for: mode) },
                            set: { model.selectZoom($0, mode: mode) }
                        )) {
                            ForEach(model.zooms, id: \.self) { zoom in
                                Text(zoom.formatted() + "×").tag(zoom)
                            }
                        }
                        .labelsHidden()
                        .disabled(model.zooms.isEmpty)
                    }
                    .padding(12)
                    .background(Mineral.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                AISettingsSection(model: model.aiSettings)
                    .padding(.top, 8)
            }
            .padding(16)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }
}

private final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var rotationDeviceID: String?

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePreviewRotation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePreviewRotation()
    }

    func updatePreviewRotation() {
        guard let connection = previewLayer.connection,
              let input = connection.inputPorts.first?.input as? AVCaptureDeviceInput else { return }
        if rotationDeviceID != input.device.uniqueID || rotationCoordinator == nil {
            rotationObservation?.invalidate()
            let coordinator = AVCaptureDevice.RotationCoordinator(device: input.device, previewLayer: previewLayer)
            rotationCoordinator = coordinator
            rotationDeviceID = input.device.uniqueID
            rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) {
                [weak self] _, _ in
                Task { @MainActor [weak self] in self?.applyPreviewRotation() }
            }
        }
        applyPreviewRotation()
    }

    private func applyPreviewRotation() {
        guard let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview,
              let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(angle) else { return }
        if connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session { uiView.previewLayer.session = session }
        uiView.updatePreviewRotation()
        uiView.setNeedsLayout()
    }
}
