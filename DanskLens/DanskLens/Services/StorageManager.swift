import Foundation
import Observation
import SwiftData

/// Owns the SwiftData stack and every write to the master log.
///
/// All inserts funnel through `log(...)`, which is the de-duplicating upsert:
/// an exact Danish phrase that already exists bumps `timesScanned` and
/// `lastSeen` instead of adding a second row. That is what keeps the sheet
/// usable after months of daily shopping.
@Observable
@MainActor
final class StorageManager {
    static let shared = StorageManager()

    let container: ModelContainer
    /// Set to a store error if persistence had to fall back to memory.
    private(set) var storeError: String?

    private(set) var totalEntries: Int = 0
    /// Most recent write, for the "Saved ✓" toast on the camera screen.
    private(set) var lastWrite: (danish: String, english: String, isNew: Bool)?

    var context: ModelContext { container.mainContext }

    init(inMemory: Bool = false) {
        let schema = Schema([ScanEntry.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Never lose the camera because the store failed to open.
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            // swiftlint:disable:next force_try
            container = try! ModelContainer(for: schema, configurations: [fallback])
            storeError = "Saved scans could not be opened (\(error.localizedDescription)). This session is not being saved to disk."
        }
        refreshCount()
    }

    // MARK: - Reads

    func refreshCount() {
        totalEntries = (try? context.fetchCount(FetchDescriptor<ScanEntry>())) ?? 0
    }

    func entry(forKey key: String) -> ScanEntry? {
        var descriptor = FetchDescriptor<ScanEntry>(predicate: #Predicate { $0.danishKey == key })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func allEntries() -> [ScanEntry] {
        let descriptor = FetchDescriptor<ScanEntry>(
            sortBy: [SortDescriptor(\.lastSeen, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Detached rows for the exporter, oldest first so the sheet reads like a diary.
    func sheetRows() -> [SheetRow] {
        let descriptor = FetchDescriptor<ScanEntry>(
            sortBy: [SortDescriptor(\.dateAdded, order: .forward)]
        )
        let entries = (try? context.fetch(descriptor)) ?? []
        return entries.map {
            SheetRow(
                dateAdded: $0.dateAdded,
                lastSeen: $0.lastSeen,
                danishText: $0.danishText,
                englishText: $0.englishText,
                category: $0.category.rawValue,
                timesScanned: $0.timesScanned,
                store: $0.storeName,
                notes: $0.notes
            )
        }
    }

    /// Danish/English pairs used to warm the translation cache at launch.
    func cacheSeed(limit: Int = 4_000) -> [(danish: String, english: String)] {
        var descriptor = FetchDescriptor<ScanEntry>(
            sortBy: [SortDescriptor(\.lastSeen, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let entries = (try? context.fetch(descriptor)) ?? []
        return entries.map { (danish: $0.danishText, english: $0.englishText) }
    }

    // MARK: - Writes

    struct LogResult {
        let entry: ScanEntry
        let isNew: Bool
    }

    /// De-duplicating upsert. Returns nil only if the text was empty.
    @discardableResult
    func log(
        danishText: String,
        englishText: String,
        category: ItemCategory? = nil,
        source: CaptureSource = .auto,
        engine: String = "",
        notes: String? = nil
    ) -> LogResult? {
        let danish = danishText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !danish.isEmpty else { return nil }

        let key = ScanEntry.normalisedKey(for: danish)
        guard !key.isEmpty else { return nil }

        let english = englishText.trimmingCharacters(in: .whitespacesAndNewlines)
        let settings = AppSettings.shared
        let resolvedCategory = category
            ?? (settings.autoCategorise
                ? CategoryClassifier.category(forDanish: danish, english: english)
                : .other)

        if let existing = entry(forKey: key) {
            existing.timesScanned += 1
            existing.lastSeen = .now
            // Back-fill a translation that was missing when the row was created.
            if existing.englishText.isEmpty, !english.isEmpty {
                existing.englishText = english
                existing.engineRaw = engine
                if settings.autoCategorise, existing.category == .other {
                    existing.category = resolvedCategory
                }
            }
            if existing.storeName.isEmpty, !settings.storeName.isEmpty {
                existing.storeName = settings.storeName
            }
            if let notes, !notes.isEmpty { existing.notes = notes }
            save()
            lastWrite = (existing.danishText, existing.englishText, false)
            appendToMirror(existing)
            return LogResult(entry: existing, isNew: false)
        }

        let entry = ScanEntry(
            danishKey: key,
            danishText: danish,
            englishText: english,
            category: resolvedCategory,
            storeName: settings.storeName,
            notes: notes ?? "",
            source: source,
            engine: engine
        )
        context.insert(entry)
        save()
        totalEntries += 1
        lastWrite = (entry.danishText, entry.englishText, true)
        appendToMirror(entry)
        return LogResult(entry: entry, isNew: true)
    }

    func delete(_ entries: [ScanEntry]) {
        for entry in entries { context.delete(entry) }
        save()
        refreshCount()
    }

    func deleteAll() {
        try? context.delete(model: ScanEntry.self)
        save()
        refreshCount()
    }

    func save() {
        guard context.hasChanges else { return }
        do {
            try context.save()
        } catch {
            storeError = error.localizedDescription
        }
    }

    /// Mirrors a single row into the append-only master CSV, off the main actor.
    private func appendToMirror(_ entry: ScanEntry) {
        guard AppSettings.shared.mirrorToCSV else { return }
        let row = SheetRow(
            dateAdded: entry.dateAdded,
            lastSeen: entry.lastSeen,
            danishText: entry.danishText,
            englishText: entry.englishText,
            category: entry.category.rawValue,
            timesScanned: entry.timesScanned,
            store: entry.storeName,
            notes: entry.notes
        )
        Task.detached(priority: .utility) {
            ExcelExporter.appendToCSV(row)
        }
    }

    // MARK: - Export

    enum ExportFormat: String, CaseIterable, Identifiable {
        case excel = "Excel (.xlsx)"
        case csv = "CSV (.csv)"
        var id: String { rawValue }
    }

    /// Regenerates the master file(s) and returns the URL to share.
    func exportMasterSheet(format: ExportFormat) async throws -> URL {
        let rows = sheetRows()
        return try await Task.detached(priority: .userInitiated) {
            switch format {
            case .excel: try ExcelExporter.writeWorkbook(rows: rows)
            case .csv: try ExcelExporter.writeCSV(rows: rows)
            }
        }.value
    }
}
