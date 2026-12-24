# Quick Transform

Quick Transform is a macOS menu-bar app. Select text in any app and press a global shortcut. A command (usually an AI prompt) runs on the selection while a small pill shows progress, and then the result either replaces the selection or goes to the clipboard. Several commands can share one shortcut: a numbered chooser appears, and `shortcut` then `2` runs the second command directly.

See [docs/design.md](docs/design.md) and [docs/plan.md](docs/plan.md).

## Requirements

- macOS 26 or later (Foundation Models), with Apple Intelligence enabled for the on-device model.
- Full Xcode 26 or later for building. The Command Line Tools alone are not enough.
- An OpenRouter API key (optional) for OpenRouter models and image generation.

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
  "version": 2,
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
- **Optional:** `"temperature"` and `"maxOutputTokens"` can be set on the action. They are not in the app.
- **Version 1 files** (`"instructions"`, `"template"`, `"context"`) are still read, and are rewritten as version 2 on the next edit.
- **Secrets:** API keys are kept in the Keychain, never in this file.

## Sharing the config (dotfiles)

`config.json` holds only your commands and settings, so it is safe to commit to a public repository:

- **API keys** live in the macOS Keychain, never in the file.
- **This Mac's state** stays out of the file: Pause Shortcuts, "Keep full text in the run log", and the Debug menu's read and write methods are stored in the app's local preferences.
- **Built-in app overrides** (the terminals that only get clipboard output) are not written. Only overrides you add or change are.

**Where the file lives.** The app uses `~/.config/quick-transform/config.json` if it exists; otherwise it uses `~/Library/Application Support/QuickTransform/config.json`. The path may be a symlink into your dotfiles repository. Saves follow the link instead of replacing it, and edits to the target are picked up while the app runs. To move an existing config:

```sh
mkdir -p ~/.config/quick-transform
mv ~/Library/Application\ Support/QuickTransform/config.json ~/.config/quick-transform/
# or: ln -s ~/dotfiles/quick-transform/config.json ~/.config/quick-transform/config.json
```

Then relaunch Quick Transform. It picks the location at launch.

**Setting the key from a bootstrap script.** The key is a generic password with service `app.quicktransform` and account `openrouter-api-key`, so a setup script can install it from your password manager:

```sh
security add-generic-password -U -s app.quicktransform -a openrouter-api-key \
  -w "$(op read 'op://Private/OpenRouter/credential')"
```

`op read` is the 1Password CLI; use any secret source. Because the `security` tool created the item, macOS asks once whether Quick Transform may read it. Choose **Always Allow**.

The run log (`runs.jsonl`) and the model cache stay in `~/Library/Application Support/QuickTransform/` and should not be committed.

## Status

The Core logic is unit tested (`swift test`). The app runs. In TextEdit, capture, paste-replace with a one-step undo, and clipboard restore all work. Safari page text correctly falls back to the clipboard, and the chooser's fast path works. An automated run in a Tart VM (`scripts/vm-test.sh`) passes for TextEdit, Notes, Safari, Chrome, VS Code, the read-only targets and the chooser. Phase 1's gate still needs Mail, Slack, Xcode and Pages by hand: see [docs/app-matrix.md](docs/app-matrix.md).
