import QuickTransformCore
import SwiftUI

/// A shortcut drawn as one small key per keystroke, with ✦ for ⌃⌥⇧⌘ if Settings says so.
struct KeycapsView: View {
    @Environment(AppModel.self) private var model
    let combo: KeyCombo

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(combo.keycaps(hyperSymbol: model.store.fileSettings.showHyperSymbol).enumerated()), id: \.offset) { _, cap in
                KeycapView(cap: cap)
            }
        }
        .fixedSize()
        .help(combo.displayString)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(combo.spokenDescription)
    }
}

extension EnvironmentValues {
    /// Quieter keys, for Edit Commands, where shortcuts are secondary to the text.
    @Entry var mutedKeycaps = false
}

struct KeycapView: View {
    let cap: Keycap
    @Environment(\.mutedKeycaps) private var muted

    var body: some View {
        Group {
            switch cap {
            case .hyper: Image(systemName: "sparkle").font(.system(size: 10, weight: .semibold))
            case .key(let key): Text(key).font(.system(size: 11, weight: .medium))
            }
        }
        .foregroundStyle(muted ? .secondary : .primary)
        .padding(.horizontal, 4)
        .frame(minWidth: 19, minHeight: 19)
        .background(.quaternary.opacity(muted ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(muted ? 0.1 : 0.18), lineWidth: 0.5))
    }
}

/// The divider above each group: a line that ends in the group's shortcut.
struct ShortcutDivider: View {
    let combo: KeyCombo?

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.separator).frame(height: 1)
            if let combo {
                KeycapsView(combo: combo)
            } else {
                Text("No shortcut").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
            }
        }
    }
}

/// The digit at the end of a row, centred under the last keycap.
struct DigitLabel: View {
    let digit: Int?

    var body: some View {
        Text(digit.map(String.init) ?? "")
            .font(.system(size: 12).monospacedDigit())
            .frame(width: 19)
    }
}

extension Command {
    func matches(filter: String) -> Bool {
        let filter = filter.trimmingCharacters(in: .whitespaces)
        return filter.isEmpty || name.localizedCaseInsensitiveContains(filter)
    }
}
