import Foundation
import SwiftData

/// One row of the master sheet. `danishKey` is the de-duplication key: the
/// normalised form of the Danish text, so "MÆLK", "mælk" and "Mælk." collapse
/// into a single row whose `timesScanned` counter grows over time.
@Model
final class ScanEntry {
    /// Normalised de-duplication key. Unique so a re-scan updates instead of inserting.
    @Attribute(.unique) var danishKey: String

    /// Danish text exactly as it was first recognised (nicest-looking casing wins).
    var danishText: String
    var englishText: String

    /// Stored as a raw string rather than the enum so that renaming a case in a
    /// future build can never fail to decode months of existing rows.
    var categoryRaw: String

    var dateAdded: Date
    var lastSeen: Date
    var timesScanned: Int
    var storeName: String
    var notes: String
    var isFavorite: Bool
    var sourceRaw: String

    /// Which translation engine produced `englishText` (apple / deepl / google / glossary).
    var engineRaw: String

    init(
        danishKey: String,
        danishText: String,
        englishText: String,
        category: ItemCategory = .other,
        dateAdded: Date = .now,
        lastSeen: Date = .now,
        timesScanned: Int = 1,
        storeName: String = "",
        notes: String = "",
        isFavorite: Bool = false,
        source: CaptureSource = .auto,
        engine: String = ""
    ) {
        self.danishKey = danishKey
        self.danishText = danishText
        self.englishText = englishText
        self.categoryRaw = category.rawValue
        self.dateAdded = dateAdded
        self.lastSeen = lastSeen
        self.timesScanned = timesScanned
        self.storeName = storeName
        self.notes = notes
        self.isFavorite = isFavorite
        self.sourceRaw = source.rawValue
        self.engineRaw = engine
    }

    var category: ItemCategory {
        get { ItemCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var source: CaptureSource {
        get { CaptureSource(rawValue: sourceRaw) ?? .auto }
        set { sourceRaw = newValue.rawValue }
    }
}

extension ScanEntry {
    /// Lower-cased, punctuation-stripped, whitespace-collapsed form used for
    /// de-duplication. Danish letters (æ ø å) are preserved deliberately —
    /// folding them would merge genuinely different words.
    static func normalisedKey(for text: String) -> String {
        let lowered = text.lowercased(with: Locale(identifier: "da_DK"))
        let stripped = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            if scalar == "-" || scalar == "'" { return Character(scalar) }
            return " "
        }
        return String(stripped)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }
}
