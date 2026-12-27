# Quick Transform

A macOS menu-bar app (Swift 6, macOS 26+). Docs: `docs/design.md`, `docs/plan.md`, `docs/app-matrix.md`.

## Toolchain

The active developer directory is the Command Line Tools, so always export full Xcode for builds. Don't run `sudo xcode-select`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Commands

- Test the Core package: `swift test`
- Build: `swift build`
- Build and sign the .app: `scripts/bundle.sh [debug|release]`. The output is `build/Quick Transform.app`.
- Run: `open "build/Quick Transform.app"`
- Logs: `log stream --predicate 'subsystem == "app.quicktransform"'`
- Phase 1 matrix in a Tart VM: `scripts/vm-prepare.sh` (one-time; needs the user to grant Accessibility in the VM window, then `--done`), then `scripts/vm-test.sh [probe|run] [--window] [--only <target>]`. Results go to `build/results/`. To split the matrix over two VMs (the most macOS allows), build once and use `--no-build --results results-<name>`. `--only` also takes `chooser`, `cancel`, `scripts`, `scripts-ui`, `scripts-tools`, `scripts-formats`, `openai`, `snippets` and `paste`. `vm-test.sh` exits non-zero unless every case passes. `vm-prepare.sh` has not been run end to end: its steps were done by hand the first time.

Signing uses the Apple Development certificate by SHA-1 (`06BF11A3…`, set in `scripts/bundle.sh`). Sign by SHA-1, never by name: an old certificate with the same name was revoked, and macOS treats apps signed with a revoked certificate as malware. A stable signature keeps the Accessibility grant across rebuilds.

## Layout

- `Sources/CQuickJS`: the vendored JavaScript engine. Don't edit it; its README says how to update it.
- `Sources/QuickTransformCore`: pure logic with no AppKit, fully unit tested. It holds the command model and config codec, templates, validation, post-processing, the chooser and run state machines, OpenRouter encoding and decoding, the OpenAI provider, token estimates, run records, and scripts (`Script*.swift`: the engine, approvals and results).
- `Sources/FakeServer`: a small HTTP server that stands in for a model's server, for the unit tests and the harness.
- `Sources/QuickTransform`: the app.
  - `System/`: AX, Carbon hotkeys, the event tap, synthetic keys, pasteboard, Keychain.
  - `IO/`: selection capture, output, context.
  - `Providers/`
  - `App/`: the coordinator, stores, menus, windows. No SwiftUI may load before the first pill, chooser or window (design §8.2, Memory).
  - `UI/`
- `Tests/QuickTransformCoreTests`: Swift Testing. The OpenRouter fixtures are hand-built from the docs.

## Rules

- config.json is the source of truth for commands and shortcuts. Keep its JSON hand-editable: every field has a default, the action uses a `"type"` discriminator, and durations are written in seconds.
- Secrets live only in the Keychain.
- A script runs only if this Mac approved it (docs/adr/0002). Never approve one because of what config.json says.
- The OpenAI base URL stays out of config.json, and a key only goes to the base URL it was saved for (docs/adr/0003).
- config.json must stay shareable (users commit it to public dotfiles). Per-machine state goes in `LocalState` (UserDefaults), never in the file. Built-in app overrides are merged in when loading and are never written. Writes go through `ConfigFile.write`, which follows symlinks.
- Never post synthetic keystrokes or fire the hotkey as an automated "test" in the user's session. The harness (`Sources/QTHarness`) refuses to run outside a VM; never pass it `--allow-host` on the user's Mac without asking.
