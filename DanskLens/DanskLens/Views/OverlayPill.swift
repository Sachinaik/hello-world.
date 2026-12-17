import SwiftUI

/// A single translation label drawn over the detected Danish text.
///
/// High contrast by design: a near-opaque dark plate with white text reads on
/// white cartons, fluorescent shelf lighting and dark freezer glass alike,
/// which a translucent material does not.
struct OverlayPill: View {
    let item: OverlayItem
    let loggingMode: LoggingMode
    let onTap: () -> Void

    private var fontSize: CGFloat {
        min(max(item.rect.height * 0.52, 12), 24)
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.82))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: item.isLogged ? 2 : 1)
                    )

                HStack(spacing: 5) {
                    Text(displayText)
                        .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.6), radius: 1, y: 0.5)

                    if item.isLogged {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: fontSize * 0.8))
                            .foregroundStyle(.green)
                            .transition(.scale)
                    } else if !item.isTranslated {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                // Smart Auto-Save progress: fills as the phrase holds still.
                if loggingMode == .smartAuto, !item.isLogged, item.isTranslated {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: proxy.size.width * item.stabilityProgress, height: 2.5)
                            .animation(.linear(duration: 0.2), value: item.stabilityProgress)
                    }
                    .frame(height: 2.5)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityLabel(Text(item.englishText ?? item.danishText))
        .accessibilityHint(Text("Double tap to save to the master sheet"))
        .animation(.easeOut(duration: 0.2), value: item.isLogged)
    }

    private var displayText: String {
        if let english = item.englishText, !english.isEmpty { return english }
        return item.danishText
    }

    private var borderColor: Color {
        if item.isLogged { return .green }
        return item.isTranslated ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.35)
    }
}
