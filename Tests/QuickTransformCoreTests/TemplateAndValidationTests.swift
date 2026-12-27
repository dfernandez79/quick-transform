import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Template rendering")
struct TemplateTests {
    @Test func replacesSelection() {
        let out = TemplateRenderer.render("Fix:\n\n{{selection}}", values: .init(selection: "teh cat"))
        #expect(out == "Fix:\n\nteh cat")
    }

    @Test func appendsSelectionWhenMissing() {
        #expect(TemplateRenderer.render("Summarize this.\n", values: .init(selection: "abc")) == "Summarize this.\n\nabc")
        #expect(TemplateRenderer.render("", values: .init(selection: "abc")) == "abc")
    }

    @Test func allowsSpacesAndRepeats() {
        let out = TemplateRenderer.render("{{ selection }} / {{selection}}", values: .init(selection: "x"))
        #expect(out == "x / x")
    }

    @Test func missingContextRendersEmpty() {
        let values = TemplateValues(selection: "s", app: "Safari", url: "https://a.b")
        let out = TemplateRenderer.render("{{app}}|{{url}}|{{window_title}}|{{selection}}", values: values)
        #expect(out == "Safari|https://a.b||s")
    }

    @Test func selectionContainingBracesIsNotReexpanded() {
        let out = TemplateRenderer.render("[{{selection}}] {{app}}", values: .init(selection: "{{app}}", app: "Mail"))
        #expect(out == "[{{app}}] Mail")
    }

    @Test func unknownPlaceholdersAreLeftAndReported() {
        let t = "{{selection}} {{lang}} {{lang}} {{date}}"
        #expect(TemplateRenderer.unknownPlaceholders(in: t) == ["lang"])
        #expect(TemplateRenderer.render(t, values: .init(selection: "a", date: "today")) == "a {{lang}} {{lang}} today")
    }
}

@Suite("Placeholders that take lines")
struct SurroundingLinesTests {
    let values = TemplateValues(selection: "S", before: "one\ntwo\nthree\n", after: "\nfour\nfive\nsix")

    @Test func sendsTheNearestLines() {
        #expect(TemplateRenderer.render("{{before:2}}|{{selection}}|{{after:1}}", values: values) == "two\nthree|S|four")
        #expect(TemplateRenderer.render("{{ before : 1 }}{{selection}}", values: values) == "threeS")
    }

    @Test func aSelectionInsideALineCountsThatLine() {
        let v = TemplateValues(selection: "S", before: "first\nstart of ", after: " end\nlast")
        #expect(TemplateRenderer.render("[{{before:1}}]{{selection}}[{{after:1}}]", values: v) == "[start of ]S[ end]")
    }

    @Test func defaultsToTenLines() {
        let long = (1...30).map(String.init).joined(separator: "\n")
        let out = TemplateRenderer.render("{{before}}|{{selection}}", values: .init(selection: "S", before: long))
        #expect(out == (21...30).map(String.init).joined(separator: "\n") + "|S")
        #expect(Placeholder.before.token == "{{before:10}}")
    }

    @Test func fewerLinesThanAskedAndNoneAtAll() {
        #expect(TemplateRenderer.render("{{before:50}}{{selection}}", values: values) == "one\ntwo\nthreeS")
        #expect(TemplateRenderer.render("{{before:5}}{{selection}}", values: .init(selection: "S")) == "S")
    }

    @Test func badParametersAreReportedAndSendNothing() {
        let t = "{{before:0}} {{after:x}} {{before:}} {{app:3}} {{selection}}"
        #expect(TemplateRenderer.unknownPlaceholders(in: t) == ["before:0", "after:x", "before:", "app:3"])
        #expect(TemplateRenderer.placeholders(in: t) == [.selection])
        #expect(TemplateRenderer.render(t, values: values) == "{{before:0}} {{after:x}} {{before:}} {{app:3}} S")
    }

    @Test func editorColorsAgreeWithTheWarnings() {
        let t = "é👩‍👩‍👧 {{selection}} {{ before : 3 }}\n{{before:0}} {{selecton}} {{ {not one}"
        let tokens = TemplateRenderer.tokens(in: t)
        #expect(tokens.map { (t as NSString).substring(with: $0.range) } == ["{{selection}}", "{{ before : 3 }}", "{{before:0}}", "{{selecton}}"])
        #expect(tokens.map(\.isKnown) == [true, true, false, false])
        #expect(TemplateRenderer.unknownPlaceholders(in: t) == ["before:0", "selecton"])
    }

    @Test func placeholdersDecideWhatIsSent() {
        #expect(TemplateRenderer.placeholders(in: "{{app}} {{after:3}} {{nope}}") == [.app, .after])
    }

    @Test func aClearedNameShowsAsUntitled() {
        #expect(Command(name: " ", action: .prompt(.init(provider: .appleOnDevice))).displayName == "Untitled")
    }
}

