import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Config encoding, decoding and migration")
struct ConfigTests {
    @Test func starterConfigRoundTrips() throws {
        let codec = ConfigCodec.standard
        let data = try codec.encode(.starter)
        let decoded = try codec.decode(data)
        #expect(decoded == .starter)
        #expect(decoded.commands.map(\.name) == ["Fix grammar", "Summarize", "Make concise", "Translate to English"])
    }

    @Test func encodedShapeIsHandEditable() throws {
        let cmd = Command(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Fix", shortcut: .defaultHyperBackslash,
            action: .prompt(PromptAction(provider: .openRouter, model: "openai/gpt-5-mini", effort: .low)),
            timeout: .seconds(30))
        let data = try ConfigCodec.standard.encode(Config(commands: [cmd]))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let first = try #require((json["commands"] as? [[String: Any]])?.first)
        #expect(json["version"] as? Int == 2)
        #expect(first["timeoutSeconds"] as? Double == 30)
        let action = try #require(first["action"] as? [String: Any])
        #expect(action["type"] as? String == "prompt")
        #expect(action["provider"] as? String == "openRouter")
        #expect(action["model"] as? String == "openai/gpt-5-mini")
        #expect(action["effort"] as? String == "low")
        #expect(action["prompt"] as? String == "{{selection}}")
        #expect(action["instructions"] == nil && action["template"] == nil && action["context"] == nil)
        let shortcut = try #require(first["shortcut"] as? [String: Any])
        #expect(shortcut["keyCode"] as? Int == 42)
        #expect(shortcut["modifiers"] as? [String] == ["control", "option", "shift", "command"])
    }

    @Test func minimalHandWrittenCommandGetsDefaults() throws {
        let json = """
        { "commands": [ { "name": "Shout", "action": { "type": "prompt", "provider": "appleOnDevice" } } ] }
        """
        let config = try ConfigCodec.standard.decode(Data(json.utf8))
        let cmd = try #require(config.commands.first)
        #expect(config.version == 2)
        #expect(cmd.enabled)
        #expect(cmd.output == .replace)
        #expect(cmd.emptySelection == .abort)
        #expect(cmd.timeout == .seconds(60))
        #expect(cmd.action.prompt?.prompt == "{{selection}}")
        #expect(cmd.action.prompt?.postProcess == .default)
        #expect(config.settings.isClipboardOnly("com.apple.Terminal"))
    }

    @Test func fractionalTimeoutDecodes() throws {
        let json = #"{ "commands": [ { "name": "x", "timeoutSeconds": 2.5, "action": { "type": "prompt", "provider": "appleOnDevice" } } ] }"#
        let cmd = try #require(try ConfigCodec.standard.decode(Data(json.utf8)).commands.first)
        #expect(cmd.timeout == .milliseconds(2500))
        #expect(cmd.timeoutSeconds == 2.5)
    }

    @Test func shellActionRoundTrips() throws {
        let cmd = Command(name: "wc", action: .shell(ShellAction(command: "wc -w")))
        let data = try ConfigCodec.standard.encode(Config(commands: [cmd]))
        #expect(try ConfigCodec.standard.decode(data).commands.first?.action == .shell(ShellAction(command: "wc -w")))
    }

