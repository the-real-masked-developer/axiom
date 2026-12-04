#if os(iOS)
import Foundation
import Photos
import Vision
import ImageIO

public enum LocalPhotoError: Error, Sendable {
    case permissionDenied, missingFile, saveFailed
}

/// Writes the original still to Photos with add-only access. The caller retains
/// the private source file until successful completion; no AI request is involved.
public enum LocalPhotoLibrary {
    public static func saveOriginal(at url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw LocalPhotoError.missingFile
        }
        let previous = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let status = previous == .notDetermined
            ? await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            : previous
        guard status == .authorized || status == .limited else {
            throw LocalPhotoError.permissionDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, fileURL: url, options: nil)
        }
    }
}

/// Local OCR, independent of the correction engine and Photos.
/// Coordinates are Vision normalized image coordinates (bottom-left origin).
/// Caller must reconstruct layout and verify incomplete/ambiguous transcription.
public enum LocalTextRecognizer {
    public static func recognize(file: URL) async throws -> [RecognizedLine] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            // The camera records rotation in EXIF, not by resampling the original pixels.
            let source = CGImageSourceCreateWithURL(file as CFURL, nil)
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
            let raw = (properties?[kCGImagePropertyOrientation as String] as? NSNumber)?.uint32Value
            let orientation = raw.flatMap { CGImagePropertyOrientation(rawValue: $0) } ?? .up
            let handler = VNImageRequestHandler(url: file, orientation: orientation, options: [:])
            try handler.perform([request])
            return (request.results ?? []).compactMap { observation in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let rect = observation.boundingBox
                return RecognizedLine(text: candidate.string, confidence: candidate.confidence,
                                      x: Double(rect.minX), y: Double(rect.minY),
                                      width: Double(rect.width), height: Double(rect.height))
            }
        }.value
    }
}
#endif
