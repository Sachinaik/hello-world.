import Foundation

/// Persistent phrase cache so a word seen last week translates instantly today.
///
/// Backed by a single JSON file in Application Support. Writes are coalesced so
/// the live camera loop never pays for disk I/O on the hot path.
actor TranslationCache {
    static let shared = TranslationCache()

    private struct Payload: Codable {
        var version: Int = 1
        var entries: [String: String]
    }

    private var entries: [String: String] = [:]
    private var loaded = false
    private var dirty = false
    private var flushTask: Task<Void, Never>?
    private let limit = 20_000

    private var fileURL: URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? URL.documentsDirectory
        let folder = base.appendingPathComponent("DanskLens", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("translation-cache.json")
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { return }
        entries = payload.entries
    }

    /// Cache lookups are keyed on the normalised Danish form so casing and
    /// trailing punctuation differences still hit.
    func value(for text: String) -> String? {
        loadIfNeeded()
        return entries[ScanEntry.normalisedKey(for: text)]
    }

    func values(for texts: [String]) -> [String: String] {
        loadIfNeeded()
        var result: [String: String] = [:]
        for text in texts {
            if let hit = entries[ScanEntry.normalisedKey(for: text)] {
                result[text] = hit
            }
        }
        return result
    }

    func store(_ translations: [String: String]) {
        guard !translations.isEmpty else { return }
        loadIfNeeded()
        for (danish, english) in translations where !english.isEmpty {
            entries[ScanEntry.normalisedKey(for: danish)] = english
        }
        if entries.count > limit {
            // Cheap bound: drop an arbitrary slice rather than tracking LRU for
            // a cache whose entries are a few dozen bytes each.
            entries = Dictionary(uniqueKeysWithValues: entries.suffix(limit - 2_000).map { ($0.key, $0.value) })
        }
        dirty = true
        scheduleFlush()
    }

    /// Seed the cache from existing database rows at launch.
    func seed(_ pairs: [(danish: String, english: String)]) {
        loadIfNeeded()
        for pair in pairs where !pair.english.isEmpty {
            entries[ScanEntry.normalisedKey(for: pair.danish)] = pair.english
        }
    }

    func count() -> Int {
        loadIfNeeded()
        return entries.count
    }

    func removeAll() {
        entries = [:]
        loaded = true
        dirty = true
        scheduleFlush()
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    func flush() {
        guard dirty else { return }
        dirty = false
        let payload = Payload(entries: entries)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
