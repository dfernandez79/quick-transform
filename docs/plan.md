# Quick Transform: implementation plan

Companion to [design.md](design.md). Each phase ends with a checkable exit criterion. Phase 1 is a risk spike: if selection capture and replace are not reliable, nothing else matters.

Legend: `[ ]` todo · `(Core)` = `QuickTransformCore` package, unit tested · `(App)` = app target.

---

## Phase 0: Project setup

- [ ] Install full Xcode and run `sudo xcode-select -s /Applications/Xcode.app`. Only the Command Line Tools are active right now.
- [ ] Create the Xcode project `QuickTransform`:
  - macOS 26 deployment target, Swift 6, strict concurrency;
  - `LSUIElement = YES`;
  - App Sandbox **off**, Hardened Runtime on.
- [ ] Add the local Swift package `QuickTransformCore` with a Swift Testing target.
- [ ] Sign debug builds with a stable Apple Development certificate, so the Accessibility grant survives rebuilds.
- [ ] Decide on the shortcut recorder: verify whether the `KeyboardShortcuts` recorder can bind to an external value. If it can't, plan a custom recorder (design §6.1).
- [ ] Add a minimal `MenuBarExtra` with Quit, plus `.gitignore`, `README.md`, and a `CLAUDE.md` with build/test commands.

**Exit:** `xcodebuild test` passes on an empty test, and the app shows a menu-bar icon.

## Phase 1: Spike, capture and replace (highest risk)

