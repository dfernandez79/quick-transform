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

    @Test func contextValuesAndDisabledContextRenderEmpty() {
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
        let issues = CommandValidator.validate(cmd(.init(provider: .appleOnDevice, template: "{{nope}}")), hasOpenRouterKey: true)
        #expect(issues.contains(.unknownPlaceholder("nope")))
        #expect(CommandValidator.errors(cmd(.init(provider: .appleOnDevice, template: "{{nope}}")), hasOpenRouterKey: true).count == 1)
    }

    @Test func contextPlaceholderWithoutOptionWarns() {
        let issues = CommandValidator.validate(cmd(.init(provider: .appleOnDevice, template: "{{url}} {{url}} {{selection}}")), hasOpenRouterKey: true)
        #expect(issues == [.placeholderNeedsContext(.url)])
        #expect(!issues[0].isError)
        let ok = PromptAction(provider: .appleOnDevice, template: "{{url}} {{before}}", context: .init(url: true, surroundingText: 200))
        #expect(CommandValidator.validate(cmd(ok), hasOpenRouterKey: true).isEmpty)
    }

    @Test func imageRules() {
        let image = PromptAction(provider: .appleOnDevice, resultKind: .image)
        let issues = CommandValidator.validate(cmd(image, output: .replace), hasOpenRouterKey: true)
        #expect(issues.contains(.imageWithReplace))
        #expect(issues.contains(.imageOnDevice))
        let c = cmd(PromptAction(provider: .openRouter, model: "m", resultKind: .image), output: .replace)
        #expect(c.effectiveOutput == .clipboard)
    }

    @Test func openRouterNeedsModelAndKey() {
        let issues = CommandValidator.validate(cmd(.init(provider: .openRouter)), hasOpenRouterKey: false)
        #expect(issues.contains(.missingModel))
        #expect(issues.contains(.missingOpenRouterKey))
        #expect(CommandValidator.validate(cmd(.init(provider: .openRouter, model: "x/y")), hasOpenRouterKey: true).isEmpty)
    }

    @Test func emptyNameTimeoutAndShell() {
        var c = cmd(.init(provider: .appleOnDevice), name: "  ")
        c.timeout = .seconds(0)
        let issues = CommandValidator.validate(c, hasOpenRouterKey: true)
        #expect(issues.contains(.emptyName))
        #expect(issues.contains(.invalidTimeout))
        let shell = Command(name: "s", action: .shell(.init(command: "cat")))
        #expect(CommandValidator.validate(shell, hasOpenRouterKey: true) == [.shellNotSupported])
    }
}

@Suite("Post-processing")
struct PostProcessTests {
    let all = PostProcess.default

    @Test func trimsAndMatchesTrailingNewline() {
        #expect(PostProcessor.apply(all, to: "  hi  \n\n", originalSelection: "x") == "hi")
        #expect(PostProcessor.apply(all, to: "hi", originalSelection: "x\n") == "hi\n")
    }

    @Test func stripsWrappingFence() {
        #expect(PostProcessor.apply(all, to: "```swift\nlet a = 1\n```", originalSelection: "") == "let a = 1")
        #expect(PostProcessor.apply(all, to: "```\nplain\n```\n", originalSelection: "") == "plain")
    }

    @Test func keepsFencesThatDoNotWrapEverything() {
        let mixed = "Intro\n```\ncode\n```"
        #expect(PostProcessor.apply(all, to: mixed, originalSelection: "") == mixed)
        let two = "```\na\n```\n\n```\nb\n```"
        #expect(PostProcessor.apply(all, to: two, originalSelection: "") == two)
    }

    @Test func stripsPreambleThenFence() {
        let out = PostProcessor.apply(all, to: "Here is the corrected text:\n\n```\nThe cat.\n```", originalSelection: "")
        #expect(out == "The cat.")
        #expect(PostProcessor.apply(all, to: "Sure! Here you go:\nDone.", originalSelection: "") == "Done.")
    }

    @Test func keepsTextThatOnlyLooksLikeAPreamble() {
        // No trailing colon: this is content, not a lead-in.
        let s = "Here is my point.\nSecond line."
        #expect(PostProcessor.apply(all, to: s, originalSelection: "") == s)
        // A single line is never dropped.
        #expect(PostProcessor.apply(all, to: "Here is:", originalSelection: "") == "Here is:")
    }

    @Test func stepsCanBeTurnedOff() {
        let none = PostProcess(trim: false, stripCodeFence: false, stripPreamble: false, matchTrailingNewline: false)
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
        #expect(TokenEstimator.fits(instructions: "Fix.", prompt: small, maxOutputTokens: nil, contextSize: 4096))
        let huge = String(repeating: "x", count: 12_000)
        #expect(!TokenEstimator.fits(instructions: "", prompt: huge, maxOutputTokens: nil, contextSize: 4096))
        #expect(!TokenEstimator.fits(instructions: "", prompt: "hi", maxOutputTokens: 5000, contextSize: 4096))
        // A measured count from the model wins over the estimate.
        #expect(TokenEstimator.fits(instructions: "", prompt: huge, maxOutputTokens: 100, contextSize: 4096, measuredInputTokens: 2000))
    }
}
