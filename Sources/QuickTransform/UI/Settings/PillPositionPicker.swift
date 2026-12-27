import QuickTransformCore
import SwiftUI

/// Picks where the pill appears from small pictures of the screen, like
/// Appearance in System Settings.
struct PillPositionPicker: View {
    @Binding var selection: PillPosition

    private static let options: [(position: PillPosition, name: String)] = [
        (.topCenter, "Top center"), (.nearCaret, "Near the text"), (.bottomCenter, "Bottom center"),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Self.options, id: \.position) { option in
                let selected = option.position == selection
                Button { selection = option.position } label: {
                    VStack(spacing: 6) {
                        ScreenPicture(position: option.position)
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3))
                        Text(option.name)
                            .font(.callout)
                            .fontWeight(selected ? .semibold : .regular)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // Puts the form's label at the top of the pictures instead of next to the names.
        .alignmentGuide(.firstTextBaseline) { _ in 16 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Feedback position")
    }
}

/// A tiny screen with a window of text, some of it selected, and the pill.
private struct ScreenPicture: View {
    let position: PillPosition
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let line = Color.primary.opacity(0.22)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark ? [Color(red: 0.13, green: 0.2, blue: 0.42), Color(red: 0.33, green: 0.2, blue: 0.45)]
                                        : [Color(red: 0.55, green: 0.75, blue: 0.98), Color(red: 0.8, green: 0.72, blue: 0.97)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(.white.opacity(dark ? 0.15 : 0.45)).frame(height: 5)
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(line).frame(width: 44, height: 3)
                Capsule().fill(Color.accentColor.opacity(0.75)).frame(width: 30, height: 3)
                Capsule().fill(line).frame(width: 48, height: 3)
                Capsule().fill(line).frame(width: 38, height: 3)
            }
            .padding(6)
            .frame(width: 64, height: 36, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
            .offset(x: 16, y: 14)
            Capsule().fill(dark ? Color.white : Color(white: 0.15))
                .frame(width: 26, height: 7)
                .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                .offset(pill)
        }
        .frame(width: 96, height: 62, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
    }

    private var pill: CGSize {
        switch position {
        case .topCenter: CGSize(width: 35, height: 8)
        case .nearCaret: CGSize(width: 24, height: 32) // just below the selected line
        case .bottomCenter: CGSize(width: 35, height: 51)
        }
    }
}
