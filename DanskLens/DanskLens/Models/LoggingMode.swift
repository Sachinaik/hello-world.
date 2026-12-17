import Foundation

/// Controls how aggressively detected phrases reach the master sheet.
enum LoggingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Log automatically once a phrase has been stable in view long enough.
    case smartAuto = "smartAuto"
    /// Only log when the user taps a translation pill.
    case tapToSave = "tapToSave"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartAuto: "Smart Auto-Save"
        case .tapToSave: "Tap to Save"
        }
    }

    var subtitle: String {
        switch self {
        case .smartAuto:
            "Logs a phrase after it stays steady in view, then de-duplicates it against the sheet."
        case .tapToSave:
            "Nothing is written until you tap a translation on screen."
        }
    }
}

/// How an entry first reached the database — useful when auditing the sheet.
enum CaptureSource: String, Codable, Sendable {
    case auto
    case tap
    case manual
}
