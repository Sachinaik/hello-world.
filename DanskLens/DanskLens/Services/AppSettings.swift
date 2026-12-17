import Foundation
import Observation

/// Single source of truth for user preferences, backed by `UserDefaults`.
///
/// The properties are *stored* rather than computed on purpose: the
/// `@Observable` macro only tracks stored properties, so a computed
/// `UserDefaults` wrapper would persist fine but never redraw the UI.
/// `didSet` keeps the stored value and the defaults database in step.
@Observable
@MainActor
final class AppSettings {
    static let shared = AppSettings()

    private enum Key {
        static let loggingMode = "settings.loggingMode"
        static let stabilitySeconds = "settings.stabilitySeconds"
        static let minimumCharacters = "settings.minimumCharacters"
        static let storeName = "settings.storeName"
        static let hapticsEnabled = "settings.hapticsEnabled"
        static let fallbackProvider = "settings.fallbackProvider"
        static let autoCategorise = "settings.autoCategorise"
        static let maxOverlays = "settings.maxOverlays"
        static let mirrorToCSV = "settings.mirrorToCSV"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Logging behaviour: Smart Auto-Save or Tap to Save.
    var loggingMode: LoggingMode {
        didSet { defaults.set(loggingMode.rawValue, forKey: Key.loggingMode) }
    }

    /// How long a phrase must sit still before Smart Auto-Save logs it.
    var stabilitySeconds: Double {
        didSet {
            stabilitySeconds = min(max(stabilitySeconds, 0.5), 5.0)
            defaults.set(stabilitySeconds, forKey: Key.stabilitySeconds)
        }
    }

    /// Ignore short OCR noise ("1", "kr").
    var minimumCharacters: Int {
        didSet {
            minimumCharacters = min(max(minimumCharacters, 1), 8)
            defaults.set(minimumCharacters, forKey: Key.minimumCharacters)
        }
    }

    /// Optional `Location/Store` column value stamped onto new rows.
    var storeName: String {
        didSet { defaults.set(storeName, forKey: Key.storeName) }
    }

    var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: Key.hapticsEnabled) }
    }

    var fallbackProvider: RemoteTranslationProvider {
        didSet { defaults.set(fallbackProvider.rawValue, forKey: Key.fallbackProvider) }
    }

    var autoCategorise: Bool {
        didSet { defaults.set(autoCategorise, forKey: Key.autoCategorise) }
    }

    /// Cap on simultaneously drawn pills — keeps dense ingredient lists legible.
    var maxOverlays: Int {
        didSet {
            maxOverlays = min(max(maxOverlays, 3), 30)
            defaults.set(maxOverlays, forKey: Key.maxOverlays)
        }
    }

    /// Append every new row to the plain-text master CSV as well as the .xlsx.
    var mirrorToCSV: Bool {
        didSet { defaults.set(mirrorToCSV, forKey: Key.mirrorToCSV) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        loggingMode = LoggingMode(rawValue: defaults.string(forKey: Key.loggingMode) ?? "") ?? .smartAuto
        let storedStability = defaults.double(forKey: Key.stabilitySeconds)
        stabilitySeconds = storedStability > 0 ? min(max(storedStability, 0.5), 5.0) : 1.5
        let storedMinimum = defaults.integer(forKey: Key.minimumCharacters)
        minimumCharacters = storedMinimum > 0 ? min(storedMinimum, 8) : 2
        storeName = defaults.string(forKey: Key.storeName) ?? ""
        hapticsEnabled = defaults.object(forKey: Key.hapticsEnabled) as? Bool ?? true
        fallbackProvider = RemoteTranslationProvider(
            rawValue: defaults.string(forKey: Key.fallbackProvider) ?? ""
        ) ?? .none
        autoCategorise = defaults.object(forKey: Key.autoCategorise) as? Bool ?? true
        let storedOverlays = defaults.integer(forKey: Key.maxOverlays)
        maxOverlays = storedOverlays > 0 ? min(max(storedOverlays, 3), 30) : 12
        mirrorToCSV = defaults.object(forKey: Key.mirrorToCSV) as? Bool ?? true
    }
}