@Suite("Command validation")
struct ValidationTests {
    func cmd(_ action: PromptAction, output: OutputMode = .replace, name: String = "N") -> Command {
        Command(name: name, action: .prompt(action), output: output)
    }

    @Test func validOnDeviceCommandHasNoIssues() {
        #expect(CommandValidator.validate(cmd(.init(provider: .appleOnDevice)), hasOpenRouterKey: false).isEmpty)
    }

    @Test func starterCommandsAreValid() {
        for c in StarterCommands.all {
            #expect(CommandValidator.validate(c, hasOpenRouterKey: false).isEmpty, "\(c.name)")
        }
    }

    @Test func unknownPlaceholderIsError() {
        let issues = CommandValidator.validate(cmd(.init(provider: .appleOnDevice, prompt: "{{nope}}")), hasOpenRouterKey: true)
        #expect(issues.contains(.unknownPlaceholder("nope")))
        #expect(CommandValidator.validate(cmd(.init(provider: .appleOnDevice, prompt: "{{before:x}} {{before:3}}")), hasOpenRouterKey: true) == [.unknownPlaceholder("before:x")])
    }

    @Test func imageRules() {
        let image = PromptAction(provider: .appleOnDevice, resultKind: .image)
        let issues = CommandValidator.validate(cmd(image, output: .replace), hasOpenRouterKey: true)
        #expect(issues == [.imageOnDevice])
        let c = cmd(PromptAction(provider: .openRouter, model: "m", resultKind: .image), output: .replace)
        #expect(c.effectiveOutput == .clipboard)
    }

    @Test func openRouterNeedsModelAndKey() {
        let issues = CommandValidator.validate(cmd(.init(provider: .openRouter)), hasOpenRouterKey: false)
        #expect(issues.contains(.missingModel))
        #expect(issues.contains(.missingOpenRouterKey))
        #expect(CommandValidator.validate(cmd(.init(provider: .openRouter, model: "x/y")), hasOpenRouterKey: true).isEmpty)
    }

    @Test func emptyNameAndTimeout() {
        var c = cmd(.init(provider: .appleOnDevice), name: "  ")
        c.timeout = .seconds(0)
        let issues = CommandValidator.validate(c, hasOpenRouterKey: true)
        #expect(issues.contains(.emptyName))
        #expect(issues.contains(.invalidTimeout))
    }
}

@Suite("Post-processing")
struct PostProcessTests {
    let all = PostProcess.default

    @Test func trimsAndMatchesTrailingNewline() {
        #expect(PostProcessor.apply(all, to: "  hi  \n\n", originalSelection: "x") == "hi")
        #expect(PostProcessor.apply(all, to: "hi", originalSelection: "x\n") == "hi\n")
    }

    /// Whether to allow a lead-in or a code fence is up to the prompt.
    @Test func keepsFencesAndLeadIns() {
        for s in ["```swift\nlet a = 1\n```", "Here is the corrected text:\n\nThe cat."] {
            #expect(PostProcessor.apply(all, to: s, originalSelection: "") == s)
        }
    }

    @Test func ignoresRemovedOptionsInOldConfigs() throws {
        let json = Data(#"{"trim": false, "stripCodeFence": true, "stripPreamble": false}"#.utf8)
        #expect(try JSONDecoder().decode(PostProcess.self, from: json) == PostProcess(trim: false))
    }

    @Test func stepsCanBeTurnedOff() {
        let none = PostProcess(trim: false, matchTrailingNewline: false)
        let raw = "  ```\nx\n```  \n"
        #expect(PostProcessor.apply(none, to: raw, originalSelection: "a\n") == raw)
    }
}

@Suite("Token estimation")
struct TokenTests {
    @Test func estimateIsConservative() {
        #expect(TokenEstimator.estimate("") == 0)
        #expect(TokenEstimator.estimate("abc") == 1)
        #expect(TokenEstimator.estimate("abcd") == 2)
        #expect(TokenEstimator.estimate(String(repeating: "a", count: 3000)) == 1000)
    }

    @Test func fitsGuard() {
        let small = String(repeating: "word ", count: 100)
        #expect(TokenEstimator.fits(prompt: small, maxOutputTokens: nil, contextSize: 4096))
        let huge = String(repeating: "x", count: 12_000)
        #expect(!TokenEstimator.fits(prompt: huge, maxOutputTokens: nil, contextSize: 4096))
        #expect(!TokenEstimator.fits(prompt: "hi", maxOutputTokens: 5000, contextSize: 4096))
        // A measured count from the model wins over the estimate.
        #expect(TokenEstimator.fits(prompt: huge, maxOutputTokens: 100, contextSize: 4096, measuredInputTokens: 2000))
    }
}
