#if os(iOS)
@preconcurrency import AVFoundation
import CoreVideo
import CryptoKit
import Foundation
import ImageIO
import Vision

public enum NativeCameraError: Error, Sendable {
    case permissionDenied, unavailable, configurationFailed, captureFailed
}

public enum CameraEvent: Sendable {
    case configured(zooms: [Double], activeZoom: Double)
    case decision(CaptureDecision)
    case photo(URL)
    case failure(String)
}

/// All capture-session mutations and frame decisions run on one serial queue.
/// The preview session is exposed only for attachment to AVCaptureVideoPreviewLayer.
/// The caller must stop the camera when leaving the foreground capture screen.
/// This class is not a background camera or recording service.
public final class NativeCamera: NSObject, @unchecked Sendable {
    public let previewSession = AVCaptureSession()
    private let queue = DispatchQueue(label: "axiom.camera", qos: .userInitiated)
    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let directory: URL
    private let event: @Sendable (CameraEvent) -> Void
    private var gate = CaptureGate(mode: .singlePage)
    private var preferences = CapturePreferences()
    private var device: AVCaptureDevice?
    private var configured = false
    private var running = false
    private var lastAnalysis: UInt64 = 0
    private var previousGrid: [Double]?
    private var pending: [Int64: (ticket: CaptureTicket, context: CapturePageContext)] = [:]
    private var documentID = UUID()
    private var nextPageSequence = 0
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var lastDecision: CaptureDecision?

    public init(directory: URL, event: @escaping @Sendable (CameraEvent) -> Void) {
        self.directory = directory
        self.event = event
        super.init()
    }

    /// The caller must check foreground/capture-view visibility again after awaiting permission.
    public static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    public func start(preferences: CapturePreferences) {
        queue.async { [self] in
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                event(.failure("Accès caméra refusé."))
                return
            }
            do {
                if self.preferences.mode != preferences.mode { resetDocument() }
                self.preferences = preferences
                if !configured { try configure() }
                gate.setMode(preferences.mode)
                previousGrid = nil
                lastAnalysis = 0
                try applyPreferredZoom()
                if !previewSession.isRunning { previewSession.startRunning() }
                running = previewSession.isRunning
                if !running { event(.failure("Caméra indisponible.")) }
            } catch {
                running = false
                event(.failure(error.localizedDescription))
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            gate.pause()
            previousGrid = nil
            if previewSession.isRunning { previewSession.stopRunning() }
        }
    }

    public func pause() {
        queue.async { [self] in gate.pause(); emit(.paused) }
    }

    public func resume() {
        queue.async { [self] in
            guard running else { return }
            previousGrid = nil
            gate.resume()
            lastDecision = nil
        }
    }

    public func select(mode: CaptureMode) {
        queue.async { [self] in
            if preferences.mode != mode {
                guard gate.activeTicket == nil else { return }
                resetDocument()
                _ = gate.resetSession()
            }
            preferences.mode = mode
            gate.setMode(mode)
            previousGrid = nil
            do { try applyPreferredZoom() }
            catch { gate.pause(); event(.failure(error.localizedDescription)) }
        }
    }

    public func selectZoom(_ displayZoom: Double) {
        queue.async { [self] in
            guard let device, supportedZooms(device).contains(displayZoom) else { return }
            preferences.setZoom(displayZoom, for: preferences.mode)
            do { try applyPreferredZoom() }
            catch { gate.pause(); event(.failure(error.localizedDescription)) }
        }
    }

    public func newSession() {
        queue.async { [self] in
            if gate.resetSession() {
                resetDocument()
                previousGrid = nil
                lastDecision = nil
            }
        }
    }

