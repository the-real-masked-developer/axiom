import Foundation
import Testing
@testable import AxiomCore

struct SessionCatalogTests {
    private func archive(id: UUID, questionID: UUID, answered: Bool) -> CorrectionArchive {
        let q = Question(id: questionID, sessionID: id, position: 0, pageIDs: [],
                         originalText: "Define a prime number.", kind: .open, isComplete: true)
        let answer = Correction(questionID: q.id, status: .proposed,
                                answer: "A positive integer with exactly two positive divisors.",
                                explanation: "The divisors are one and the integer itself.")
        return CorrectionArchive(sessionID: id, entries: [
            .init(question: q, correction: answered ? answer : nil)
        ])
    }

    @Test func staleSnapshotCannotEraseNewerCorrection() throws {
        let id = UUID(), question = UUID()
        let old = SessionSnapshot(revision: 1, archive: archive(id: id, questionID: question, answered: false))
        let new = SessionSnapshot(revision: 2, archive: archive(id: id, questionID: question, answered: true))
        var catalog = SessionCatalog()
        let mutationResult16 = try catalog.merge(new)
        #expect(mutationResult16 == .applied)
        let mutationResult17 = try catalog.merge(old)
        #expect(mutationResult17 == .stale)
        let mutationResult18 = try catalog.merge(new)
        #expect(mutationResult18 == .duplicate)
        #expect(catalog.snapshot(for: id) == new)
    }

    @Test func conflictingEqualRevisionIsRejected() throws {
        let id = UUID(), question = UUID()
        var catalog = SessionCatalog()
        let first = SessionSnapshot(revision: 1, archive: archive(id: id, questionID: question, answered: false))
        let conflict = SessionSnapshot(revision: 1, archive: archive(id: id, questionID: question, answered: true))
        try catalog.merge(first)
        #expect(throws: CatalogError.conflictingRevision) { try catalog.merge(conflict) }
        #expect(catalog.snapshot(for: id) == first)
    }

    @Test func catalogSurvivesReopeningAndPreservesOtherSessions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("catalog.json")
        let writer = SessionCatalogStore(file: file)
        let firstID = UUID(), firstQuestion = UUID(), secondID = UUID()
        let first = try await writer.publish(archive(id: firstID, questionID: firstQuestion, answered: false))
        let second = try await writer.publish(archive(id: secondID, questionID: UUID(), answered: true))
        let reopened = SessionCatalogStore(file: file)
        let updated = try await reopened.publish(archive(id: firstID, questionID: firstQuestion, answered: true))
        #expect(updated.revision == first.revision + 1)
        let result = try await reopened.receive(first)
        #expect(result == .stale)
        let catalog = try await reopened.load()
        #expect(catalog.sessions.count == 2)
        #expect(catalog.snapshot(for: firstID) == updated)
        #expect(catalog.snapshot(for: secondID) == second)
    }

    @Test func correctionRecordingIsIdempotentAndRejectsChangedQuestion() throws {
        let session = UUID(), id = UUID()
        var catalog = SessionCatalog()
        let pending = archive(id: session, questionID: id, answered: false)
        let answered = archive(id: session, questionID: id, answered: true)
        let first = try catalog.publish(pending)
        let question = pending.entries[0].question
        let correction = try #require(answered.entries[0].correction)
        let result = try catalog.recordCorrection(correction, for: question)
        #expect(result.revision == first.revision + 1)
        let duplicate = try catalog.recordCorrection(correction, for: question)
        #expect(duplicate == result)
        let changed = Question(id: id, sessionID: session, position: 0, pageIDs: [],
                               originalText: "Define a composite number.", kind: .open, isComplete: true)
        #expect(throws: CatalogError.questionChanged) {
            try catalog.recordCorrection(correction, for: changed)
        }
        #expect(catalog.snapshot(for: session) == result)
    }

    @Test func packetRoundTripAndSizeLimit() throws {
        let snapshot = SessionSnapshot(revision: 1, archive: archive(id: UUID(), questionID: UUID(), answered: true))
        let packet = SyncPacket(snapshot: snapshot)
        #expect(try SyncPacket.decode(packet.encoded()) == packet)
        let oversized = Data(count: SyncPacket.maximumBytes + 1)
        #expect(throws: SyncPacketError.packetTooLarge) { try SyncPacket.decode(oversized) }
    }

    @Test func preferencesSurviveStoreRecreation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("preferences.json")
        var preferences = CapturePreferences(mode: .liveSession)
        preferences.setZoom(3, for: .liveSession)
        try await PreferencesStore(file: file).save(preferences)
        let restored = try await PreferencesStore(file: file).load()
        #expect(restored == preferences)
    }
}
