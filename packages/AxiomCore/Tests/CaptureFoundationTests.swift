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
        let mutationResult1 = gate.observe(sample("p1"))
        #expect(mutationResult1 == .waitingForStability)
        let mutationResult2 = gate.observe(sample("p1", readable: false))
        #expect(mutationResult2 == .waitingForQuality)
        let mutationResult3 = gate.observe(sample("p1"))
        #expect(mutationResult3 == .waitingForStability)
        guard case let .capture(ticket) = gate.observe(sample("p1")) else {
            Issue.record("Expected capture")
            return
        }
        let mutationResult4 = gate.observe(sample("p2"))
        #expect(mutationResult4 == .busy)
        let mutationResult5 = gate.finish(ticket, capturedStill: true)
        #expect(mutationResult5)
        let mutationResult6 = gate.observe(sample("p2"))
        #expect(mutationResult6 == .paused)
        gate.resume()
        let mutationResult7 = gate.observe(sample("p1"))
        #expect(mutationResult7 == .duplicate)
    }

    @Test func multipageDeduplicatesAndRejectsStaleCompletion() {
        var gate = CaptureGate(mode: .multiPage, requiredSamples: 1)
        guard case let .capture(first) = gate.observe(sample("p1")) else {
            Issue.record("Expected first capture")
            return
        }
        let mutationResult8 = gate.finish(first, capturedStill: true)
        #expect(mutationResult8)
        let mutationResult9 = gate.observe(sample("p1"))
        #expect(mutationResult9 == .duplicate)
        guard case let .capture(second) = gate.observe(sample("p2")) else {
            Issue.record("Expected second capture")
            return
        }
        let mutationResult10 = gate.finish(first, capturedStill: true)
        #expect(!mutationResult10)
        #expect(gate.activeTicket == second)
        let mutationResult11 = gate.finish(second, capturedStill: true)
        #expect(mutationResult11)
        #expect(gate.isArmed)
    }

    @Test func cameraFailureDoesNotRetryIndefinitely() {
        var gate = CaptureGate(mode: .liveSession, requiredSamples: 1)
        guard case let .capture(ticket) = gate.observe(sample("slide")) else {
            Issue.record("Expected capture")
            return
        }
        let mutationResult12 = gate.finish(ticket, capturedStill: false)
        #expect(mutationResult12)
        let mutationResult13 = gate.observe(sample("slide"))
        #expect(mutationResult13 == .paused)
        gate.resume()
        guard case .capture = gate.observe(sample("slide")) else {
            Issue.record("Failed photo must be retryable after explicit resume")
            return
        }
    }

    @Test func modeZoomPreferencesRoundTripAndFallback() throws {
        var preferences = CapturePreferences()
        #expect(preferences.preferredZoom(for: .liveSession) == 1)
        #expect(preferences.preferredZoom(for: .multiPage) == 1)
        #expect(preferences.effectiveZoom(for: .singlePage, supported: [0.5, 1, 2, 3]) == 1)
        #expect(preferences.effectiveZoom(for: .liveSession, supported: [0.5, 1, 2, 3]) == 1)
        let mutationResult14 = preferences.setZoom(3, for: .liveSession)
        #expect(mutationResult14)
        let mutationResult15 = preferences.setZoom(.nan, for: .liveSession)
        #expect(!mutationResult15)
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