- [ ] `PermissionsService`: check `AXIsProcessTrustedWithOptions`, plus a temporary "grant access" alert.
- [ ] Hard-coded Carbon hotkey `⌃⌥⇧⌘\` → `SelectionService.capture()` → uppercase transform → `OutputService.replace()`.
- [ ] Implement the strategies from design §5:
  - AX read;
  - ⌘C fallback that waits for modifiers to be released and saves/restores the pasteboard;
  - paste write with transient pasteboard types;
  - AX write;
  - target-validity check.
- [ ] Debug menu: force a strategy (AX or copy for reads; paste or AX for writes) to compare behavior per app.
- [ ] Editability gate: settable `kAXSelectedText` plus a text role, and the clipboard-only list for terminals. If the target isn't editable, use clipboard output and show a notice. Keep the last result in memory.
- [ ] Run the app matrix. Editable targets: TextEdit, Notes, Mail compose, Safari textarea and contenteditable, Chrome, Slack, VS Code, Xcode, Pages. Read-only targets: Safari page text, Preview PDF, Terminal. For each app, record in `docs/app-matrix.md`:
  - which read and write methods work;
  - whether undo restores the original in one step;
  - whether the clipboard is restored.
- [ ] Settle the open question: does the active `CGEventTap` need Input Monitoring in addition to Accessibility? Prototype the tap now.

**Exit:** `docs/app-matrix.md` is filled in.
- The default strategy (AX read → copy fallback; paste write) replaces text in ≥ 8 of 9 editable targets.
- Every read-only target falls back to the clipboard with a notice, and nothing is pasted into it.
- The built-in per-app quirk defaults are decided.

## Phase 2: Feedback pill

- [ ] `PillController`: a borderless `.nonactivatingPanel` `NSPanel` hosting SwiftUI.
  - `canJoinAllSpaces`, `fullScreenAuxiliary`, status-bar level.
  - Clicks on it work without activating the app.
- [ ] States: running (spinner, name, elapsed, ✕), success (auto-fade), notice (auto-fade, hover keeps it), error (persistent: Log / Retry / Dismiss).
- [ ] Positioning: top-center of the focused window's screen (default), near the caret (`kAXBoundsForRangeParameterizedAttribute`), bottom-center.
- [ ] Wire it into the spike, with an artificial 2 s delay and a forced-error toggle.

**Exit:** The pill shows over a full-screen app and on every Space, never takes focus (typing still goes to the target app), and an error pill stays until dismissed.

## Phase 3: Command model and config (Core, TDD)

- [ ] `Command`, `Action`, `PromptAction`, `ContextOptions`, `OutputMode`, `ResultKind`, `EmptySelectionPolicy`, `KeyCombo`, all `Codable` (design §7.1).
- [ ] `ConfigStore`: JSON at `~/Library/Application Support/QuickTransform/config.json`, with a `version` field and migrations. Write atomically and watch the file for external edits.
- [ ] Validation: an unknown placeholder, image + replace, or a missing key for an OpenRouter command each produce a typed validation error.
- [ ] `TemplateRenderer`: `{{selection}}` (appended when absent), `{{app}}`, `{{window_title}}`, `{{url}}`, `{{clipboard}}`, `{{before:10}}`, `{{after:10}}`, `{{date}}`.
- [ ] `ContextCollector` (App): collects only the context each command enabled.
- [ ] Seed the starter commands on first launch.
- [ ] Run state machine (Core): idle → capturing → choosing → running → finishing, plus cancel and error.

**Exit:** Unit tests cover rendering, validation, migration, and state transitions. The spike now runs a command loaded from the config.

## Phase 4: Providers

- [ ] The `ModelProvider` protocol, plus a `FakeProvider` (delay, result, or error) for tests and demos.
- [ ] `AppleFMProvider`:
  - availability reporting;
  - a new `LanguageModelSession` for each run, with `GenerationOptions`;
  - a token-estimate guard against `contextSize`;
  - context-overflow errors mapped to a friendly message.
- [ ] `KeychainStore` for the OpenRouter key.
- [ ] `OpenRouterProvider`:
  - chat-completions request, with `reasoning.effort` and `modalities`;
  - response parsing for text and base64 images;
  - error mapping (401/402/429/timeout);
  - `URLSession` cancellation when the run task is cancelled.
- [ ] Before coding the image path, check the *to verify* items in design §9 against the current OpenRouter and Apple docs. Save the request and response fixtures in `Core` tests.
- [ ] Post-processing (Core): trim, match the selection's trailing newline.
- [ ] Per-command timeout.

**Exit:** "Fix grammar" works end to end with both providers in TextEdit and Safari. Cancelling with ✕ stops the network request. Error pills show the mapped messages.

## Phase 5: Shortcut groups and the chooser

- [ ] `HotkeyService`: a thin Carbon wrapper that registers one hotkey per distinct `KeyCombo` in `config.json` and re-registers when the config changes. Detect conflicts with other shortcuts in the config.
- [ ] Chooser state machine (Core, TDD): digits 1–9, ↑/↓ with wrap-around, Return, Esc, ~150 ms fast path before the chooser is drawn, digit accepted with or without modifiers.
- [ ] `ChooserPanel`: a non-activating panel near the caret, with numbered rows and mouse clicks.
- [ ] `KeyInterceptor`: a session `CGEventTap` (keys plus mouseDown), installed **when the hotkey fires** for a multi-command group, before capture.
  - It buffers chooser keys typed during capture.
  - Synthetic ⌘C/⌘V are tagged through `kCGEventSourceUserData` and pass through.
  - Any other key or an outside click closes the chooser.
  - It is removed when the chooser closes, the run starts, a timeout fires, or the system disables the tap.
- [ ] Always capture the selection **before** the chooser appears. A digit typed during capture is buffered and must never reach the target app.
- [ ] Busy policy: a shortcut pressed during a run makes the pill pulse ("Busy: ✕ to cancel").

**Exit:**
- Two commands on `⌃⌥⇧⌘\`: pressing it then `2` runs the second command without the chooser flashing.
- Arrows + Return work, and Esc leaves the target app focused with its selection intact.
- The tap is confirmed removed after the chooser closes.

## Phase 6: Output modes and images

- [ ] `OutputMode.clipboard` for text. The previous clipboard is intentionally not restored.
- [ ] Image results: write PNG to the pasteboard, optionally save to `~/Downloads/QuickTransform/`, and show a success pill with a thumbnail.
- [ ] Notice pill when the target changed, with the result copied to the clipboard instead.
- [ ] Empty-selection policies: abort, use clipboard, select all.
- [ ] Refuse secure text fields.

**Exit:** An image-generation command (OpenRouter image model) puts a pasteable image on the clipboard. Switching apps mid-run never writes into the wrong app.

## Phase 7: Settings UI

- [ ] **Commands tab:**
  - list grouped by shortcut, with drag to reorder (the order sets the digits);
  - editor for every field;
  - shortcut recorder (custom control, or `KeyboardShortcuts.Recorder` if Phase 0 showed it fits);
  - OpenRouter model picker (`/api/v1/models`, cached, filtered by output modality) plus a manual slug field;
  - placeholder insert menu;
  - inline validation errors;
  - ~~**Test** button~~ Dropped: commands are tried on real text in any app (design §3.6).
- [ ] Labels on each command: "On device" or "Sends text to OpenRouter".
- [ ] **Providers tab:** key entry and verify, Apple Intelligence availability.
- [ ] **Behavior tab:** pill position, default write method, per-app overrides table, timeouts.
- [ ] **General tab:** launch at login (`SMAppService`), permission status, reveal the config file.

**Exit:** The user can create, reorder, and edit commands and shortcuts in Settings without touching JSON. Edits made in Settings and edits made directly to the JSON file stay in sync.

## Phase 8: Logging, onboarding, polish

- [ ] `RunLog`: the last 200 `RunRecord`s in memory and in `runs.jsonl`. Text is not stored unless debug mode is on. `os.Logger` with private values.
- [ ] Log window: a list plus a detail view (timings, method used, provider request metadata, error body). **Log** in the error pill opens the matching record. **Retry** re-runs with the captured input.
- [ ] First-run onboarding: explain why each permission is needed, deep-link to System Settings, poll until access is granted, then add an OpenRouter key (optional) and try a starter command.
- [ ] Menu bar: running indicator, Commands submenu (run on the current selection), Recent runs, Pause shortcuts.
- [ ] Accessibility of the app's own UI: VoiceOver labels on the pill and chooser, and Reduce Motion support.

**Exit:** A fresh user account goes from first launch to a successful run without reading docs. Every error state links to a useful log entry.

## Phase 9: Hardening and distribution

- [ ] Rerun the full app matrix and update `docs/app-matrix.md` and the built-in quirk defaults.
- [ ] Stress tests: very large selections, rapid repeated shortcuts, sleep/wake during a run, no network, the Apple model downloading or disabled.
- [ ] Developer ID signing, notarization (`notarytool`), DMG. Optionally Sparkle for updates.
- [ ] Confirm the decision against the App Store (sandbox and Accessibility) and document it.

**Exit:** A notarized build installs on a clean Mac, and the matrix passes.

## Phase 10: Scripts, engine and model

Design §7.3. Core work is test-first.

- [x] Delete the unused `shell` action: `ShellAction`, its validation issue, its messages and its tests. No conversion of old entries.
- [x] Vendor QuickJS-ng as a C target, pinned to a release, with its license and a note on how to update it.
- [x] `ScriptAction` and `Permission` (Core): lines or a string, permissions, hosts. Saving always writes lines.
- [x] `ScriptEngine`: load the module, call its default export, await promises, convert strings, bytes and objects. Stop on timeout, cancel or the memory limit. Errors carry the line number.
- [x] Results (Core): a string, `{ type, data }`, or a list, replacing `ModelResult`'s text-or-image choice. Reject unknown types.
- [x] Approval (Core logic, kept in `LocalState`): a fingerprint of the script, permissions and hosts, and the rules for edits inside and outside the app.
- [x] `RunCoordinator`: run scripts that use only the selection, and refuse unapproved ones.
- [x] Check that the idle app uses no more memory than before. (13 MB before and after, release builds in the VM.)

**Exit:** A script in config.json that uppercases the selection works in TextEdit once approved. An endless loop stops at the timeout and with ✕. Changing the script by hand blocks it until it is approved again.

## Phase 11: Scripts, editor and approval

- [x] Two tabs, with the "Transform with" menu, for prompts too.
- [x] Code editor: monospaced, syntax colors, no smart quotes, its own undo.
- [x] Permission switches, the hosts field, and warnings for names that are switched off.
- [x] Approval: the "needs approval" pill with **Review**, and the review window with what changed.
- [ ] `console.log` and the tools used in the Log window. (The tools are recorded in Phase 12.)

**Exit:** A script can be written, allowed and run without touching JSON. A command copied from another Mac can be reviewed and approved.

## Phase 12: Scripts, context and tools

- [ ] Context fields, read before the script starts and only when allowed.
- [ ] `generateText` and `generateImage`, through the existing providers.
- [ ] `runCommand`, with loop detection, one shared timeout, and the rename warning.
- [ ] `shell`: login shell, text and bytes, and ending every process it started on stop.
- [ ] `fetch`, with host checks that also apply to redirects. `https` only: App Transport Security blocks plain `http`, and local addresses get no exception.

**Exit:** One script calls a model, another command, the network and the shell. Each fails with a clear message when its switch is off. Cancelling leaves no process running.

## Phase 13: Scripts, clipboard formats

- [ ] Write any type macOS knows, several formats as one item, and source text for text formats (design §10).
- [ ] The success pill shows a thumbnail when one of the formats is an image.
- [ ] Try pasting an SVG, a PNG and both together in several apps, and record the results in `docs/app-matrix.md`.
- [ ] Example scripts in the README, including Mermaid to PNG run with the real `mmdc`.

**Exit:** The Mermaid example puts a diagram with its labels on the clipboard, and it pastes as an image.

## Later (not v1)

- For scripts: an Insert… menu, a Try it button, imports, and running the engine in a helper process.
- Concurrent runs, each with its own pill.
- Streaming tokens into the pill as a live preview.
- Pasting image results directly into rich-text targets.
- Apple Private Cloud Compute model and on-device image generation (depending on the *to verify* items).
- Import/export and sharing of command packs.

## Decisions to confirm with the user

See design.md §14. The ones that change scope most:

1. ~~Shell commands in v1?~~ Settled: only from scripts (design §7.3).
2. Meaning of "context configuration".
3. Whether App Store distribution is required.
