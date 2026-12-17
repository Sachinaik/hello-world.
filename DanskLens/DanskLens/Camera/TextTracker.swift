import CoreGraphics
import Foundation

/// Frame-to-frame smoothing for the live overlay.
///
/// Raw Vision output is jittery: boxes wobble by a few percent every frame, a
/// line can drop out for one frame, and OCR flips characters — Danish æ/ø/å in
/// particular alternate with ae/oe/aa between frames. Drawing that directly
/// produces unreadable strobing and duplicate pills. The tracker:
///
///  * identifies a label by its *folded* text (æ→ae …), so spelling wobble
///    stays one pill instead of spawning a second;
///  * falls back to box overlap + string similarity for bigger misreads;
///  * votes on which spelling is correct, so a single bad frame never ends up
///    in the spreadsheet;
///  * smooths the box with an exponential moving average;
///  * keeps an unmatched track alive for a grace period rather than deleting
///    it the instant one frame misses;
///  * records `stableSince`, which Smart Auto-Save counts from — and resets it
///    only on real movement or a real change of wording.
struct TextTracker {
    /// Weight of the newest box in the moving average (0 = frozen, 1 = raw).
    var smoothing: CGFloat = 0.35
    /// Frames a track survives without a match before it disappears.
    var graceFrames: Int = 6
    /// Centre movement (as a fraction of frame size) that counts as "moved".
    var movementTolerance: CGFloat = 0.035
    /// Minimum overlap for a fuzzy (non-identical text) match.
    var minimumOverlap: CGFloat = 0.35
    /// Minimum folded-string similarity for a fuzzy match.
    var minimumSimilarity: Double = 0.7
    /// Reject lines shorter than this many characters.
    var minimumCharacters: Int = 2

    private var tracks: [UUID: TrackedPhrase] = [:]

    mutating func reset() { tracks.removeAll() }

    mutating func markLogged(key: String) {
        for (id, track) in tracks where track.key == key {
            tracks[id]?.hasBeenLogged = true
        }
    }

    /// Feed one frame of recognitions; get back the phrases worth drawing.
    mutating func update(with observations: [TextObservation], now: Date = .now) -> [TrackedPhrase] {
        let candidates = observations.filter {
            let key = ScanEntry.normalisedKey(for: $0.text)
            return key.replacingOccurrences(of: " ", with: "").count >= minimumCharacters
        }

        var unmatched = Set(tracks.keys)
        var claimed = Set<UUID>()

        for observation in candidates {
            let key = ScanEntry.normalisedKey(for: observation.text)
            let matchKey = Self.folded(key)

            // 1. Same folded text as a live track — the common case, including
            //    æ/ae style wobble.
            var matchID = tracks.first { entry in
                entry.value.matchKey == matchKey && !claimed.contains(entry.key)
            }?.key

            // 2. Otherwise the best-overlapping track with similar text.
            if matchID == nil {
                var bestScore = 0.0
                for (id, track) in tracks where !claimed.contains(id) {
                    let overlap = Self.overlapRatio(track.normalizedRect, observation.box)
                    guard overlap >= minimumOverlap else { continue }
                    let similarity = Self.similarity(track.matchKey, matchKey)
                    guard similarity >= minimumSimilarity else { continue }
                    let score = Double(overlap) * 0.4 + similarity * 0.6
                    if score > bestScore {
                        bestScore = score
                        matchID = id
                    }
                }
            }

            if let id = matchID, var track = tracks[id] {
                claimed.insert(id)
                unmatched.remove(id)

                let smoothed = Self.blend(track.normalizedRect, observation.box, factor: smoothing)
                let moved = Self.centreDistance(track.normalizedRect, smoothed) > movementTolerance

                track.normalizedRect = smoothed
                track.confidence = track.confidence * 0.6 + observation.confidence * 0.4
                track.lastSeen = now
                track.missedFrames = 0

                // Vote: the spelling seen most often wins.
                track.readingCounts[key, default: 0] += 1
                if track.readingTexts[key] == nil || observation.text.count > (track.readingTexts[key]?.count ?? 0) {
                    track.readingTexts[key] = observation.text
                }
                let previousKey = track.key
                let winner = Self.modalReading(track.readingCounts)
                track.key = winner
                track.danishText = track.readingTexts[winner] ?? track.danishText
                track.matchKey = Self.folded(winner)

                // Only a genuine change of wording restarts the auto-save
                // countdown; a one-character misread must not.
                let wordingChanged = Self.folded(previousKey) != track.matchKey
                if moved || wordingChanged {
                    track.stableSince = now
                }
                tracks[id] = track
            } else {
                let id = UUID()
                claimed.insert(id)
                tracks[id] = TrackedPhrase(
                    id: id,
                    key: key,
                    matchKey: matchKey,
                    danishText: observation.text,
                    readingCounts: [key: 1],
                    readingTexts: [key: observation.text],
                    normalizedRect: observation.box,
                    confidence: observation.confidence,
                    firstSeen: now,
                    lastSeen: now,
                    stableSince: now,
                    missedFrames: 0,
                    hasBeenLogged: false
                )
            }
        }

        // Grace period for tracks that missed this frame.
        for id in unmatched {
            guard var track = tracks[id] else { continue }
            track.missedFrames += 1
            if track.missedFrames > graceFrames {
                tracks[id] = nil
            } else {
                tracks[id] = track
            }
        }

        // Largest text first: that is what the user is pointing the phone at.
        return tracks.values.sorted {
            ($0.normalizedRect.width * $0.normalizedRect.height)
                > ($1.normalizedRect.width * $1.normalizedRect.height)
        }
    }

