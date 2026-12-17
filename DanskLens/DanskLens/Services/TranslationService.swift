import Foundation

/// Danish → English translation back end.
///
/// Everything in the app talks to translation through this protocol, so the
/// on-device Apple engine, a remote API fallback, and the bundled glossary are
/// interchangeable and independently testable.
protocol TranslationService: Sendable {
    var identifier: String { get }

    /// Whether this engine can serve requests right now (models installed,
    /// API key present, network reachable enough to try…).
    func isAvailable() async -> Bool

    /// Translate a batch. Returns a map keyed by the *input* strings; a missing
    /// key means "this engine could not translate that string" rather than an error.
    func translate(_ texts: [String]) async throws -> [String: String]

    /// Give the engine a chance to pre-download / warm up. No-op by default.
    func prepare() async throws
}

extension TranslationService {
    func prepare() async throws {}

    func translate(_ text: String) async throws -> String? {
        try await translate([text])[text]
    }
}

enum TranslationError: LocalizedError {
    case engineUnavailable
    case missingAPIKey
    case badResponse(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .engineUnavailable: "No Danish → English translation engine is available."
        case .missingAPIKey: "Add an API key in Settings to use the fallback translator."
        case .badResponse(let code): "The translation service returned HTTP \(code)."
        case .decodingFailed: "The translation service returned an unexpected response."
        }
    }
}

/// Availability of the on-device Apple Translation models.
enum OfflineModelState: Equatable, Sendable {
    /// Danish → English is installed and ready offline.
    case installed
    /// Supported by the OS but the language pack still needs downloading.
    case needsDownload
    /// This OS build / device cannot do Danish → English on device.
    case unsupported
    case unknown

    var isUsable: Bool { self == .installed }
}
