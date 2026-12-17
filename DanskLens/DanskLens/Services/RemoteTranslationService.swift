import Foundation

enum RemoteTranslationProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case deepL
    case deepLPro
    case googleCloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None (offline only)"
        case .deepL: "DeepL API Free"
        case .deepLPro: "DeepL API Pro"
        case .googleCloud: "Google Cloud Translation"
        }
    }

    var keychainAccount: String {
        switch self {
        case .none: "none"
        case .deepL, .deepLPro: "deepl.apiKey"
        case .googleCloud: "google.apiKey"
        }
    }

    var keyHint: String {
        switch self {
        case .none: ""
        case .deepL, .deepLPro: "DeepL auth key (ends in :fx for the free tier)"
        case .googleCloud: "Google Cloud API key with the Translation API enabled"
        }
    }

    var endpoint: URL? {
        switch self {
        case .none: nil
        case .deepL: URL(string: "https://api-free.deepl.com/v2/translate")
        case .deepLPro: URL(string: "https://api.deepl.com/v2/translate")
        case .googleCloud: URL(string: "https://translation.googleapis.com/language/translate/v2")
        }
    }
}

/// Optional network fallback used only when on-device Danish → English is not
/// available on this OS/device, or when the on-device engine times out.
///
/// The API key lives in the Keychain and is never written to the sheet, a log,
/// or `UserDefaults`.
struct RemoteTranslationService: TranslationService {
    let provider: RemoteTranslationProvider
    var session: URLSession = .shared

    var identifier: String { provider.rawValue }

    private var apiKey: String? {
        guard provider != .none else { return nil }
        let key = KeychainStore.get(provider.keychainAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty == false) ? key : nil
    }

    func isAvailable() async -> Bool {
        provider != .none && apiKey != nil
    }

    func translate(_ texts: [String]) async throws -> [String: String] {
        let texts = Array(Set(texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }))
        guard !texts.isEmpty else { return [:] }
        guard provider != .none, let endpoint = provider.endpoint else {
            throw TranslationError.engineUnavailable
        }
        guard let apiKey else { throw TranslationError.missingAPIKey }

        switch provider {
        case .deepL, .deepLPro:
            return try await translateWithDeepL(texts, endpoint: endpoint, apiKey: apiKey)
        case .googleCloud:
            return try await translateWithGoogle(texts, endpoint: endpoint, apiKey: apiKey)
        case .none:
            throw TranslationError.engineUnavailable
        }
    }

    // MARK: - DeepL

    private struct DeepLResponse: Decodable {
        struct Translation: Decodable { let text: String }
        let translations: [Translation]
    }

    private func translateWithDeepL(
        _ texts: [String],
        endpoint: URL,
        apiKey: String
    ) async throws -> [String: String] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("DeepL-Auth-Key \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "text": texts,
            "source_lang": "DA",
            "target_lang": "EN-US"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try Self.validate(response)

        guard let decoded = try? JSONDecoder().decode(DeepLResponse.self, from: data),
              decoded.translations.count == texts.count
        else { throw TranslationError.decodingFailed }

        return Dictionary(uniqueKeysWithValues: zip(texts, decoded.translations.map(\.text)))
    }

    // MARK: - Google Cloud Translation

    private struct GoogleResponse: Decodable {
        struct Payload: Decodable {
            struct Translation: Decodable { let translatedText: String }
            let translations: [Translation]
        }
        let data: Payload
    }

    private func translateWithGoogle(
        _ texts: [String],
        endpoint: URL,
        apiKey: String
    ) async throws -> [String: String] {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = components?.url else { throw TranslationError.engineUnavailable }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "q": texts,
            "source": "da",
            "target": "en",
            "format": "text"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try Self.validate(response)

        guard let decoded = try? JSONDecoder().decode(GoogleResponse.self, from: data),
              decoded.data.translations.count == texts.count
        else { throw TranslationError.decodingFailed }

        let values = decoded.data.translations.map { $0.translatedText.htmlUnescaped }
        return Dictionary(uniqueKeysWithValues: zip(texts, values))
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw TranslationError.badResponse(http.statusCode)
        }
    }
}

private extension String {
    /// Google returns HTML entities even with `format: text` for some inputs.
    var htmlUnescaped: String {
        replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
