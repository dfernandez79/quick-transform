# App matrix (plan Phase 1 and Phase 9)

Status: **in progress.** First results 2026-11-27 (default strategy: AX read, then ⌘C fallback; paste write). Fill in the rest by hand on a Mac with Accessibility granted. Use the menu bar's **Debug** submenu (hold ⌥ while opening the menu) to force each read method (AX, then ⌘C, or always ⌘C) and each write method (paste or AX write). Its **Fake provider** toggle gives a 2-second uppercase transform that needs no model.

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
- [x] Chooser: a digit typed during capture never reaches the target app. (VM run)
- [x] Chooser: Esc leaves the target focused, with its selection intact. (VM run)
- [x] The event tap is removed after the chooser closes. (VM run)
- [ ] Does the active event tap need **Input Monitoring** as well as Accessibility? On macOS 27.2 (VM run, 2026-11-27) the chooser's tap worked with only Accessibility explicitly granted. The Input Monitoring status itself was not read back, and macOS 26 is not checked yet.

## Pasting script results

What each app makes of the formats a script can return (VM run, 2026-12-24, `scripts/vm-test.sh run --only paste`). The app chooses the format, so these are not passes or failures. An SVG alone also puts its source on the clipboard as plain text.

| App | SVG | PNG | SVG and PNG | HTML |
|---|---|---|---|---|
| TextEdit, rich text with attachments (RTFD) | its source | an image | an image | formatted text |
| Notes | its source | an image | an image | formatted text |
| Safari contenteditable | its source | an image | an image | formatted text |
| Chrome contenteditable | its source | an image | an image | formatted text |
| VS Code | its source | nothing | its source | its source |

So a script that wants a picture returns a PNG, alone or next to the SVG.

In a plain RTF document the harness got nothing after pasting a PNG. The likely reason is that TextEdit asks to convert the document first; this was not looked at on screen.

## Automated VM results

### 2026-12-24 · fake provider · 54 passed, 0 failed

The matrix again, after scripts were added, split over two VMs: the same apps, the read-only targets, the chooser and cancelling (38 cases), the script tools (11) and the paste checks above (5). The other script cases passed in earlier runs the same day.

After the code review fixes, the matrix, the paste checks and every script case ran again: 68 passed, 0 failed. Mermaid to PNG was skipped there and passed in a VM with `mmdc` installed.

### 2026-11-27 (second run) · macOS 27.2 (26B123) · fake provider · 36 passed, 0 failed

This run is the same as the one below, plus a "nothing selected" case for each editable app, after the AX re-check was added. With only a caret in the field, every app stops at "No text selected", the text is unchanged, and the clipboard is restored.

- **Rule fired:** in TextEdit, Notes, Safari `<textarea>`, Chrome `<textarea>`, Chrome contenteditable and VS Code, AX reported an empty selection on both checks, so ⌘C was skipped.
- **Rule didn't fire:** Safari contenteditable doesn't report an empty range, so ⌘C was tried and copied nothing.
- **Not shown:** this run doesn't show what VS Code would do *without* the rule; that is, whether its ⌘C really copies the whole line here.

`scripts/vm-test.sh` runs `Sources/QTHarness` in a throwaway clone of a Tart VM, with the fake provider. Each run's full table is in `build/results/results.md`. Record summaries here with the guest macOS version and the date. Visual checks, and apps that need an account (Slack, Mail, Pages, Xcode), are not covered.

### 2026-11-27 · macOS 27.2 (26B123) guest · fake provider · 28 passed, 0 failed

Image: `ghcr.io/cirruslabs/macos-golden-gate-base`. Command: `scripts/vm-test.sh run`. "Pass" means three things: the selected word was replaced, one ⌘Z restored the original, and the clipboard held its earlier contents afterwards.

| App | AX read | ⌘C read | Paste write | AX write | One ⌘Z | Clipboard restored |
|---|---|---|---|---|---|---|
| TextEdit | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Notes | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Safari `<textarea>` | ✅ | ✅ | ✅ | ⚠️ falls back to paste | ✅ | ✅ |
| Safari contenteditable | ✅ | ✅ | ✅ | ⚠️ falls back to paste | ✅ | ✅ |
| Chrome `<textarea>` | ✅ | ✅ | ✅ | ⚠️ falls back to paste | ✅ | ✅ |
| Chrome contenteditable | ✅ | ✅ | ✅ | ⚠️ falls back to paste | ✅ | ✅ |
| VS Code | ✅ | ✅ | ✅ | ⚠️ falls back to paste | ✅ | ✅ |

"Falls back to paste" means Quick Transform's AX write did not verify, so it pasted instead. The result was still correct.

| Read-only app | Result |
|---|---|
| Safari page text | ✅ clipboard fallback; page unchanged (captured with ⌘C) |
| Preview (PDF) | ✅ clipboard fallback (AX can't read Preview's content to confirm it is unchanged) |
| Terminal | ✅ clipboard fallback; terminal content unchanged, so nothing was pasted |

Chooser (TextEdit):
- ✅ The shortcut followed by `2` within 30 ms runs command 2, and no digit is inserted.
- ✅ With ⌘C capture forced, a `2` typed while capture is still running is buffered and runs command 2. It never reaches TextEdit.
- ✅ `⌃⌥⇧⌘3` with the modifiers still held runs command 3.
- ✅ ↓ then Return runs command 2.
- ✅ Esc cancels with no run, and the selection stays intact.
- ✅ After every chooser case (run or cancel), Quick Transform holds no event tap (checked with `CGGetEventTapList`). After Esc, typing reaches the app.

Notes:
- **Phase 1 gate: not met yet.** The gate needs replace to work in 8 of the 9 editable apps. This run covers 5 of them (TextEdit, Notes, Safari, Chrome, VS Code), so at least 3 of Mail, Slack, Xcode and Pages still have to pass by hand.
- The chooser's event tap worked with only Accessibility explicitly granted to both apps. Input Monitoring status was not read back.
- **Open app-side issue.** One cold-launch run of VS Code, before the harness had a warm-up step, reported "No text selected" on the default path, although the harness had just confirmed the selection with ⌘C. It did not happen again. The likely cause is Quick Transform's rule of not trying ⌘C when AX reports an empty selection: Electron may briefly report an empty selection while its tree builds. Quick Transform now asks AX again 150 ms later before trusting an empty selection, and the run log records when the rule fires. This is not yet proven against a cold launch.
- Not covered: Slack, Mail and Pages (they need an account or a purchase), Xcode, and the visual checks (full-screen, Spaces, whether the chooser flashes).

## Per-app quirk defaults

Decide these from the results above, then update `AppSettings.builtInOverrides` in `Sources/QuickTransformCore/Config.swift`. Today that list contains only terminals (clipboard-only).
