<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" height="128" alt="Quick Transform icon">
</picture>

# Quick Transform

**Transform the text you select in any Mac app, with an LLM or JavaScript.**

[Install](#install) · [Configuration](#configuration) · [Scripts](#scripts) · [Development](#development) · [Releases](https://github.com/dfernandez79/quick-transform/releases)

<img src="docs/images/demo.gif" width="704" alt="In TextEdit, a shortcut opens a list of commands. The first one fixes the spelling and grammar of the selected text. Another shortcut turns three lines into a checklist.">

</div>

## How it works

1. **Select text**
2. **Press a shortcut.** When multiple commands share a shortcut, the app displays a list: select the command with a number, the arrow keys, or a click.
3. **Get the result.** It replaces the selection or places it in the clipboard.

Commands are either a prompt for an AI model (Apple Intelligence on your Mac, OpenRouter, OpenAI, or a compatible server) or a JavaScript script.

### Why not macOS Shortcuts?

While macOS Services and Shortcuts can do the same, they don’t perform as well in practice: global shortcuts stop working for no apparent reason, the Services menu option is sometimes unavailable, and shortcut execution provides no feedback. Quick Transform addresses those issues.

## Install

With [Homebrew](https://brew.sh), on a Mac with Apple silicon and macOS 26 or later:

```sh
brew tap dfernandez79/quick-transform https://github.com/dfernandez79/quick-transform
brew install --cask dfernandez79/quick-transform/quick-transform
```

Or download the zip from [Releases](https://github.com/dfernandez79/quick-transform/releases).

## Privacy and Security Settings

**Quick Transform needs accessibility access to read the text you select in other apps and write the result back.** But right now, macOS has no narrower permission that covers only reading and replacing a selection.

Since macOS 27.3, Apple has changed the permission process. It now involves more steps, and the “Allow all” option shows a scary dialog. The good part is that the scary dialog explains what’s happening: an app with accessibility access can do a lot. The problem is that app developers can’t describe granular permissions, so it grants access that Quick Transform doesn’t need.

You grant access in **System Settings → Privacy & Security → System & App Protection Override**:

- **Choose Apps** (recommended): access is limited to the apps you add. To add another later, press a shortcut in that app and click **Allow…**.
- **Override System Protections**: allows all apps. macOS first shows a long warning about everything this access enables (as described earlier, Quick Transform doesn’t need all of that, but the choice is all or nothing).

## Configuration

You can configure the application and its commands in the UI.

However, all shareable configuration is stored in a JSON file. The file may be located at `~/Library/Application Support/QuickTransform/config.json` or `~/.config/quick-transform/config.json`. By design, the config files don’t store API keys, script permissions, or the OpenAI endpoint; these are stored in Keychain or in the local machine state outside the config file (so the file is shareable in a public dotfiles repository).

The app uses `~/.config/quick-transform/config.json` if it exists when the app launches, and the `Application Support` one otherwise. If you move the file, relaunch the app. Either path can be a symlink into your dotfiles repository.

A minimal config file with one command:

```json
{
  "commands": [
    {
      "name": "Shout",
      "shortcut": {
        "keyCode": 42,
        "modifiers": ["control", "option"],
        "key": "\\"
      },
      "action": {
        "type": "prompt",
        "provider": "appleOnDevice",
        "prompt": "Rewrite in capitals:\n\n{{selection}}"
      }
    }
  ]
}
```

- **Placeholders:** `{{selection}}`, `{{app}}`, `{{window_title}}`, `{{url}}`, `{{clipboard}}`, `{{date}}`, and `{{before:10}}` and `{{after:10}}` for that many lines around the selection. Only placeholders present in the prompt are sent.
- **Optional:** `"temperature"` and `"maxOutputTokens"` can be set on the action. They are not in the app. If a model runs out of tokens before answering, increase `"maxOutputTokens"`.
- **Secrets:** API keys are stored in the Keychain.

### Scripts

A command can be a script rather than a prompt. In **Edit Commands**, set **Transform with** to **JavaScript**. A script is a module whose default export receives the selection and returns the result:

```js
export default function (input) {
  return input.selection.split("\n").sort().join("\n");
}
```

It can use more than the selection, but only what you turn on in **Behavior**. Everything there is off in a new script. The **?** button below the script shows all of it, with examples.

| Switch               | Gives the script                                                                                                                                                                                                                                   |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| (always)             | `input.selection`, and `input.date` in ISO 8601                                                                                                                                                                                                    |
| App and window title | `input.app`, `input.windowTitle`                                                                                                                                                                                                                   |
| Page URL             | `input.url`                                                                                                                                                                                                                                        |
| Clipboard            | `input.clipboard`                                                                                                                                                                                                                                  |
| Surrounding text     | `input.before`, `input.after`, up to 4,000 characters each                                                                                                                                                                                         |
| Use AI models        | `tools.generateText({ provider, model, prompt })`, `tools.generateImage({ provider, model, prompt })`. The provider is `"appleOnDevice"` (text only, no `model`), `"openRouter"` or `"openAI"`. Also `effort`, `temperature` and `maxOutputTokens` |
| Run other commands   | `tools.runCommand("Name", text)`                                                                                                                                                                                                                   |
| Network access       | `tools.fetch(url, { method, headers, body })`, `https` only. You can limit it to some hosts                                                                                                                                                        |
| Run shell commands   | `tools.shell(command, { stdin, output })`, in your login shell and home folder                                                                                                                                                                     |

All tools return promises, so use `await`. `console.log` writes to the run’s log entry. There are no imports, timers, or `Intl`.

**Return value:** The function can return a plain string, an object, or an array of objects. A string replaces the selection exactly as returned. An object with the shape `{ type, data }` goes to the clipboard with any MIME type macOS knows, using a string or bytes. An array of those puts the same content on the clipboard in several formats.

#### Examples

The starter commands include two more: **Insert Monthly Update**, a snippet with the current month, and **Draw Diagram**, which draws the selected text with an OpenRouter model and [D2](https://d2lang.com). **Draw Diagram** is disabled until you turn it on. The comment at the start of its script explains the setup.

**A diagram from a description.** With "Use AI models" and "Run shell commands" on, and [Mermaid's CLI](https://github.com/mermaid-js/mermaid-cli) installed (`npm install -g @mermaid-js/mermaid-cli`):

```js
export default async function (input, tools) {
  const code = await tools.generateText({
    provider: "openRouter",
    model: "vendor/model",
    prompt: `Write a Mermaid diagram for this text. Return only the code, without a fence.\n\n${input.selection}`,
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

**Approval.** Each Mac approves the scripts it runs. A script you write in the app is approved. So are the starter scripts, on the Mac where the app created `config.json`. One that arrives in `config.json`, or changes there, doesn't run until you review and allow it. The approval covers that exact script, its switches, its hosts and its "When nothing is selected" setting.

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

---

## Development

### Requirements

- macOS 26 or later (Foundation Models), with Apple Intelligence enabled for the on-device model.
- Full Xcode 27.3 or later for building. The Command Line Tools alone are insufficient.
- An OpenRouter or OpenAI API key (optional), or a server compatible with OpenAI, such as LiteLLM, Ollama, or LM Studio, for other models and image generation.

### Build and run

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                    # Core unit tests
scripts/bundle.sh             # builds and signs build/Quick Transform.app
open "build/Quick Transform.app"
```

On first launch, the app requests Accessibility access (see [Privacy and Security Settings](#privacy-and-security-settings)) and seeds `~/Library/Application Support/QuickTransform/config.json` with starter commands.

`scripts/bundle.sh` signs with the Apple Development certificate specified in the script, so the Accessibility grant persists across rebuilds. To use a different certificate, set `SIGN_IDENTITY=<sha1>`. Use `SIGN_IDENTITY=-` for ad hoc signing, but the Accessibility grant resets on every build.

### Run the tests

The unit tests cover the core logic. They need no VM, API keys or permissions:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                        # all of them
swift test --filter ConfigTests   # one suite
```

A second set of tests drives the real app in TextEdit, Notes, Safari, Chrome, VS Code and others. It types and uses the clipboard, so it runs in a throwaway [Tart](https://tart.run) VM and never on your Mac. Set up the VM once:

```sh
scripts/vm-prepare.sh             # then follow the steps it prints, in the VM window
scripts/vm-prepare.sh --done
```

Then run the tests:

```sh
scripts/vm-test.sh probe                    # one quick check of the setup
scripts/vm-test.sh                          # everything
scripts/vm-test.sh --only TextEdit,chooser  # only some; a wrong name lists the valid ones
```

The results go to `build/results/results.md`. The script fails if a test fails or if no test passed.

### Release

On `main`, with its commits pushed, sign a tag for the version, check that it builds, push the tag, and release it:

```sh
git tag -s v1.0.0 -m "Quick Transform 1.0.0"
scripts/release.sh v1.0.0 --dry-run   # only tests and builds
git push origin v1.0.0
scripts/release.sh v1.0.0
```

The script tests, builds, signs and notarizes that tag, and creates a draft release on GitHub to review and publish. It needs a Developer ID certificate and the [GitHub CLI](https://cli.github.com); its header explains the one-time setup.

After you publish it, point the Homebrew cask at it, and merge the change to `main` with a pull request. Skip this for a prerelease:

```sh
scripts/update-cask.sh v1.0.0
```

Publishing locks the tag and the zip. To check that a download is the published one:

```sh
gh release verify-asset v1.0.0 Quick-Transform-1.0.0.zip --repo dfernandez79/quick-transform
```

### Keys and servers

**Using a server compatible with OpenAI.** Set its base URL in **Settings → Providers**, for example `http://localhost:11434/v1` for Ollama. The app adds a missing `/v1` if the server answers there. The base URL applies to every OpenAI command and is saved only on this Mac, not in `config.json` ([why](docs/adr/0003-base-url-stays-on-the-mac.md)). Plain `http` works only for this Mac, `.local` names and IP addresses.

**Setting the keys from a bootstrap script.** A key is a generic password with service `com.diegoux.quicktransform`. The account is `openrouter-api-key` for OpenRouter, and `openai-api-key` followed by a space and the base URL for OpenAI, such as `openai-api-key https://api.openai.com/v1`. So a setup script can install it from your password manager:

```sh
security add-generic-password -U -s com.diegoux.quicktransform -a openrouter-api-key \
  -w "$(op read 'op://Private/OpenRouter/credential')"
```

`op read` is the 1Password CLI; use any secret source. Because the `security` tool created the item, macOS asks once whether Quick Transform may read it. Choose **Always Allow**.

The run log (`runs.jsonl`) and the model caches stay in `~/Library/Application Support/QuickTransform/` and should not be committed.

## License

Copyright © 2026 Diego Fernandez.

Quick Transform is free software under the [GNU General Public License, version 3](LICENSE). It comes with no warranty.

It includes [QuickJS-ng](https://github.com/quickjs-ng/quickjs), under the [MIT License](Sources/CQuickJS/LICENSE).