    private func configure() throws {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera,
                          .builtInWideAngleCamera],
            mediaType: .video, position: .back
        )
        guard let chosen = discovery.devices.first(where: { $0.deviceType == .builtInTripleCamera })
                ?? discovery.devices.first(where: { $0.deviceType == .builtInDualWideCamera })
                ?? discovery.devices.first(where: { $0.deviceType == .builtInDualCamera })
                ?? discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
        else { throw NativeCameraError.unavailable }
        let input = try AVCaptureDeviceInput(device: chosen)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        previewSession.beginConfiguration()
        defer { previewSession.commitConfiguration() }
        previewSession.sessionPreset = .photo
        guard previewSession.canAddInput(input) else { throw NativeCameraError.configurationFailed }
        previewSession.addInput(input)
        guard previewSession.canAddOutput(output) else {
            previewSession.removeInput(input)
            throw NativeCameraError.configurationFailed
        }
        previewSession.addOutput(output)
        frames.alwaysDiscardsLateVideoFrames = true
        frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        guard previewSession.canAddOutput(frames) else {
            previewSession.removeOutput(output)
            previewSession.removeInput(input)
            throw NativeCameraError.configurationFailed
        }
        previewSession.addOutput(frames)
        frames.setSampleBufferDelegate(self, queue: queue)
        do {
            try chosen.lockForConfiguration()
            if chosen.isFocusModeSupported(.continuousAutoFocus) { chosen.focusMode = .continuousAutoFocus }
            if chosen.isExposureModeSupported(.continuousAutoExposure) { chosen.exposureMode = .continuousAutoExposure }
            chosen.unlockForConfiguration()
        } catch {
            frames.setSampleBufferDelegate(nil, queue: nil)
            previewSession.removeOutput(frames)
            previewSession.removeOutput(output)
            previewSession.removeInput(input)
            throw error
        }
        output.maxPhotoQualityPrioritization = .quality
        device = chosen
        rotation = AVCaptureDevice.RotationCoordinator(device: chosen, previewLayer: nil)
        configured = true
    }

    private func supportedZooms(_ device: AVCaptureDevice) -> [Double] {
        let multiplier = Double(device.displayVideoZoomFactorMultiplier)
        guard multiplier.isFinite, multiplier > 0 else { return [1] }
        let low = Double(device.minAvailableVideoZoomFactor) * multiplier
        let high = Double(device.maxAvailableVideoZoomFactor) * multiplier
        // Display presets; intermediate values may be sensor crops/digital zoom.
        let candidates = [0.5, 1, 2, 3, 5].filter { $0 >= low - 0.01 && $0 <= high + 0.01 }
        return candidates.isEmpty ? [low] : candidates
    }

    private func applyPreferredZoom() throws {
        guard let device else { throw NativeCameraError.unavailable }
        let options = supportedZooms(device)
        guard let zoom = preferences.effectiveZoom(for: preferences.mode, supported: options)
        else { throw NativeCameraError.unavailable }
        let multiplier = device.displayVideoZoomFactorMultiplier
        guard multiplier > 0 else { throw NativeCameraError.configurationFailed }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor,
                                     max(device.minAvailableVideoZoomFactor, CGFloat(zoom) / multiplier))
        previousGrid = nil
        lastDecision = nil
        event(.configured(zooms: options, activeZoom: zoom))
    }

    private func emit(_ decision: CaptureDecision) {
        guard lastDecision != decision else { return }
        lastDecision = decision
        event(.decision(decision))
    }

    private func resetDocument() {
        documentID = UUID()
        nextPageSequence = 0
    }

    private func capture(_ ticket: CaptureTicket) {
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
           let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .quality
        let single = preferences.mode == .singlePage
        let context = CapturePageContext(pageID: ticket.id, sessionID: single ? ticket.id : documentID,
                                         sequence: single ? 0 : nextPageSequence, mode: preferences.mode)
        if !single { nextPageSequence += 1 }
        pending[settings.uniqueID] = (ticket, context)
        output.capturePhoto(with: settings, delegate: self)
    }

    private func complete(id: Int64, data: Data?, message: String?) {
        guard let pendingCapture = pending.removeValue(forKey: id) else { return }
        let ticket = pendingCapture.ticket
        guard let data, !data.isEmpty, message == nil else {
            gate.finish(ticket, capturedStill: false)
            event(.failure(message ?? "Capture échouée."))
            return
        }
        // Persist original bytes before OCR/Photos. JPEG is requested by default.
        let file = directory.appendingPathComponent(ticket.id.uuidString).appendingPathExtension("jpg")
        do {
            // Preserve the original even if writing the grouping metadata fails.
            var metadataFailure: String?
            do { try pendingCapture.context.save(beside: file) }
            catch { metadataFailure = error.localizedDescription }
            try data.write(to: file, options: .atomic)
            gate.finish(ticket, capturedStill: true)
            event(.photo(file))
            if let metadataFailure {
                gate.pause()
                event(.failure("Ordre de capture non enregistré : \(metadataFailure)"))
            }
            if !gate.isArmed { emit(.paused) }
        } catch {
            gate.finish(ticket, capturedStill: false)
            event(.failure("Écriture du cliché impossible : \(error.localizedDescription)"))
        }
    }
}

