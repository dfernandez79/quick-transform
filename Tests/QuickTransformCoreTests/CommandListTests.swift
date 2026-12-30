import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Command list")
struct CommandListTests {
    let hyper = KeyCombo.defaultHyperBackslash
    let optionS = KeyCombo(keyCode: 1, modifiers: [.control, .option], key: "S")

    func command(_ name: String, _ combo: KeyCombo?, _ order: Int = 0, enabled: Bool = true) -> Command {
        Command(name: name, shortcut: combo, order: order, enabled: enabled, action: .prompt(.init(provider: .appleOnDevice)))
    }

    func summary(_ commands: [Command]) -> [[String]] {
        CommandGroups.sections(commands).map { section in
            section.commands.map { "\(section.digit(for: $0.id).map(String.init) ?? "-") \($0.name)" }
        }
    }

    @Test func sectionsFollowFirstAppearanceWithNoShortcutLast() {
        let commands = [command("None", nil), command("B", hyper, 1), command("S", optionS), command("A", hyper, 0)]
        #expect(CommandGroups.sections(commands).map(\.combo) == [hyper, optionS, nil])
        #expect(summary(commands) == [["1 A", "2 B"], ["- S"], ["- None"]])
    }

    @Test func digitsMatchTheChooserAndSkipDisabled() {
        let commands = [command("A", hyper, 0), command("Off", hyper, 1, enabled: false), command("B", hyper, 2)]
        #expect(summary(commands) == [["1 A", "- Off", "2 B"]])
        #expect(CommandGroups.build(commands)[hyper]?.map(\.name) == ["A", "B"])
        // One enabled command runs directly, so it has no digit.
        #expect(summary(Array(commands.prefix(2))) == [["- A", "- Off"]])
    }

    @Test func onlyNineDigits() {
        let commands = (0..<11).map { command("C\($0)", hyper, $0) }
        let section = CommandGroups.sections(commands)[0]
        #expect(section.digit(for: commands[8].id) == 9)
        #expect(section.digit(for: commands[9].id) == nil)
    }

    @Test func moveWithinAGroupSetsTheDigit() {
        var commands = [command("A", hyper, 0), command("B", hyper, 1), command("C", hyper, 2)]
        CommandGroups.move(commands[2].id, to: hyper, before: commands[1].id, in: &commands)
        #expect(summary(commands) == [["1 A", "2 C", "3 B"]])
        CommandGroups.move(commands[0].id, to: hyper, before: nil, in: &commands)
        #expect(summary(commands) == [["1 C", "2 B", "3 A"]])
    }

    @Test func moveToAnotherGroupTakesItsShortcut() {
        var commands = [command("A", hyper, 0), command("B", hyper, 1), command("S", optionS)]
        CommandGroups.move(commands[1].id, to: optionS, before: nil, in: &commands)
        #expect(commands[1].shortcut == optionS)
        #expect(summary(commands) == [["- A"], ["1 S", "2 B"]])
        CommandGroups.move(commands[1].id, to: nil, before: nil, in: &commands)
        #expect(summary(commands) == [["- A"], ["- S"], ["- B"]])
    }

    @Test func moveBeforeItselfDoesNothing() {
        var commands = [command("A", hyper, 0), command("B", hyper, 1)]
        let before = commands
        CommandGroups.move(commands[1].id, to: hyper, before: commands[1].id, in: &commands)
        #expect(commands == before)
    }

    @Test func hyperIsOneKeycapOnlyWithAllFourModifiers() {
        #expect(hyper.keycaps(hyperSymbol: true) == [.hyper, .key("\\")])
        #expect(hyper.keycaps(hyperSymbol: false) == [.key("⌃"), .key("⌥"), .key("⇧"), .key("⌘"), .key("\\")])
        #expect(optionS.keycaps(hyperSymbol: true) == [.key("⌃"), .key("⌥"), .key("S")])
        #expect(hyper.spokenDescription == "Control Option Shift Command Backslash")
        #expect(hyper.displayString == "⌃⌥⇧⌘\\")
    }
}
