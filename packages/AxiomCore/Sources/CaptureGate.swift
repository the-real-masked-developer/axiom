import Foundation

/// A scene identifier is supplied by the upstream document/slide detector.
/// It must remain stable across small changes of framing and focus.
public struct CaptureObservation: Sendable, Equatable {
    public let sceneID: String
    public let isFocused: Bool
    public let isExposureSettled: Bool
    public let isReadable: Bool
    public let isStable: Bool

    public init(sceneID: String, isFocused: Bool, isExposureSettled: Bool,
                isReadable: Bool, isStable: Bool) {
        self.sceneID = sceneID
        self.isFocused = isFocused
        self.isExposureSettled = isExposureSettled
        self.isReadable = isReadable
        self.isStable = isStable
    }

    var isEligible: Bool {
        !sceneID.isEmpty && isFocused && isExposureSettled && isReadable && isStable
    }
}

public enum CaptureDecision: Sendable, Equatable {
    case waitingForQuality, waitingForStability, duplicate, paused, busy
    case capture(CaptureTicket)
}

public struct CaptureTicket: Sendable, Equatable {
    public let id: UUID
    public let sceneID: String
}

/// Single-owner state machine. Camera adapter serializes observations and completions.
/// No elapsed-time sleep or network dependency. Thresholds require device calibration.
public struct CaptureGate: Sendable {
    public private(set) var mode: CaptureMode
    public private(set) var isArmed = true
    public private(set) var activeTicket: CaptureTicket?
    private let requiredSamples: Int
    private var candidate: String?
    private var consecutive = 0
    private var captured: Set<String> = []

    public init(mode: CaptureMode, requiredSamples: Int = 2) {
        self.mode = mode
        self.requiredSamples = max(1, requiredSamples)
    }

    public mutating func setMode(_ mode: CaptureMode) {
        self.mode = mode
        clearCandidate()
        // An in-flight photo must finish; switching mode must not lose it.
        isArmed = true
    }

    public mutating func pause() {
        isArmed = false
        clearCandidate()
    }

    public mutating func resume() {
        isArmed = true
        clearCandidate()
    }

    public mutating func observe(_ observation: CaptureObservation) -> CaptureDecision {
        guard isArmed else { return .paused }
        guard activeTicket == nil else { return .busy }
        guard observation.isEligible else {
            clearCandidate()
            return .waitingForQuality
        }
        guard !captured.contains(observation.sceneID) else {
            clearCandidate()
            return .duplicate
        }
        if candidate == observation.sceneID {
            consecutive += 1
        } else {
            candidate = observation.sceneID
            consecutive = 1
        }
        guard consecutive >= requiredSamples else { return .waitingForStability }
        let ticket = CaptureTicket(id: UUID(), sceneID: observation.sceneID)
        activeTicket = ticket
        clearCandidate()
        return .capture(ticket)
    }

    /// Success means the camera produced a still, not that Photos or AI succeeded.
    /// A failed camera capture pauses to avoid unbounded automatic retries.
    @discardableResult
    public mutating func finish(_ ticket: CaptureTicket, capturedStill: Bool) -> Bool {
        guard activeTicket == ticket else { return false }
        activeTicket = nil
        clearCandidate()
        if capturedStill {
            captured.insert(ticket.sceneID)
            if mode == .singlePage { isArmed = false }
        } else {
            isArmed = false
        }
        return true
    }

    /// Start a new independent session only after any pending photo has finished.
    @discardableResult
    public mutating func resetSession() -> Bool {
        guard activeTicket == nil else { return false }
        captured.removeAll()
        clearCandidate()
        isArmed = true
        return true
    }

    private mutating func clearCandidate() {
        candidate = nil
        consecutive = 0
    }
}
