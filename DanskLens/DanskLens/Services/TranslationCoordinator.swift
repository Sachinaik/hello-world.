import Foundation

struct TranslationOutcome: Sendable, Equatable {
    let english: String
    let engine: String
}

/// Routes Danish → English through the engines in priority order and keeps the
/// persistent phrase cache warm.
///
/// Order: persistent cache → bundled glossary (exact hits only) →
/// Apple on-device → configured API fallback → glossary compound guess.
actor TranslationCoordinator {
    static let shared = TranslationCoordinator()

    private let cache = TranslationCache.shared
    private let apple = AppleTranslationService()
    private var inFlight: Set<String> = []

    /// Last engine that successfully answered — surfaced in Settings.
    private(set) var lastSuccessfulEngine: String = ""

    private func remote() async -> RemoteTranslationService? {
        let provider = await MainActor.run { AppSettings.shared.fallbackProvider }
        guard provider != .none else { return nil }
        let service = RemoteTranslationService(provider: provider)
        return await service.isAvailable() ? service : nil
    }

    /// Instant, non-async lookup for values already known locally.
    /// Used by the overlay so a cached pill never waits a single frame.
    func cachedOutcome(for text: String) async -> TranslationOutcome? {
        if let hit = await cache.value(for: text) {
            return TranslationOutcome(english: hit, engine: "cache")
        }
        return nil
    }

    func translate(_ texts: [String]) async -> [String: TranslationOutcome] {
        let candidates = texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !candidates.isEmpty else { return [:] }

        var results: [String: TranslationOutcome] = [:]
        var remaining: [String] = []

        // 1. Persistent cache.
        let cached = await cache.values(for: candidates)
        for text in candidates {
            if let hit = cached[text] {
                results[text] = TranslationOutcome(english: hit, engine: "cache")
            } else {
                remaining.append(text)
            }
        }
        guard !remaining.isEmpty else { return results }

        // 2. Bundled glossary, exact matches only (fast and dependable).
        var stillRemaining: [String] = []
        for text in remaining {
            if let hit = BuiltInGlossary.table[ScanEntry.normalisedKey(for: text)] {
                results[text] = TranslationOutcome(english: hit.capitalizedFirst, engine: "glossary")
            } else {
                stillRemaining.append(text)
            }
        }
        remaining = stillRemaining

        // Avoid stacking duplicate network / session work for the same phrase.
        remaining = remaining.filter { !inFlight.contains(ScanEntry.normalisedKey(for: $0)) }
        guard !remaining.isEmpty else {
            await cache.store(results.mapValues(\.english))
            return results
        }
        let claimed = Set(remaining.map { ScanEntry.normalisedKey(for: $0) })
        inFlight.formUnion(claimed)
        defer { inFlight.subtract(claimed) }

        // 3. Apple on-device translation.
        if await apple.isAvailable() {
            if let batch = try? await apple.translate(remaining) {
                for (danish, english) in batch {
                    results[danish] = TranslationOutcome(english: english, engine: "apple")
                }
                remaining.removeAll { batch[$0] != nil }
                if !batch.isEmpty { lastSuccessfulEngine = "apple" }
            }
        }

        // 4. Configured API fallback.
        if !remaining.isEmpty, let remote = await remote() {
            if let batch = try? await remote.translate(remaining) {
                for (danish, english) in batch {
                    results[danish] = TranslationOutcome(english: english, engine: remote.identifier)
                }
                remaining.removeAll { batch[$0] != nil }
                if !batch.isEmpty { lastSuccessfulEngine = remote.identifier }
            }
        }

        // 5. Last resort: glossary word-by-word for compound labels.
        for text in remaining {
            if let hit = BuiltInGlossary.lookup(text) {
                results[text] = TranslationOutcome(english: hit.capitalizedFirst, engine: "glossary")
            }
        }

        await cache.store(results.mapValues(\.english))
        return results
    }

    func seedCacheFromDatabase(_ pairs: [(danish: String, english: String)]) async {
        await cache.seed(pairs)
    }

    func clearCache() async {
        await cache.removeAll()
    }

    func cachedPhraseCount() async -> Int {
        await cache.count()
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return String(first).uppercased() + dropFirst()
    }
}
