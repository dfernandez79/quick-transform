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

Signing uses the Apple Development certificate by SHA-1 (`06BF11A3…`, set in `scripts/bundle.sh`). Sign by SHA-1, never by name: an old certificate with the same name was revoked, and macOS treats apps signed with a revoked certificate as malware. A stable signature keeps the Accessibility grant across rebuilds.

## Layout

- `Sources/QuickTransformCore`: pure logic with no AppKit, fully unit tested. It holds the command model and config codec, templates, validation, post-processing, the chooser and run state machines, OpenRouter encoding and decoding, token estimates and run records.
- `Sources/QuickTransform`: the app.
  - `System/`: AX, Carbon hotkeys, the event tap, synthetic keys, pasteboard, Keychain.
  - `IO/`: selection capture, output, context.
  - `Providers/`
  - `App/`: the coordinator, stores, windows.
  - `UI/`
- `Tests/QuickTransformCoreTests`: Swift Testing. The OpenRouter fixtures are hand-built from the docs.

## Rules

- config.json is the source of truth for commands and shortcuts. Keep its JSON hand-editable: every field has a default, the action uses a `"type"` discriminator, and durations are written in seconds.
- Secrets live only in the Keychain.
- Never post synthetic keystrokes or fire the hotkey as an automated "test" in the user's session.