    @Test func newerVersionIsRejected() {
        let json = #"{ "version": 99, "commands": [] }"#
        #expect(throws: ConfigError.newerVersion(found: 99, supported: 2)) {
            try ConfigCodec.standard.decode(Data(json.utf8))
        }
    }

    @Test func unknownModifierIsAReadableError() {
        let json = #"{ "commands": [ { "name": "x", "shortcut": { "keyCode": 1, "modifiers": ["hyper"] }, "action": { "type": "prompt", "provider": "appleOnDevice" } } ] }"#
        do {
            _ = try ConfigCodec.standard.decode(Data(json.utf8))
            Issue.record("expected an error")
        } catch let ConfigError.invalidJSON(message) {
            #expect(message.contains("Unknown modifier"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func malformedJSONIsReported() {
        #expect(throws: ConfigError.self) { try ConfigCodec.standard.decode(Data("{ nope".utf8)) }
        #expect(throws: ConfigError.self) { try ConfigCodec.standard.decode(Data("[]".utf8)) }
    }

    @Test func migrationsRunInOrder() throws {
        // A hypothetical v1 → v2 → v3 chain: v1 called the field "title".
        let codec = ConfigCodec(currentVersion: 3, migrations: [
            1: { dict in
                var commands = dict["commands"] as? [[String: Any]] ?? []
                for i in commands.indices { commands[i]["name"] = commands[i].removeValue(forKey: "title") }
                dict["commands"] = commands
            },
            2: { dict in dict["migratedTwice"] = true },
        ])
        let v1 = #"{ "version": 1, "commands": [ { "title": "Old", "action": { "type": "prompt", "provider": "appleOnDevice" } } ] }"#
        let config = try codec.decode(Data(v1.utf8))
        #expect(config.commands.first?.name == "Old")
        #expect(config.version == 3)
    }

    func prompt(fromAction action: String, version: Int? = 1) throws -> String? {
        let v = version.map { #""version": \#($0), "# } ?? ""
        let json = #"{ \#(v)"commands": [ { "name": "x", "action": { "type": "prompt", "provider": "appleOnDevice", \#(action) } } ] }"#
        let config = try ConfigCodec.standard.decode(Data(json.utf8))
        #expect(config.version == 2)
        return config.commands.first?.action.prompt?.prompt
    }

    @Test func v1InstructionsAndTemplateBecomeOnePrompt() throws {
        #expect(try prompt(fromAction: #""instructions": "You fix text.", "template": "Fix:\n\n{{selection}}""#) == "You fix text.\n\nFix:\n\n{{selection}}")
        #expect(try prompt(fromAction: #""instructions": "", "template": "Fix: {{selection}}""#) == "Fix: {{selection}}")
        #expect(try prompt(fromAction: #""instructions": "You fix text.""#) == "You fix text.\n\n{{selection}}")
        // Hand-written files may have no version.
        #expect(try prompt(fromAction: #""instructions": "A", "template": "B""#, version: nil) == "A\n\nB")
        // The new field wins.
        #expect(try prompt(fromAction: #""prompt": "New", "template": "Old""#, version: 2) == "New")
    }

    @Test func v1PlaceholdersKeepSendingOnlyWhatWasOn() throws {
        // Off in v1 meant nothing was sent, so upgrading must not start sending it.
        #expect(try prompt(fromAction: #""template": "[{{clipboard}}][{{app}}][{{before}}] {{selection}}""#) == "[][][] {{selection}}")
        #expect(try prompt(fromAction: #""template": "{{app}} {{url}} {{selection}}", "context": { "appName": true }"#) == "{{app}}  {{selection}}")
        #expect(try prompt(fromAction: #""template": "{{before}}|{{after}}", "context": { "surroundingText": 500 }"#) == "{{before:7}}|{{after:7}}")
        #expect(try prompt(fromAction: #""template": "{{lang}} {{selection}}""#) == "{{lang}} {{selection}}")
    }

    @Test func missingMigrationFails() {
        let codec = ConfigCodec(currentVersion: 2, migrations: [:])
        #expect(throws: ConfigError.self) { try codec.decode(Data(#"{ "version": 1 }"#.utf8)) }
    }

    @Test func fileSeedsStarterCommandsThenReloads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = ConfigFile(url: dir.appendingPathComponent("config.json"))
        let seeded = try file.loadOrSeed()
        #expect(seeded.commands.count == 4)
        var edited = seeded
        edited.commands[0].name = "Edited"
        try file.save(edited)
        #expect(try file.loadOrSeed().commands[0].name == "Edited")
    }

    @Test func groupsAreOrderedAndSkipDisabled() {
        let combo = KeyCombo.defaultHyperBackslash
        let other = KeyCombo(keyCode: 1, modifiers: [.command, .option])
        let a = Command(name: "A", shortcut: combo, order: 2, action: .prompt(.init(provider: .appleOnDevice)))
        let b = Command(name: "B", shortcut: combo, order: 1, action: .prompt(.init(provider: .appleOnDevice)))
        let c = Command(name: "C", shortcut: combo, order: 0, enabled: false, action: .prompt(.init(provider: .appleOnDevice)))
        let d = Command(name: "D", shortcut: other, action: .prompt(.init(provider: .appleOnDevice)))
        let e = Command(name: "E", action: .prompt(.init(provider: .appleOnDevice)))
        let groups = CommandGroups.build([a, b, c, d, e])
        #expect(groups[combo]?.map(\.name) == ["B", "A"])
        #expect(groups[other]?.map(\.name) == ["D"])
        #expect(groups.count == 2)
    }

    @Test func keyComboEqualityIgnoresDisplayHint() {
        let a = KeyCombo(keyCode: 42, modifiers: .hyper, key: "\\")
        let b = KeyCombo(keyCode: 42, modifiers: .hyper, key: "#")
        #expect(a == b)
        #expect(Set([a, b]).count == 1)
        #expect(a.displayString == "⌃⌥⇧⌘\\")
    }

    @Test func renumberSetsOrderPerGroup() {
        let combo = KeyCombo.defaultHyperBackslash
        var cmds = [
            Command(name: "X", shortcut: combo, order: 9, action: .prompt(.init(provider: .appleOnDevice))),
            Command(name: "Y", order: 5, action: .prompt(.init(provider: .appleOnDevice))),
            Command(name: "Z", shortcut: combo, order: 3, action: .prompt(.init(provider: .appleOnDevice))),
        ]
        CommandGroups.renumber(&cmds)
        #expect(cmds.map(\.order) == [0, 0, 1])
    }

    @Test func overridesResolvePerApp() {
        var s = AppSettings()
        s.appOverrides["com.example.electron"] = AppOverride(preferCopy: true, writeMethod: .axWrite, copyTimeoutMs: 900)
        #expect(s.readMethod(for: "com.example.electron") == .copy)
        #expect(s.writeMethod(for: "com.example.electron") == .axWrite)
        #expect(s.copyTimeout(for: "com.example.electron") == 900)
        #expect(s.readMethod(for: "com.apple.TextEdit") == .auto)
        #expect(s.writeMethod(for: nil) == .paste)
        #expect(s.isClipboardOnly("com.googlecode.iterm2"))
    }
}
