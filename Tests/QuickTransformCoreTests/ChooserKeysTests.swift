import Testing
@testable import QuickTransformCore

@Suite("Chooser keys")
struct ChooserKeysTests {
    @Test func everySubsetOfTheShortcutsModifiersIsReserved() {
        let combos = ChooserKeys.combos(shortcutModifiers: [.control, .option])
        let twos = combos.filter { $0.keyCode == 19 }.map(\.modifiers)
        #expect(twos == [[], [.control, .option], .control, .option])
        #expect(Set(combos).count == combos.count)
    }

    @Test func modifiersOutsideTheShortcutAreLeftAlone() {
        let combos = ChooserKeys.combos(shortcutModifiers: [.control])
        #expect(!combos.contains { $0.modifiers.contains(.command) })
        #expect(ChooserKeys.combos(shortcutModifiers: []).allSatisfy { $0.modifiers.isEmpty })
    }

    @Test func everyReservedKeyMeansSomething() {
        for code in ChooserKeys.keyCodes { #expect(ChooserKeys.input(for: code) != nil) }
        #expect(ChooserKeys.input(for: 19) == .digit(2))
        #expect(ChooserKeys.input(for: 84) == .digit(2)) // keypad
        #expect(ChooserKeys.input(for: 76) == .confirm)
        #expect(ChooserKeys.input(for: 7) == nil) // X
    }
}
