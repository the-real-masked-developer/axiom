import Foundation
import Testing
@testable import AxiomCore

struct CaptureFoundationTests {
    private func sample(_ id: String, readable: Bool = true) -> CaptureObservation {
        CaptureObservation(sceneID: id, isFocused: true, isExposureSettled: true,
                           isReadable: readable, isStable: true)
    }

    @Test func blurResetsStabilityAndSinglePagePauses() throws {
        var gate = CaptureGate(mode: .singlePage)
        #expect(gate.observe(sample("p1")) == .waitingForStability)
        #expect(gate.observe(sample("p1", readable: false)) == .waitingForQuality)
        #expect(gate.observe(sample("p1")) == .waitingForStability)
        guard case let .capture(ticket) = gate.observe(sample("p1")) else {
            Issue.record("Expected capture")
            return
        }
        #expect(gate.observe(sample("p2")) == .busy)
        #expect(gate.finish(ticket, capturedStill: true))
        #expect(gate.observe(sample("p2")) == .paused)
        gate.resume()
        #expect(gate.observe(sample("p1")) == .duplicate)
    }

    @Test func multipageDeduplicatesAndRejectsStaleCompletion() {
        var gate = CaptureGate(mode: .multiPage, requiredSamples: 1)
        guard case let .capture(first) = gate.observe(sample("p1")) else {
            Issue.record("Expected first capture")
            return
        }
        #expect(gate.finish(first, capturedStill: true))
        #expect(gate.observe(sample("p1")) == .duplicate)
        guard case let .capture(second) = gate.observe(sample("p2")) else {
            Issue.record("Expected second capture")
            return
        }
        #expect(!gate.finish(first, capturedStill: true))
        #expect(gate.activeTicket == second)
        #expect(gate.finish(second, capturedStill: true))
        #expect(gate.isArmed)
    }

    @Test func cameraFailureDoesNotRetryIndefinitely() {
        var gate = CaptureGate(mode: .liveSession, requiredSamples: 1)
        guard case let .capture(ticket) = gate.observe(sample("slide")) else {
            Issue.record("Expected capture")
            return
        }
        #expect(gate.finish(ticket, capturedStill: false))
        #expect(gate.observe(sample("slide")) == .paused)
        gate.resume()
        guard case .capture = gate.observe(sample("slide")) else {
            Issue.record("Failed photo must be retryable after explicit resume")
            return
        }
    }

    @Test func modeZoomPreferencesRoundTripAndFallback() throws {
        var preferences = CapturePreferences()
        #expect(preferences.preferredZoom(for: .liveSession) == 2)
        #expect(preferences.setZoom(3, for: .liveSession))
        #expect(!preferences.setZoom(.nan, for: .liveSession))
        let decoded = try JSONDecoder().decode(CapturePreferences.self,
                                               from: JSONEncoder().encode(preferences))
        #expect(decoded == preferences)
        #expect(decoded.effectiveZoom(for: .liveSession, supported: [0.5, 1, 2]) == 2)
        #expect(decoded.effectiveZoom(for: .singlePage, supported: []) == nil)
        #expect(decoded.preferredZoom(for: .singlePage) == 1)
    }

    @Test func archiveRoundTripPreservesAllEntries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CorrectionArchiveStore(file: directory.appendingPathComponent("session.json"))
        let session = UUID()
        let question = Question(sessionID: session, position: 0, pageIDs: [UUID()],
                                originalText: "Define a prime number.", kind: .open, isComplete: true)
        let archive = CorrectionArchive(sessionID: session,
                                        entries: [.init(question: question, correction: nil)])
        let before = try await store.load()
        #expect(before == nil)
        try await store.save(archive)
        let after = try await store.load()
        #expect(after == archive)
    }
}
