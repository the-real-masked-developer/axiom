import Foundation

public struct CapturePreferences: Codable, Equatable, Sendable {
    public var mode: CaptureMode
    private var presets: [CaptureMode: Double]

    public init(mode: CaptureMode = .singlePage) {
        self.mode = mode
        self.presets = [.singlePage: 1, .multiPage: 1, .liveSession: 1]
    }

    public func preferredZoom(for mode: CaptureMode) -> Double {
        let value = presets[mode] ?? 1
        return value.isFinite && value > 0 ? value : 1
    }

    @discardableResult
    public mutating func setZoom(_ zoom: Double, for mode: CaptureMode) -> Bool {
        guard zoom.isFinite, zoom > 0 else { return false }
        presets[mode] = zoom
        return true
    }

    /// Only actual device-provided display presets are eligible.
    public func effectiveZoom(for mode: CaptureMode, supported: [Double]) -> Double? {
        let options = supported.filter { $0.isFinite && $0 > 0 }
        let preferred = preferredZoom(for: mode)
        return options.min { abs(log($0 / preferred)) < abs(log($1 / preferred)) }
    }
}
