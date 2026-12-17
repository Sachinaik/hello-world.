import UIKit

/// Tiny haptic façade. Generators are kept warm so the tap that confirms a new
/// row lands immediately rather than a frame late.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notification = UINotificationFeedbackGenerator()

    static func prepare() {
        light.prepare()
        medium.prepare()
        rigid.prepare()
    }

    /// A brand-new word reached the master sheet.
    static func logged(isNew: Bool) {
        guard AppSettings.shared.hapticsEnabled else { return }
        if isNew {
            medium.impactOccurred(intensity: 0.9)
        } else {
            light.impactOccurred(intensity: 0.5)
        }
        medium.prepare()
        light.prepare()
    }

    static func freeze() {
        guard AppSettings.shared.hapticsEnabled else { return }
        rigid.impactOccurred()
        rigid.prepare()
    }

    static func failure() {
        guard AppSettings.shared.hapticsEnabled else { return }
        notification.notificationOccurred(.error)
    }
}
