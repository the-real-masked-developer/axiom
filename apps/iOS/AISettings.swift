import AxiomCore
import Combine
import Foundation
import Security
import SwiftUI

enum AIProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini, openai

    var id: String { rawValue }
    var title: String { self == .gemini ? "Google Gemini" : "OpenAI" }
    var shortTitle: String { self == .gemini ? "Gemini" : "OpenAI" }
}

enum AICredentialStatus: String, Codable, Sendable {
    case missing, unverified, verified

    var title: String {
        switch self {
        case .missing: "Non configurée"
        case .unverified: "À vérifier"
        case .verified: "Validée"
        }
    }
}

struct AISettingsSnapshot: Decodable, Sendable {
    let selected: AIProvider
    let gemini: AICredentialStatus
    let openai: AICredentialStatus
    let enabled: Bool
    let canActivate: Bool

    static let offline = Self(selected: .gemini, gemini: .missing, openai: .missing,
                              enabled: false, canActivate: false)

    func status(for provider: AIProvider) -> AICredentialStatus {
        provider == .gemini ? gemini : openai
    }
}

private enum AISettingsError: Error {
    case unavailable, rejected, invalidResponse
}

private final class AIBackendNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Provider secrets are transient request bodies, never preferences or Watch data.
/// A trusted backend URL and an owner-bound session token must be provisioned
/// separately. No production service or token is embedded in the binary.
@MainActor
private final class AISettingsClient {
    private let baseURL: URL
    private let session: URLSession

    init?() {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "AXIOMBackendURL") as? String,
              let url = URL(string: value),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host != nil,
              parts.user == nil, parts.password == nil, parts.query == nil,
              parts.fragment == nil else { return nil }
        baseURL = url
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        session = URLSession(configuration: config, delegate: AIBackendNoRedirect(), delegateQueue: nil)
    }

    private func sessionToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.therealmaskeddeveloper.axiom.backend",
            kSecAttrAccount as String: "session",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty,
              token.utf8.count <= 4096,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return token
    }

    func request(_ method: String, _ path: [String], body: [String: String]? = nil) async throws -> AISettingsSnapshot {
        let encoded = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let data = try await send(method, path, body: encoded, maximumBytes: 8192)
        guard let snapshot = try? JSONDecoder().decode(AISettingsSnapshot.self, from: data),
              !snapshot.enabled || (snapshot.canActivate && snapshot.status(for: snapshot.selected) == .verified)
        else { throw AISettingsError.invalidResponse }
        return snapshot
    }

    private struct CorrectionRequestBody: Encodable {
        let questionID: UUID
        let originalText: String
        let kind: QuestionKind
        let isComplete: Bool
        let choices: [Choice]
    }

    func correct(_ question: Question) async throws -> Correction {
        try question.validate()
        guard question.isComplete, question.kind != .unknown else { throw AISettingsError.rejected }
        let body = CorrectionRequestBody(questionID: question.id, originalText: question.originalText,
                                         kind: question.kind, isComplete: question.isComplete,
                                         choices: question.choices)
        let encoded = try JSONEncoder().encode(body)
        guard encoded.count <= 64 * 1024 else { throw AISettingsError.rejected }
        let data = try await send("POST", ["v1", "ai", "corrections"], body: encoded,
                                  maximumBytes: 64 * 1024)
        let correction = try JSONDecoder().decode(Correction.self, from: data)
        guard correction.status != .corroborated, correction.sourceReferences.isEmpty else {
            throw AISettingsError.invalidResponse
        }
        try correction.validate(for: question)
        return correction
    }

    private func send(_ method: String, _ path: [String], body: Data?, maximumBytes: Int) async throws -> Data {
        guard let token = sessionToken() else { throw AISettingsError.unavailable }
        let url = path.reduce(baseURL) { $0.appendingPathComponent($1) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { throw AISettingsError.rejected }
        guard data.count <= maximumBytes else { throw AISettingsError.invalidResponse }
        return data
    }

}

@MainActor
final class AISettingsModel: ObservableObject {
    @Published private(set) var snapshot = AISettingsSnapshot.offline
    @Published private(set) var busy = false
    @Published private(set) var connected = false
    @Published private(set) var message = "Backend sécurisé non configuré. Aucun appel IA possible."
    private let client = AISettingsClient()
    private let prefix = ["v1", "ai", "settings"]

    func refresh() async { await perform("GET", []) }

    func correct(_ question: Question) async throws -> Correction? {
        guard connected, snapshot.enabled, !busy, let client,
              question.isComplete, question.kind != .unknown else { return nil }
        return try await client.correct(question)
    }

    func select(_ provider: AIProvider) async {
        await perform("PUT", ["provider"], body: ["provider": provider.rawValue])
    }

