import SwiftUI

/// Every control lives in the bottom ~200 pt of the 6.7" screen so it is
/// reachable with one thumb while the other hand holds a basket.
struct CameraControlBar: View {
    @Bindable var settings: AppSettings
    let isFrozen: Bool
    let isTorchOn: Bool
    let zoomLabel: String
    let savedCount: Int

    let onFreeze: () -> Void
    let onTorch: () -> Void
    let onHistory: () -> Void
    let onSettings: () -> Void
    let onCycleMode: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            // Mode + counter strip
            HStack(spacing: 10) {
                Button(action: onCycleMode) {
                    HStack(spacing: 6) {
                        Image(systemName: settings.loggingMode == .smartAuto
                              ? "sparkles.rectangle.stack" : "hand.tap")
                        Text(settings.loggingMode.title)
                    }
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)

                Spacer(minLength: 0)

                Label("\(savedCount)", systemImage: "tablecells")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityLabel("\(savedCount) words in the master sheet")
            }
            .padding(.horizontal, 20)

            // Primary row: torch · freeze · history
            HStack(spacing: 22) {
                CircleControl(
                    systemImage: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                    tint: isTorchOn ? .yellow : .white,
                    accessibilityLabel: isTorchOn ? "Turn flashlight off" : "Turn flashlight on",
                    action: onTorch
                )

                Button(action: onFreeze) {
                    ZStack {
                        Circle()
                            .fill(isFrozen ? Color.accentColor : Color.white.opacity(0.18))
                            .frame(width: 84, height: 84)
                        Circle()
                            .strokeBorder(Color.white.opacity(0.9), lineWidth: 3)
                            .frame(width: 84, height: 84)
                        VStack(spacing: 2) {
                            Image(systemName: isFrozen ? "play.fill" : "snowflake")
                                .font(.system(size: 26, weight: .bold))
                            Text(isFrozen ? "Live" : "Freeze")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFrozen ? "Resume live camera" : "Freeze the frame")

                CircleControl(
                    systemImage: "list.bullet.rectangle.portrait",
                    tint: .white,
                    accessibilityLabel: "History and sheet",
                    action: onHistory
                )
            }

            // Secondary row: zoom readout + settings
            HStack {
                Text(zoomLabel)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())

                Spacer()

                Button(action: onSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(9)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 8)
    }
}

private struct CircleControl: View {
    let systemImage: String
    let tint: Color
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
