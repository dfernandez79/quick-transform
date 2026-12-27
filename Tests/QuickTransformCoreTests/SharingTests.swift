import Foundation
import Testing
@testable import QuickTransformCore

/// config.json must be safe to commit to public dotfiles.
@Suite("Shareable config")
struct SharingTests {
    func tempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qt-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func defaultsToApplicationSupport() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(ConfigFile.locate(home: home).url.path.hasSuffix("Library/Application Support/QuickTransform/config.json"))
    }

    @Test func prefersDotConfigWhenPresent() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let dot = home.appendingPathComponent(".config/quick-transform/config.json")
        try FileManager.default.createDirectory(at: dot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ConfigFile(url: dot).save(.starter)
        #expect(ConfigFile.locate(home: home).url == dot)
    }

    @Test func savingThroughASymlinkKeepsTheLink() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        // A dotfiles repo, and ~/.config/quick-transform/config.json linked into it.
        let repoFile = home.appendingPathComponent("dotfiles/quick-transform/config.json")
        try FileManager.default.createDirectory(at: repoFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ConfigFile(url: repoFile).save(.starter)
        let link = home.appendingPathComponent(".config/quick-transform/config.json")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repoFile)

        let file = ConfigFile.locate(home: home)
        #expect(file.url == link)
        var config = try file.loadOrSeed()
        config.commands[0].name = "Edited through the link"
        try file.save(config)

        let attrs = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attrs[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try ConfigFile(url: repoFile).loadOrSeed().commands[0].name == "Edited through the link")
    }

    @Test func builtInOverridesAreNotWritten() throws {
        let data = try ConfigCodec.standard.encode(.starter)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("appOverrides"))
        #expect(!text.contains("com.apple.Terminal"))
        // …but they still apply after loading.
        #expect(try ConfigCodec.standard.decode(data).settings.isClipboardOnly("com.apple.Terminal"))
    }

    @Test func userOverridesAndChangedBuiltInsAreWritten() throws {
        var config = Config.starter
        config.settings.appOverrides["com.example.Editor"] = AppOverride(preferCopy: true)
        config.settings.appOverrides["com.apple.Terminal"] = AppOverride(clipboardOnly: false)
        let data = try ConfigCodec.standard.encode(config)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let overrides = try #require((json["settings"] as? [String: Any])?["appOverrides"] as? [String: Any])
        #expect(Set(overrides.keys) == ["com.example.Editor", "com.apple.Terminal"])
        let decoded = try ConfigCodec.standard.decode(data)
        #expect(!decoded.settings.isClipboardOnly("com.apple.Terminal"))
        #expect(decoded.settings.isClipboardOnly("com.googlecode.iterm2"))
        #expect(decoded.settings.readMethod(for: "com.example.Editor") == .copy)
        #expect(!decoded.settings.isBuiltIn("com.apple.Terminal"))
        #expect(decoded.settings.isBuiltIn("com.googlecode.iterm2"))
    }

    @Test func customOverridesAreListedFirst() {
        var settings = AppSettings()
        settings.appOverrides["zz.example.Editor"] = AppOverride(preferCopy: true)
        settings.appOverrides["com.googlecode.iterm2"] = AppOverride() // a changed built-in
        let custom = ["com.googlecode.iterm2", "zz.example.Editor"]
        #expect(settings.overriddenApps(includingBuiltIn: false) == custom)
        let all = settings.overriddenApps(includingBuiltIn: true)
        #expect(Array(all.prefix(2)) == custom)
        #expect(all.count == settings.appOverrides.count)
        #expect(all.dropFirst(2).allSatisfy(settings.isBuiltIn))
    }

    @Test func builtInsAndLocalStateInTheFileGetCleanedUp() throws {
        let old = """
        { "commands": [],
          "settings": { "shortcutsPaused": true, "keepFullTextInLog": true,
                        "appOverrides": { "com.apple.Terminal": { "clipboardOnly": true, "preferCopy": false } } } }
        """
        let config = try ConfigCodec.standard.decode(Data(old.utf8))
        let text = String(decoding: try ConfigCodec.standard.encode(config), as: UTF8.self)
        #expect(!text.contains("shortcutsPaused"))
        #expect(!text.contains("keepFullTextInLog"))
        #expect(!text.contains("appOverrides"))
        #expect(config.settings.isClipboardOnly("com.apple.Terminal"))
    }

    @Test func nothingSecretOrMachineSpecificIsEncoded() throws {
        var config = Config.starter
        config.commands[0].action = .prompt(PromptAction(provider: .openRouter, model: "x/y"))
        let json = try JSONSerialization.jsonObject(with: ConfigCodec.standard.encode(config))
        var keys = Set<String>()
        func collect(_ value: Any) {
            if let dict = value as? [String: Any] {
                for (k, v) in dict { keys.insert(k); collect(v) }
            } else if let array = value as? [Any] {
                array.forEach(collect)
            }
        }
        collect(json)
        // "key" and "keyCode" describe the shortcut; nothing else may look like a credential.
        let suspicious = keys.filter { k in
            let l = k.lowercased()
            return ["key", "token", "secret", "password", "paused"].contains { l.contains($0) } && !["key", "keyCode"].contains(k)
        }
        #expect(suspicious.isEmpty, "unexpected keys: \(suspicious)")
    }
}
