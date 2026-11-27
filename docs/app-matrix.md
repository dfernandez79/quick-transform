# App matrix (plan Phase 1 and Phase 9)

Status: **in progress.** First results 2026-11-27 (default strategy: AX read, then ⌘C fallback; paste write). Fill in the rest by hand on a Mac with Accessibility granted. Use the menu bar's **Debug** submenu to force each read method (AX, then ⌘C, or always ⌘C) and each write method (paste or AX write). Its **Fake provider** toggle gives a 2-second uppercase transform that needs no model.

Legend: ✅ works · ❌ fails · ⚠️ works with a caveat (add a note) · — not applicable

## Editable targets

Exit criterion: the default strategy (AX read, then ⌘C fallback; paste write) replaces text in at least 8 of these 9 apps.

| App | AX read | ⌘C read | Paste write | AX write | One ⌘Z restores the original | Clipboard restored | Notes |
|---|---|---|---|---|---|---|---|
| TextEdit | ? | ? | ✅ | | ✅ | ✅ | Capture worked; check "Captured with" in the run log to see whether AX or ⌘C was used |
| Notes | | | | | | | |
| Mail (compose) | | | | | | | |
| Safari `<textarea>` | | | | | | | |
| Safari contenteditable | | | | | | | |
| Chrome | | | | | | | |
| Slack (Electron) | | | | | | | |
| VS Code (Electron) | | | | | | | |
| Xcode | | | | | | | |
| Pages | | | | | | | |

## Read-only targets

These must fall back to the clipboard and show a notice. Nothing may be pasted into them.

| App | Capture works | Clipboard fallback + notice | Nothing pasted | Notes |
|---|---|---|---|---|
| Safari page text | ✅ | ✅ | ✅ | |
| Preview (PDF) | | | | |
| Terminal | | | | |

## Other checks

- [ ] Full-screen app: the pill and the chooser appear over it.
- [ ] Multiple Spaces: the pill appears on the active Space.
- [x] Chooser: shortcut followed quickly by `2` runs command 2, and the chooser never flashes.
- [ ] Chooser: a digit typed during capture never reaches the target app.
- [ ] Chooser: Esc leaves the target focused, with its selection intact.
- [ ] The event tap is removed after the chooser closes. (`log stream --predicate 'subsystem == "app.quicktransform"'`, and check that typing is normal.)
- [ ] Does the active event tap need **Input Monitoring** as well as Accessibility on macOS 26/27? Record the answer: ______

## Per-app quirk defaults

Decide these from the results above, then update `AppSettings.builtInOverrides` in `Sources/QuickTransformCore/Config.swift`. Today that list contains only terminals (clipboard-only).
