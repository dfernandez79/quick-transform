# Quick Transform

Quick Transform is a macOS menu-bar app. Select text in any app and press a global shortcut. A command (an AI prompt or a script in JavaScript) runs on the selection while a small pill shows progress, and then the result either replaces the selection or goes to the clipboard. Several commands can share one shortcut: a numbered chooser appears, and `shortcut` then `2` runs the second command directly.

See [docs/design.md](docs/design.md) and [docs/plan.md](docs/plan.md).

## Requirements

- macOS 26 or later (Foundation Models), with Apple Intelligence enabled for the on-device model.
- Full Xcode 26 or later for building. The Command Line Tools alone are not enough.
- An OpenRouter or OpenAI API key (optional), or a server compatible with OpenAI such as LiteLLM, Ollama or LM Studio, for other models and image generation.

## Build and run

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                    # Core unit tests
scripts/bundle.sh             # builds and signs build/Quick Transform.app
open "build/Quick Transform.app"
```

On first launch the app asks for Accessibility access. It seeds `~/Library/Application Support/QuickTransform/config.json` with four on-device starter commands, all on `⌃⌥⇧⌘\`.

`scripts/bundle.sh` signs with the Apple Development certificate set in the script, so the Accessibility grant survives rebuilds. To use another certificate, set `SIGN_IDENTITY=<sha1>`. Use `SIGN_IDENTITY=-` for ad-hoc signing, but then the Accessibility grant resets on every build.

## Where it differs from the plan

- **SwiftPM, not an Xcode project.** One `Package.swift` defines the `QuickTransformCore` library, the `QuickTransform` executable and the tests. `scripts/bundle.sh` assembles the `.app` with `LSUIElement` and a hardened-runtime signature. This avoids hand-maintaining a `.pbxproj`. You can still open `Package.swift` in Xcode.
- **OpenRouter images use `POST /api/v1/images`.** The current OpenRouter image-generation guide documents that endpoint, not chat-completion `modalities` and `message.images`. The design (§9.2) predates this.
- **Settings, Log and Onboarding are AppKit windows hosting SwiftUI**, not a SwiftUI `Settings` scene. That lets the error pill and the menu open them directly from an agent app.
- **An AX empty selection is trusted, after one re-check.** When Accessibility explicitly reports an empty selection, the app asks again 150 ms later. If the selection is still empty, ⌘C is not tried. (The design falls back to ⌘C whenever AX returns nothing.) This stops editors like VS Code, which copy the whole line on ⌘C with nothing selected, from getting that line pasted in. The re-check covers Electron apps that briefly report "empty" while their AX tree catches up. When the rule fires, the run log says so.
- **The attribution header is `X-OpenRouter-Title`** (with `X-Title` for backwards compatibility). `HTTP-Referer` is left out, because the app has no website to point at.

## Config file

The config file is plain JSON, and the app reloads it when it changes on disk. A minimal command:

```json
{
  "commands": [
    {
      "name": "Shout",
      "shortcut": { "keyCode": 42, "modifiers": ["control", "option", "shift", "command"], "key": "\\" },
      "action": { "type": "prompt", "provider": "appleOnDevice", "prompt": "Rewrite in capitals:\n\n{{selection}}" }
    }
  ]
}
```

- **Placeholders:** `{{selection}}`, `{{app}}`, `{{window_title}}`, `{{url}}`, `{{clipboard}}`, `{{date}}`, and `{{before:10}}` and `{{after:10}}` for that many lines around the selection. Only what the prompt has a placeholder for is sent.
- **Optional:** `"temperature"` and `"maxOutputTokens"` can be set on the action. They are not in the app. If a model runs out of tokens before answering, raise `"maxOutputTokens"`.
- **Secrets:** API keys are kept in the Keychain, never in this file.

## Scripts

A command can be a script instead of a prompt. In **Edit Commands**, set **Transform with** to **JavaScript**. A script is a module whose default export gets the selection and returns the result:

```js
export default function (input) {
  return input.selection.split("\n").sort().join("\n");
}
```

It can use more than the selection, but only what you turn on in **Behavior**. Everything there is off in a new script.

| Switch | Gives the script |
|---|---|
| (always) | `input.selection`, and `input.date` in ISO 8601 |
| App and window title | `input.app`, `input.windowTitle` |
| Page URL | `input.url` |
| Clipboard | `input.clipboard` |
| Surrounding text | `input.before`, `input.after`, up to 4,000 characters each |
| Use AI models | `tools.generateText({ provider, model, prompt })`, `tools.generateImage({ provider, model, prompt })`. The provider is `"appleOnDevice"` (text only, no `model`), `"openRouter"` or `"openAI"`. Also `effort`, `temperature` and `maxOutputTokens` |
| Run other commands | `tools.runCommand("Name", text)` |
| Network access | `tools.fetch(url, { method, headers, body })`, `https` only. You can limit it to some hosts |
| Run shell commands | `tools.shell(command, { stdin, output })`, in your login shell and home folder |

All tools return promises, so use `await`. `console.log` writes to the run's entry in the log. There are no imports, timers or `Intl`.

**What it returns.** A string replaces the selection, exactly as returned. `{ type, data }` goes to the clipboard, with any MIME type macOS knows and a string or bytes. A list of those puts the same thing on the clipboard in several formats.

**A diagram from a description.** With "Use AI models" and "Run shell commands" on, and [Mermaid's CLI](https://github.com/mermaid-js/mermaid-cli) installed (`npm install -g @mermaid-js/mermaid-cli`):

```js
export default async function (input, tools) {
  const code = await tools.generateText({
    provider: "openRouter",
    model: "vendor/model",
    prompt: "Write a Mermaid diagram for this text. Return only the code, without a fence.\n\n" + input.selection,
  });
  const png = await tools.shell("mmdc --input - --output - --outputFormat png", {
    stdin: code,
    output: "bytes",
  });
  return { type: "image/png", data: png.stdout };
}
```

Pass text to the shell through `stdin`, as here. Text placed inside the command could be run as code.

**A Markdown link to the page**, with "Page URL" on:

```js
export default (input) => `[${input.selection}](${input.url})`;
```

**A snippet**, with "When nothing is selected" set to "Insert at cursor" in the Behavior tab:

```js
export default () => "Kind regards,\nThe support team";
```

The script runs with an empty `input.selection`, and the text goes in where the caret is. If text is selected, it is replaced. In `config.json` the setting is `"emptySelection": "insert"`, next to `action`.

**Approval.** Each Mac approves the scripts it runs. A script you write in the app is approved. One that arrives in `config.json`, or changes there, doesn't run until you review and allow it. The approval covers that exact script, its switches, its hosts and its "When nothing is selected" setting.

In `config.json` a script is a list of lines (one string works too):

```json
"action": {
  "type": "script",
  "script": ["export default (input) =>", "  input.selection.toUpperCase();"],
  "permissions": ["url", "network"],
  "hosts": ["api.github.com"]
}
```

The names for `permissions` are `app`, `url`, `clipboard`, `surroundingText`, `models`, `commands`, `network` and `shell`.

## Sharing the config (dotfiles)

`config.json` holds only your commands and settings, so it is safe to commit to a public repository:

- **API keys** live in the macOS Keychain, never in the file.
- **This Mac's state** stays out of the file: "Keep full text in the run log", and Pause Shortcuts and the read and write methods of the Debug menu (hold ⌥ while opening the menu bar icon), are stored in the app's local preferences.
- **Script approvals** are kept on each Mac, so a script from your dotfiles asks once on every Mac.
- **Built-in app overrides** (the terminals that only get clipboard output) are not written. Only overrides you add or change are.

**Where the file lives.** The app uses `~/.config/quick-transform/config.json` if it exists; otherwise it uses `~/Library/Application Support/QuickTransform/config.json`. The path may be a symlink into your dotfiles repository. Saves follow the link instead of replacing it, and edits to the target are picked up while the app runs. To move an existing config:

```sh
mkdir -p ~/.config/quick-transform
mv ~/Library/Application\ Support/QuickTransform/config.json ~/.config/quick-transform/
# or: ln -s ~/dotfiles/quick-transform/config.json ~/.config/quick-transform/config.json
```

Then relaunch Quick Transform. It picks the location at launch.

**Using a server compatible with OpenAI.** Set its base URL in **Settings → Providers**, for example `http://localhost:11434/v1` for Ollama. The app adds a missing `/v1` if the server answers there. The base URL applies to every OpenAI command and is saved only on this Mac, not in `config.json` ([why](docs/adr/0003-base-url-stays-on-the-mac.md)). Plain `http` works only for this Mac, `.local` names and IP addresses.

**Setting the keys from a bootstrap script.** A key is a generic password with service `app.quicktransform`. The account is `openrouter-api-key` for OpenRouter, and `openai-api-key` followed by a space and the base URL for OpenAI, such as `openai-api-key https://api.openai.com/v1`. So a setup script can install it from your password manager:

```sh
security add-generic-password -U -s app.quicktransform -a openrouter-api-key \
  -w "$(op read 'op://Private/OpenRouter/credential')"
```

`op read` is the 1Password CLI; use any secret source. Because the `security` tool created the item, macOS asks once whether Quick Transform may read it. Choose **Always Allow**.

The run log (`runs.jsonl`) and the model caches stay in `~/Library/Application Support/QuickTransform/` and should not be committed.

## Status

The Core logic is unit tested (`swift test`). The app runs. In TextEdit, capture, paste-replace with a one-step undo, and clipboard restore all work. Safari page text correctly falls back to the clipboard, and the chooser's fast path works. An automated run in a Tart VM (`scripts/vm-test.sh`) passes for TextEdit, Notes, Safari, Chrome, VS Code, the read-only targets, the chooser and scripts. Phase 1's gate still needs Mail, Slack, Xcode and Pages by hand: see [docs/app-matrix.md](docs/app-matrix.md).
