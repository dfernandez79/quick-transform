import AppKit
import ApplicationServices
import FakeServer
import Foundation
import QuickTransformCore

/// The OpenAI provider against a fake server (design §9.3). Needs the app without
/// `--fake-provider`, so it relaunches it.
struct OpenAICases {
    let scripts: ScriptCases

    /// Answers with the prompt in uppercase. It knows only the model "fake".
    private static func makeServer() async throws -> FakeServer {
        try await FakeServer { request in
            let json = request.json
            switch request.path {
            case "/v1/models": return .init(#"{"object":"list","data":[{"id":"fake","object":"model"},{"id":"fake-image","object":"model"}]}"#)
            case "/v1/chat/completions":
                guard json["model"] as? String == "fake" else {
                    return .init(404, #"{"error":{"message":"The model does not exist","type":"invalid_request_error","code":"model_not_found"}}"#)
                }
                let prompt = (json["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
                let answer = try? JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": prompt.uppercased()]]]])
                return .init(String(decoding: answer ?? Data(), as: UTF8.self))
            case "/v1/images/generations":
                return .init(#"{"data":[{"b64_json":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="}]}"#)
            default: return .init(404, "")
            }
        }
    }

    private static func command(model: String = "fake", kind: ResultKind = .text) -> Command {
        Command(name: "OpenAI", shortcut: HarnessConfig.single, action: .prompt(PromptAction(provider: .openAI, model: model, resultKind: kind)))
    }

    private static func relaunch(baseURL: String?, arguments: [String] = []) {
        let defaults = UserDefaults(suiteName: "com.diegoux.quicktransform")
        defaults?.set(baseURL, forKey: "openAIBaseURL")
        defaults?.synchronize()
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform")
        let url = running.first?.bundleURL
        running.forEach { $0.terminate() }
        Driver.wait(5) { NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").isEmpty }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [url?.path ?? NSHomeDirectory() + "/Applications/Quick Transform.app"] + (arguments.isEmpty ? [] : ["--args"] + arguments)
        try? p.run()
        p.waitUntilExit()
        Driver.pause(ms: 3000)
    }

    /// This VM's address on the network.
    private static var networkAddress: String? {
        Host.current().addresses.first { $0.contains(".") && !$0.hasPrefix("127.") }
    }

    func all() async -> [CaseResult] {
        guard let server = try? await Self.makeServer() else {
            return [CaseResult(target: "TextEdit", test: "OpenAI", status: .setupFailed, detail: "no fake server")]
        }
        var results = [inSettings(server)]
        results.append(scripts.test("OpenAI: text", [Self.command()]) { o in
            let sent = server.requests.last
            return (o.replaced(with: o.base.word.uppercased()) && sent?.headers["authorization"] == "Bearer test-key", "key sent: \(sent?.headers["authorization"] != nil)")
        })
        results.append(scripts.test("OpenAI: an unknown model", [Self.command(model: "nope")]) { o in
            (o.unchanged && o.record?.errorMessage?.isEmpty == false && server.requests.last?.json["model"] as? String == "nope", "")
        })
        results.append(scripts.test("OpenAI: an image", [Self.command(kind: .image)]) { o in
            (o.unchanged && o.items.first?.keys.contains("public.png") == true, "\(o.items.first?.keys.sorted() ?? [])")
        })
        if let address = Self.networkAddress {
            Self.relaunch(baseURL: "http://\(address):\(server.port)/v1")
            results.append(scripts.test("OpenAI: a server on the network, without its key", [Self.command()]) { o in
                let sent = server.requests.last
                return (o.replaced(with: o.base.word.uppercased()) && sent?.headers["authorization"] == nil && sent?.headers["host"]?.hasPrefix(address) == true,
                        "\(address), key sent: \(sent?.headers["authorization"] != nil)")
            })
        }
        Self.relaunch(baseURL: nil, arguments: ["--fake-provider=300"])
        return results
    }

    private static func providersPage() -> AXUIElement? {
        guard Driver.chooseMenuItem("Settings…"), let settings = Driver.appWindow("General") else { return nil }
        _ = Driver.openApp("Quick Transform")
        Driver.perform(Driver.find(kAXButtonRole, "Providers", in: settings) ?? Driver.find(kAXRadioButtonRole, "Providers", in: settings))
        Driver.pause(ms: 500)
        return settings
    }

    private static func type(_ text: String, into label: String, in window: AXUIElement) -> Bool {
        guard let field = Driver.find(kAXTextFieldRole, label, in: window) else { return false }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        Driver.pause(ms: 200)
        Driver.cmd(.a)
        Driver.type(text)
        Driver.pause(ms: 300)
        return true
    }

    private static var savedURL: String? {
        let defaults = UserDefaults(suiteName: "com.diegoux.quicktransform")
        defaults?.synchronize()
        return defaults?.string(forKey: "openAIBaseURL")
    }

    /// Types an address without `/v1`, and then a key.
    private func inSettings(_ server: FakeServer) -> CaseResult {
        var r = CaseResult(target: "Settings", test: "OpenAI: base URL and key", status: .setupFailed, detail: "")
        Self.relaunch(baseURL: nil)
        guard let window = Self.providersPage() else { r.detail = "no Settings window"; return r }
        let expected = "http://localhost:\(server.port)/v1"
        guard Self.type("http://localhost:\(server.port)", into: "OpenAI base URL", in: window) else { r.detail = "no base URL field"; return r }
        Driver.press(.returnKey)
        Driver.wait(5) { Self.savedURL == expected }
        Driver.pause(ms: 500)
        let typedKey = Self.type("test-key", into: "OpenAI key", in: window)
        let pressed = Driver.perform(Self.saveKeyButton(in: window))
        Driver.wait(5) { server.requests.last?.headers["authorization"] == "Bearer test-key" }
        let verified = server.requests.last?.headers["authorization"] == "Bearer test-key"
        Driver.pause(ms: 500)
        Driver.cmd(.w)
        r.status = Self.savedURL == expected && typedKey && verified ? .pass : .fail
        r.detail = "typed the key: \(typedKey), pressed: \(pressed), saved \(Self.savedURL ?? "nothing"), key verified: \(verified)"
        return r
    }

    /// OpenRouter has a button with the same name, which is disabled here.
    private static func saveKeyButton(in window: AXUIElement) -> AXUIElement? {
        Driver.find(in: window) { element in
            [kAXTitleAttribute, kAXDescriptionAttribute].contains { Driver.string(element, $0) == "Save to Keychain" }
                && Driver.attr(element, kAXEnabledAttribute) as? Bool == true
        }
    }

    /// Not a test: the Settings page and the editor, for screenshots.
    static func show() async {
        guard let server = try? await makeServer() else { return }
        try? ScriptCases.install([command()])
        relaunch(baseURL: nil)
        guard let window = providersPage() else { return }
        Driver.screenshot("openai-1-default")
        _ = Driver.openApp("Quick Transform")
        _ = type("http://localhost:\(server.port)", into: "OpenAI base URL", in: window)
        Driver.press(.returnKey)
        Driver.pause(ms: 1500)
        Driver.perform(Driver.find(kAXButtonRole, "Verify", in: window))
        Driver.pause(ms: 1000)
        Driver.screenshot("openai-2-custom")
        _ = Driver.openApp("Quick Transform")
        _ = type("http://litellm.example.com", into: "OpenAI base URL", in: window)
        Driver.press(.returnKey)
        Driver.pause(ms: 500)
        Driver.screenshot("openai-3-invalid")
        guard Driver.chooseMenuItem("Edit Commands…"), let editor = Driver.appWindow("Edit Commands") else { return }
        _ = Driver.openApp("Quick Transform")
        Driver.perform(Driver.find(kAXButtonRole, "Browse…", in: editor))
        Driver.pause(ms: 1500)
        Driver.screenshot("openai-4-editor")
        Driver.press(.escape)
        Driver.pause(ms: 500)
        guard Driver.chooseMenuItem("Show Welcome Window…", holdingOption: true), let welcome = Driver.appWindow("Welcome") ?? Driver.appWindow("Welcome to Quick Transform") else { return }
        _ = Driver.openApp("Quick Transform")
        Driver.perform(Driver.find(kAXButtonRole, "Get Started", in: welcome))
        Driver.pause(ms: 500)
        Driver.perform(Driver.find(kAXButtonRole, "Continue", in: welcome, timeout: 2) ?? Driver.find(kAXButtonRole, "Not Now", in: welcome))
        Driver.pause(ms: 500)
        Driver.screenshot("openai-5-welcome")
        _ = Driver.openApp("Quick Transform")
        Driver.perform(Driver.find(kAXRadioButtonRole, "OpenAI", in: welcome))
        Driver.pause(ms: 500)
        Driver.screenshot("openai-6-welcome-openai")
    }
}