extension NativeCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        guard running, gate.isArmed, gate.activeTicket == nil, let device,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        // Initial workload cap (not a measured optimum); adjust using real-device benchmarks.
        guard now - lastAnalysis >= 120_000_000 else { return }
        lastAnalysis = now
        let focused = !device.isAdjustingFocus
        let exposed = !device.isAdjustingExposure
        let quality = FrameQuality.measure(buffer)
        let stable = previousGrid.map { FrameQuality.difference($0, quality.grid) < 0.035 } ?? false
        previousGrid = quality.grid
        var scene = ""
        var readable = false
        if focused && exposed && stable && quality.sharpness >= 0.012 {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            // Video buffers arrive in the sensor's orientation; prefer horizon metadata.
            let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
            let orientation: CGImagePropertyOrientation
            switch Int(angle.rounded()).quotientAndRemainder(dividingBy: 360).remainder {
            case 90: orientation = .right
            case 180: orientation = .down
            case 270, -90: orientation = .left
            default: orientation = .up
            }
            do {
                try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation).perform([request])
                let candidates = (request.results ?? []).compactMap { $0.topCandidates(1).first }
                let text = candidates.map(\.string).joined(separator: " ")
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let confidence = candidates.isEmpty ? 0 : candidates.reduce(Float(0)) { $0 + $1.confidence } / Float(candidates.count)
                readable = text.count >= 12 && confidence >= 0.70
                if readable {
                    scene = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                }
            } catch { readable = false }
        }
        let decision = gate.observe(.init(sceneID: scene, isFocused: focused,
                                         isExposureSettled: exposed, isReadable: readable,
                                         isStable: stable))
        emit(decision)
        if case let .capture(ticket) = decision { capture(ticket) }
    }
}

extension NativeCamera: AVCapturePhotoCaptureDelegate {
    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                            error: (any Error)?) {
        let id = photo.resolvedSettings.uniqueID
        let bytes = photo.fileDataRepresentation()
        let message = error?.localizedDescription
        queue.async { [self] in complete(id: id, data: bytes, message: message) }
    }

    public func photoOutput(_ output: AVCapturePhotoOutput,
                            didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                            error: (any Error)?) {
        guard let error else { return }
        let id = resolvedSettings.uniqueID
        let message = error.localizedDescription
        queue.async { [self] in complete(id: id, data: nil, message: message) }
    }
}

/// Initial luma heuristics only. Thresholds require calibration with printed pages and projection.
private enum FrameQuality {
    struct Result { let grid: [Double]; let sharpness: Double }

    static func measure(_ buffer: CVPixelBuffer) -> Result {
        guard CVPixelBufferGetPlaneCount(buffer) > 0 else { return .init(grid: [], sharpness: 0) }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
            return .init(grid: [], sharpness: 0)
        }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width >= 32, height >= 32 else { return .init(grid: [], sharpness: 0) }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var grid: [Double] = []
        grid.reserveCapacity(24 * 24)
        for y in 0..<24 {
            for x in 0..<24 {
                let px = (2 * x + 1) * width / 48
                let py = (2 * y + 1) * height / 48
                grid.append(Double(pixels[py * stride + px]) / 255)
            }
        }
        var sum = 0.0, count = 0
        let step = max(3, min(width, height) / 160)
        for y in Swift.stride(from: 2, to: height - 2, by: step) {
            for x in Swift.stride(from: 2, to: width - 2, by: step) {
                let i = y * stride + x
                let center = 4 * Int(pixels[i])
                let neighbors = Int(pixels[i - 2]) + Int(pixels[i + 2])
                    + Int(pixels[i - 2 * stride]) + Int(pixels[i + 2 * stride])
                sum += Double(abs(center - neighbors)) / 1020
                count += 1
            }
        }
        return .init(grid: grid, sharpness: count > 0 ? sum / Double(count) : 0)
    }

    static func difference(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return 1 }
        return zip(lhs, rhs).reduce(0.0) { $0 + abs($1.0 - $1.1) } / Double(lhs.count)
    }
}
#endif