    // MARK: - Text helpers

    /// Most-seen spelling, with a deterministic tie-break so the pill text
    /// cannot oscillate between two equally common readings.
    static func modalReading(_ counts: [String: Int]) -> String {
        counts.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        }?.key ?? ""
    }

    /// Comparison form: Danish letters expanded to their digraphs and any
    /// remaining diacritics stripped, so OCR variants collapse together.
    /// Only used for matching — the spreadsheet keeps the real spelling.
    static func folded(_ key: String) -> String {
        var output = ""
        output.reserveCapacity(key.count + 4)
        for character in key {
            switch character {
            case "æ": output += "ae"
            case "ø": output += "oe"
            case "å": output += "aa"
            case "œ": output += "oe"
            case "ß": output += "ss"
            default: output.append(character)
            }
        }
        return output.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US"))
    }

    // MARK: - Geometry & string helpers

    static func blend(_ old: CGRect, _ new: CGRect, factor: CGFloat) -> CGRect {
        CGRect(
            x: old.origin.x + (new.origin.x - old.origin.x) * factor,
            y: old.origin.y + (new.origin.y - old.origin.y) * factor,
            width: old.size.width + (new.size.width - old.size.width) * factor,
            height: old.size.height + (new.size.height - old.size.height) * factor
        )
    }

    static func centreDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = a.midX - b.midX
        let dy = a.midY - b.midY
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Intersection over union.
    static func overlapRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return 0 }
        let intersectionArea = intersection.width * intersection.height
        let unionArea = a.width * a.height + b.width * b.height - intersectionArea
        guard unionArea > 0 else { return 0 }
        return intersectionArea / unionArea
    }

    /// Normalised Levenshtein similarity in 0...1.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        if a.isEmpty || b.isEmpty { return 0 }
        // Cheap length gate: very different lengths are never the same label.
        let lengthRatio = Double(min(a.count, b.count)) / Double(max(a.count, b.count))
        if lengthRatio < 0.6 { return 0 }

        let lhs = Array(a), rhs = Array(b)
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)

        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = Double(previous[rhs.count])
        return 1 - distance / Double(max(lhs.count, rhs.count))
    }
}