    func save(_ key: String, for provider: AIProvider) async {
        guard !key.isEmpty, key.utf8.count <= 4096,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            message = "Format de clé invalide."
            return
        }
        await perform("PUT", ["credentials", provider.rawValue], body: ["key": key])
    }

    func verify(_ provider: AIProvider) async {
        await perform("POST", ["credentials", provider.rawValue, "verify"])
    }

    func remove(_ provider: AIProvider) async {
        await perform("DELETE", ["credentials", provider.rawValue])
    }

    func setEnabled(_ enabled: Bool) async {
        guard !enabled || snapshot.canActivate else { return }
        await perform("PUT", ["activation"], body: ["enabled": enabled ? "true" : "false"])
    }

    private func perform(_ method: String, _ path: [String], body: [String: String]? = nil) async {
        guard !busy else { return }
        guard let client else {
            connected = false
            message = "Backend sécurisé non configuré. Aucun appel IA possible."
            return
        }
        busy = true
        defer { busy = false }
        do {
            snapshot = try await client.request(method, prefix + path, body: body)
            connected = true
            message = snapshot.enabled ? "Moteur actif." :
                snapshot.canActivate ? "Clé validée. Activation explicite requise." :
                "Activation indisponible : clé ou autorisation budgétaire manquante."
        } catch {
            // No provider/server response or secret in diagnostic text.
            connected = false
            message = "Connexion ou opération refusée. État distant non confirmé."
        }
    }
}

struct AISettingsSection: View {
    @ObservedObject var model: AISettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Intelligence artificielle").font(.title3.weight(.semibold))
            Text("Choisissez le moteur de correction.")
                .font(.caption).foregroundStyle(Mineral.muted)

            VStack(alignment: .leading, spacing: 8) {
                Text("Moteur actif").font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    ForEach(AIProvider.allCases) { provider in
                        Button {
                            Task { await model.select(provider) }
                        } label: {
                            Text(provider.shortTitle)
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(model.snapshot.selected == provider ? Mineral.onAccent : Mineral.text)
                                .background(model.snapshot.selected == provider ? Mineral.accent : Mineral.background,
                                            in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.snapshot.selected == provider ? [.isSelected] : [])
                    }
                }
                Text("Un seul moteur par requête. Aucun basculement automatique.")
                    .font(.caption).foregroundStyle(Mineral.muted)
            }
            .padding(12)
            .background(Mineral.surface, in: RoundedRectangle(cornerRadius: 14))
            .disabled(!model.connected || model.busy)

            ForEach(AIProvider.allCases) { provider in
                AICredentialCard(provider: provider, model: model)
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Activer les appels API", isOn: Binding(
                    get: { model.snapshot.enabled },
                    set: { enabled in Task { await model.setEnabled(enabled) } }
                ))
                .tint(Mineral.accent)
                .disabled(!model.connected || model.busy ||
                          (!model.snapshot.enabled && !model.snapshot.canActivate))
                Text(model.message)
                    .font(.caption).foregroundStyle(Mineral.muted)
                    .accessibilityLabel(model.message)
                if !model.connected {
                    Button("Réessayer la connexion") { Task { await model.refresh() } }
                        .font(.caption)
                        .disabled(model.busy)
                }
            }
            .padding(12)
            .background(Mineral.surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .task { await model.refresh() }
    }
}

private struct AICredentialCard: View {
    let provider: AIProvider
    @ObservedObject var model: AISettingsModel
    @State private var key = ""
    @State private var editing = false
    @State private var confirmRemoval = false

    private var status: AICredentialStatus { model.snapshot.status(for: provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(provider.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(model.connected ? status.title : "État non confirmé")
                    .font(.caption)
                    .foregroundStyle(model.connected && status == .verified ? Mineral.good : Mineral.warning)
            }
            if editing {
                SecureField("Clé API " + provider.title, text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .padding(10)
                    .background(Mineral.background, in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Button("Annuler") { key = ""; editing = false }
                    Spacer()
                    Button("Enregistrer") {
                        let value = key
                        key = ""
                        editing = false
                        Task { await model.save(value, for: provider) }
                    }
                    .disabled(key.isEmpty)
                }
                .font(.caption.weight(.medium))
            } else {
                Text(status == .missing ? "Clé API " + provider.title : "••••••••••••••••")
                    .font(.subheadline)
                    .foregroundStyle(Mineral.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Mineral.background, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("Clé API " + provider.title)
            }
            HStack(spacing: 6) {
                action(status == .missing ? "Ajouter" : "Remplacer") {
                    key = ""
                    editing = true
                }
                action("Vérifier") { Task { await model.verify(provider) } }
                    .disabled(status == .missing)
                action("Supprimer") { confirmRemoval = true }
                    .disabled(status == .missing)
            }
            .disabled(editing)
        }
        .padding(12)
        .background(Mineral.surface, in: RoundedRectangle(cornerRadius: 14))
        .disabled(!model.connected || model.busy)
        .confirmationDialog("Supprimer la clé " + provider.title + " ?", isPresented: $confirmRemoval,
                            titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { Task { await model.remove(provider) } }
            Button("Annuler", role: .cancel) {}
        }
        .onDisappear { key = ""; editing = false }
        .onChange(of: model.connected) { _, connected in
            if !connected { key = ""; editing = false }
        }
    }

    private func action(_ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label)
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Mineral.background, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
