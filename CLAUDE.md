# Quick Transform

A macOS menu-bar app (Swift 6, macOS 26+) that runs commands on the selected text.

Read the relevant doc before changing behavior, and update it in the same change:

- `docs/design.md`: how everything works. Comments cite its sections as "design §N", so don't renumber them. §9.2 is out of date on images and attribution headers: follow `OpenRouter.swift`.
- `README.md`: for users: configuration, scripts, and how to build. Keep design details, test status and plans out of it.
- `docs/adr/`: decisions and why.
- `docs/app-matrix.md`: test results per app.
- `GLOSSARY.md`: the terms to use, and to avoid, in code, UI and docs.

## Commands

Builds and tests fail with the active Command Line Tools. Export full Xcode in every shell; don't run `sudo xcode-select`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                              # or: swift test --filter ConfigTests
swift build
scripts/bundle.sh [debug|release]       # signed app in "build/Quick Transform.app"
open "build/Quick Transform.app"
log stream --predicate 'subsystem == "app.quicktransform"'
```

Sign by the SHA-1 set in `scripts/bundle.sh`, never by certificate name: a revoked certificate has the same name, and macOS treats apps signed with it as malware. A stable signature also keeps the Accessibility grant across rebuilds.

### VM harness

`scripts/vm-test.sh` runs the app against real apps in a Tart VM. Its header lists the options.

- `--only` takes the target names in `Sources/QTHarness/Targets.swift` and the groups listed in `Sources/QTHarness/main.swift`. An unknown name runs nothing and still exits 0, so check the number of passed cases.
- To split a run over two VMs (the most macOS allows), build once, then use `--no-build --results results-<name>`.
- `scripts/vm-prepare.sh` creates the VM once and needs the user to grant Accessibility in its window. It has not been run end to end.

## Layout

- `Sources/QuickTransformCore`: logic with no AppKit. Put anything that can be unit tested here.
- `Sources/QuickTransform`: the app. `System/` wraps macOS APIs, `IO/` captures the selection and writes the result, `App/` has the coordinator, stores and menus.
- `Sources/CQuickJS`: vendored JavaScript engine. Don't edit it; its README says how to update it.
- `Sources/FakeServer`: stands in for a model's server, for the unit tests and the harness.
- `Tests/QuickTransformCoreTests`: Swift Testing. The OpenRouter fixtures are hand-built from the docs, not recorded.

## Rules

- **User's session:** never post synthetic keystrokes or fire the hotkey as an automated test on the user's Mac. The harness refuses to run outside a VM; never pass it `--allow-host` without asking.
- **config.json** is the source of truth for commands and shortcuts, and users commit it to public dotfiles:
  - Keep it hand-editable: every field has a default, the action uses a `"type"` discriminator, and durations are in seconds.
  - Per-machine state goes in `LocalState` (UserDefaults), never in the file. Built-in app overrides are merged in on load and never written.
  - Write it only through `ConfigFile.write`, which follows symlinks.
- **Secrets** live only in the Keychain. The OpenAI base URL stays out of config.json, and a key only goes to the base URL it was saved for (`docs/adr/0003-base-url-stays-on-the-mac.md`).
- **Scripts** run only if this Mac approved them. Never approve one because of what config.json says (`docs/adr/0002-approve-scripts-per-mac.md`).
- **Memory:** no SwiftUI may load before the first pill, chooser or window (design §8.2).
