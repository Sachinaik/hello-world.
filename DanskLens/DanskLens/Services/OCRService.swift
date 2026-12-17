import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// One line of recognised text with its normalised Vision rect
/// (origin bottom-left, 0...1 in the *oriented* image space).
struct TextObservation: Sendable {
    let text: String
    let box: CGRect
    let confidence: Float
}

/// Danish text recognition on live camera frames.
///
/// Uses `VNRecognizeTextRequest` with `da-DK` so we keep per-frame control of
/// bounding boxes and throttling, which `DataScannerViewController` does not
/// expose. (See README for the DataScanner alternative.)
final class OCRService: @unchecked Sendable {
    /// True when this OS build can actually recognise Danish rather than
    /// silently falling back to English.
    static let supportsDanish: Bool = {
        let languages = (try? VNRecognizeTextRequest.supportedRecognitionLanguages(
            for: .accurate,
            revision: VNRecognizeTextRequest.currentRevision
        )) ?? []
        return languages.contains { $0.hasPrefix("da") }
    }()

    static var recognitionLanguages: [String] {
        supportsDanish ? ["da-DK", "en-US"] : ["en-US"]
    }

    private let liveRequest: VNRecognizeTextRequest
    private let detailedRequest: VNRecognizeTextRequest
    /// Vision requests are not thread-safe; all work funnels through here.
    private let lock = NSLock()

    init() {
        liveRequest = VNRecognizeTextRequest()
        liveRequest.recognitionLevel = .accurate
        liveRequest.usesLanguageCorrection = true
        liveRequest.automaticallyDetectsLanguage = false
        liveRequest.recognitionLanguages = OCRService.recognitionLanguages
        // Ignore specks of text smaller than ~1.4% of frame height: shelf noise.
        liveRequest.minimumTextHeight = 0.014

        detailedRequest = VNRecognizeTextRequest()
        detailedRequest.recognitionLevel = .accurate
        detailedRequest.usesLanguageCorrection = true
        detailedRequest.automaticallyDetectsLanguage = false
        detailedRequest.recognitionLanguages = OCRService.recognitionLanguages
        // Frozen frames: go after fine print too.
        detailedRequest.minimumTextHeight = 0.006
    }

    /// Live path. The camera connection is rotated to portrait, so buffers
    /// arrive upright and `.up` is the correct orientation.
    func recognize(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> [TextObservation] {
        lock.lock()
        defer { lock.unlock() }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        try handler.perform([liveRequest])
        return Self.observations(from: liveRequest)
    }

    /// Frozen-frame path: a second, finer pass over the still image.
    func recognizeDetailed(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> [TextObservation] {
        lock.lock()
        defer { lock.unlock() }
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        try handler.perform([detailedRequest])
        return Self.observations(from: detailedRequest)
    }

    private static func observations(from request: VNRecognizeTextRequest) -> [TextObservation] {
        guard let results = request.results else { return [] }
        return results.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return TextObservation(
                text: text,
                box: observation.boundingBox,
                confidence: candidate.confidence
            )
        }
    }
}
