import CoreGraphics
import Foundation

/// A phrase currently being tracked across frames.
struct TrackedPhrase: Identifiable, Sendable {
    let id: UUID
    /// De-duplication key for the database: the normalised form of the
    /// *most frequently recognised* spelling of this phrase.
    var key: String
    /// Folded form of `key` (æ→ae, ø→oe, å→aa, diacritics stripped) used to
    /// decide whether two frames show the same physical label. OCR flips
    /// between "MÆLK" and "MAELK" constantly; both fold to "maelk".
    var matchKey: String
    /// Winning raw recognition, shown on the pill and written to the sheet.
    var danishText: String
    /// Vote tally per recognised spelling: `normalised key → times seen`.
    /// A one-off misread never outvotes the reading the camera keeps seeing.
    var readingCounts: [String: Int]
    /// Representative raw text for each recognised spelling.
    var readingTexts: [String: String]
    /// Smoothed, normalised Vision rect (origin bottom-left, 0...1).
    var normalizedRect: CGRect
    var confidence: Float
    var firstSeen: Date
    var lastSeen: Date
    /// When the phrase last *stopped* moving/changing; auto-save counts from here.
    var stableSince: Date
    /// Frames since this phrase was last matched — drives the anti-flicker grace period.
    var missedFrames: Int
    var hasBeenLogged: Bool

    var stableDuration: TimeInterval { Date.now.timeIntervalSince(stableSince) }
}

/// What the overlay actually draws: a tracked phrase mapped into view
/// coordinates and paired with its translation (if one has arrived yet).
struct OverlayItem: Identifiable, Equatable {
    let id: UUID
    let key: String
    let danishText: String
    let englishText: String?
    /// Rect in the preview view's coordinate space (origin top-left).
    let rect: CGRect
    let isLogged: Bool
    /// 0...1 progress towards the Smart Auto-Save threshold.
    let stabilityProgress: Double

    var isTranslated: Bool { !(englishText ?? "").isEmpty }
}
