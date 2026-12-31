# Quick Transform: design

How the app works, and why. Code comments cite these sections as "design §N". Terms are defined in [GLOSSARY.md](../GLOSSARY.md).

## 1. Summary

Quick Transform is a native macOS menu-bar app written in Swift. It takes the text selected in the frontmost app, runs a command on it (an AI prompt or a script), shows a small pill while the command runs, and then puts the result back: it either replaces the selection or copies the result to the clipboard.

Commands are triggered by global shortcuts. Several commands can share one shortcut. When they do, a numbered chooser appears, and `shortcut` + `digit` runs a command directly.

### Why not Shortcuts or Services

- Services and Quick Actions run only when the host app exposes its selection through the Services menu. Many apps don't (Electron apps, some browsers' web content, terminals), or they do it inconsistently.
- Shortcuts shows nothing while an action runs. A slow LLM call looks the same as nothing happening.
- Quick Transform reads and writes the selection directly, through the Accessibility API and a clipboard fallback. It owns its own feedback UI.

## 2. Goals and non-goals

**Goals**

- Run a command on the current selection from a global shortcut, with no mouse needed.
- Let several commands share one shortcut, with a keyboard-driven chooser and `shortcut` + `N` direct selection.
- Support AI prompt commands with a choice of provider (Apple Foundation Models on device, OpenRouter, or OpenAI and compatible servers), model, reasoning effort, and context.
- Support commands written in JavaScript, which can combine AI models, other commands, the network and the shell (§7.3).
- Show visible, non-intrusive feedback while a command runs. Errors stay on screen until the user dismisses them, and the user can open the log from them.
- Output either replaces the selection or goes to the clipboard. Image output is supported through the clipboard.
- Never lose the user's text or clipboard contents.

**Non-goals (v1)**

- Mac App Store distribution (see §8).
- Streaming the result into the target app as it is generated.
- Multi-turn chat or a conversation history UI.
- Sync between machines. The config is a plain JSON file, so users can sync it themselves.

## 3. User experience

### 3.1 Single command on a shortcut

1. The user selects text in any app and presses `⌃⌥\`.
2. The selection is captured right away.
3. A pill appears ("Fix grammar…" with a spinner and an elapsed-time counter).
4. When the result arrives, the selection is replaced. The pill shows ✓ briefly and fades out.

### 3.2 Several commands on one shortcut

1. The user presses `⌃⌥\`. The selection is captured first, then the chooser appears near the text caret (or the mouse, if the caret position is unknown):

   ```
   ┌──────────────────────────┐
   │ 1  Quick fix grammar     │
   │ 2  Summarize text        │
   │ 3  Translate to Spanish  │
   └──────────────────────────┘
   ```

2. The user picks a command in one of these ways:
   - A digit (`1`–`9`) runs that command immediately.
   - `↑` / `↓` then `Return` runs the highlighted command.
   - `Esc`, or a click outside the chooser, cancels.
   - A mouse click on a row runs that command.
3. **Fast path:** if a digit arrives within about 150 ms of the shortcut, the chooser is never drawn. `⌃⌥\` then `2` feels like a single chord.
4. The digit is accepted whether or not the modifiers are still held. `⌃⌥\` followed by `⌃⌥2` works, and so does releasing the modifiers before pressing `2`.

### 3.3 Feedback pill

The pill is a small floating Liquid Glass capsule, by default at the top-center of the screen that holds the focused window. Its position is configurable: top-center, near the caret, or bottom-center.

| State | Shows | Behavior |
|---|---|---|
| Running | spinner · command name · elapsed seconds · ✕ | Clicking ✕ cancels the run. |
| Success | ✓ · "Replaced" / "Copied to clipboard" | Fades out after about 1.2 s. |
| Notice | ⓘ · e.g. "Focus changed. Copied to clipboard." | Fades out after about 4 s. Hovering keeps it visible. |
| Error | ⚠ · short message · **Log** · **Retry** · **Dismiss** | Stays until the user dismisses it. Esc does not dismiss it, because the pill never takes focus. |
| Not allowed | ✋ · "Quick Transform can’t access Notes yet" · **Allow…** · **Dismiss** | Allow… opens System Settings. When the user allows the app, a notice says to press the shortcut again (§8.1). |

Errors have a soft red light at the edges that fades in and then dims. From one state to the next, the pill changes size smoothly while the messages cross-fade. With Reduce Motion on, both changes are instant.

Long messages wrap, up to four lines. The tooltip and the log have the whole message.

The pill never activates Quick Transform, so it never steals focus or the selection from the target app.

### 3.4 Menu bar

The menu-bar icon reflects the current state: idle, or running with an activity indicator. Its menu contains:

- Show Commands, which opens the commands panel (§3.5), and Edit Commands (§3.6).
- Copy Last Result.
- Settings… and About Quick Transform. The About window has the version and a button that opens GitHub's form for a new issue, with only the versions of the app and macOS filled in. Issues are public, so nothing about commands or runs goes there.
- Only when the menu is opened with `⌥` held, in release builds too:
  - Run Log…, which opens the log (§11).
  - Pause Shortcuts, a switch.
  - Debug, with read and write overrides for this Mac, a fake provider, and the welcome window.
- Quit Quick Transform.

Above them, only when they apply: Grant Accessibility Access… and Cancel Run.

### 3.5 Commands panel

A small floating utility window that lists the enabled commands.

- **Groups.** A divider that ends in the shortcut sits above the commands that share it. A command's digit is on the right of its row. A command alone on its shortcut has no digit, because the shortcut runs it directly. Commands without a shortcut come last.
- **Keycaps.** Shortcuts are drawn one key at a time. `⌃⌥⇧⌘` together are drawn as `✦` (Hyper, which some tools call Meta or Super). It is on by default, and Settings can turn it off to show the four modifiers. This is display only: `config.json` stores the four modifiers, and mapping a key to them is left to other apps.
- **Running.** Click a command to run it on the current selection, or drag text onto it.
- **Dropped text** replaces the original only when it is exactly the frontmost app's selection, as read over AX. Otherwise the result is copied, because there is no known place to write it.
- **Size.** The height fits the commands up to a maximum, then the list scrolls. The top edge stays where the user put it.
- **Focus.** The panel is a `.nonactivatingPanel` that never becomes key, so the target app stays active and gets the run's ⌘C and ⌘V.
- **Only the list.** It has no search or edit controls. Editing is in the menu bar menu.

### 3.6 Edit Commands

A regular window: the same grouped list, in a sidebar that can be collapsed, beside the command editor. Search and the Add button are at the top of the sidebar. Dragging a command within a group changes its digit, and dragging it to another group gives it that group's shortcut. Moves and deletions can be undone.

The editor shows what identifies the command at the top, and the rest in two tabs:

- **Top.** The command's name is the only visible title: the window hides its own. Clicking it turns it into a text field. Beside it is the Enabled switch, and below it the shortcut.
- **Transformation.** One menu chooses what does the work: Apple on device, OpenRouter, OpenAI, or JavaScript.
  - For an AI model: the model and reasoning effort (not for Apple), then the prompt. Below it are a note that says if the text leaves the Mac, and a menu that inserts placeholders at the cursor. **Browse…** opens the model list, with a search field, a refresh button, and how many models there are and when they were updated.
  - For JavaScript: a monospaced editor with syntax colors. Errors show their line number. A line below it lists what the script can use. The help button beside it opens a quick reference in a small tool window: everything in `input`, an example of each tool with its options, and what a script can return. Beside each item is the switch it needs, which stands out while it is off. The window floats over the app's other windows, so it can stay open while writing, follows the selected command, and closes with Edit Commands. Its text is in `ScriptReference`, and the tests compare it with the permissions and the options of the tools.
- **Behavior.** Where the result goes, what to do when nothing is selected, and the timeout. Prompts add text or image, and the clean-up options. Scripts add a switch for each permission (§7.3).

A tab with a problem gets an orange dot, because the problem may be out of sight. A missing model or key gets no dot; the Transformation tab explains it. A script that names something its switches don't allow gets one too. There is no Test area: to try a command, select text in any app and run it. Temperature and the output token limit can only be set in `config.json`.

## 4. Architecture

```
HotkeyService (Carbon) ──► RunCoordinator ──► Chooser (if several commands share the shortcut)
                                │                 ▲ ChooserInputSource (keys and clicks, only while choosing)
                                ├──► SelectionService    reads the selection: AX, then ⌘C
                                ├──► ContextCollector    only what the command asks for
                                ├──► CommandRunner       a prompt (through a provider) or a script
                                ├──► OutputService       ⌘V, AX write or the clipboard
                                ├──► PillController      feedback
                                └──► RunLog
```

### 4.1 Module split

There are two targets, so that the core logic can be unit tested without UI or system permissions:

- **`QuickTransformCore`** (Swift package, no AppKit). This holds the command model, config encoding, template rendering, chooser key handling as a pure state machine, provider request building and response parsing, output post-processing, and the run state machine.
- **`QuickTransform`** (app target). This holds the AppKit/SwiftUI UI, Accessibility, hotkeys, pasteboard, Keychain, and networking glue.

Tooling:

- Deployment target is **macOS 26**, the minimum for Foundation Models.
- Language is Swift 6 with strict concurrency.
- Services that touch UI or AX are `@MainActor`. Provider calls are `async` and cancellable through `Task` cancellation.

### 4.2 Run lifecycle

```
idle
 └─ shortcut pressed
     ├─ capture selection ── fails/empty ──► apply command's empty-selection policy, or error pill
     ├─ (several commands) chooser ── Esc ──► idle
     └─ running  [pill: running]
          ├─ cancelled ──► idle  [pill dismissed]
          ├─ error ──► error  [pill: error, persistent]
          └─ result
               ├─ output = clipboard ──► write clipboard ──► success
               └─ output = replace
                    ├─ target editable & still valid ──► replace ──► success
                    └─ not editable / unknown / changed ──► clipboard ──► notice
```

A `RunRecord` captures one run, end to end:

- id, command id
- target app (bundle id and pid)
- capture method, input length
- timings
- provider request metadata
- result or error
- output method

### 4.3 Concurrency policy (v1)

Only one run can be in flight at a time. If a shortcut fires during a run, the pill pulses and shows "Busy". This avoids two replacements racing for the same focus. Concurrent runs can be added later, since each run already validates its own target.

## 5. Selection capture and replacement

This is the hardest part, and the main reason the app exists. Each way of reading is a `TextReadStrategy`, so a per-app override only changes which one runs first.

### 5.1 Capture (read)

0. **Stop if macOS doesn't let us use the app** (§8.1). Every later step would only say that nothing is selected.
1. **Snapshot the target** when the shortcut fires:
   - frontmost app (`NSWorkspace.frontmostApplication`: pid and bundle id)
   - focused element (`AXUIElementCreateSystemWide` → `kAXFocusedUIElementAttribute`)
   - its selected range (`kAXSelectedTextRangeAttribute`)
2. **AX read:** read `kAXSelectedTextAttribute` from the focused element. A non-empty string means done.
3. **Copy fallback.** Used when AX returns nothing, an error, or the app is on the "force copy" list:
   1. Snapshot the general pasteboard: every item and every type, plus `changeCount`.
   2. **Wait for the physical modifiers to be released.** Poll `CGEventSource.flagsState(.combinedSessionState)` for up to about 500 ms. Otherwise the user's held `⌃⌥⇧` mixes into the synthetic `⌘C`. As a second safeguard, post `⌘C` with explicit flags (`.maskCommand` only) through a private `CGEventSource`.
   3. Post `⌘C` to the target app's process (`CGEvent.postToPid`), as with every key the app posts. With access to only some apps, macOS 27.3 silently drops events posted system-wide (`.cghidEventTap`), and a key sent to a process can't reach another app. Poll `changeCount` for a change, up to about 400 ms (configurable).
   4. Read the string, then **restore the original pasteboard contents**.
   When AX says the selection is empty, ask again 150 ms later, then stop without ⌘C: with nothing selected, some editors copy the whole line. The exception is a field that AX says has no text at all. VS Code can report that for a file full of text and never correct it, so ⌘C is tried, and a copy that looks like one whole line is rejected.
4. **Refuse secure fields.** If the focused element's role or subrole is `AXSecureTextField`, show an error pill and do nothing.

A dictionary keyed by bundle id records per-app quirks: `preferCopy`, `writeMethod`, `copyTimeoutMs` and `clipboardOnly`. The built-in list has only terminals, as clipboard-only (§5.3), and the user can add to it.

### 5.2 Empty selection policy (per command)

The options are `abort` (default; error pill "No text selected"), `useClipboard`, `selectAll`, and `insert`.

- `selectAll` posts `⌘A` and then captures, which is useful for "fix this whole message" commands.
- `insert` runs the command with an empty text, and the result goes in at the caret. It is meant for scripts that write a snippet, such as today's date. The rest of §5.3 still applies: without an editable field, the result goes to the clipboard. With text selected, the command gets that text and replaces it, as always.

### 5.3 Replace (write)

**Editability gate.** Many selections are read-only: web page text, PDFs, Mail message bodies, terminal scrollback. "Summarize" will often run on these. Pasting into a read-only target does nothing, and pasting into a terminal can *execute* multi-line output. So replacement only happens when the target is known to be editable:

- The focused element has a settable `kAXSelectedTextAttribute` (`AXUIElementIsAttributeSettable`), and its role is a text role (`AXTextArea`, `AXTextField`, `AXComboBox`, or a web area with `AXEditable`/contenteditable).
- The app is not on the built-in **clipboard-only list**: Terminal, iTerm2, Ghostty, and other terminal emulators. Users can edit this list.
- If editability is false or unknown, fall back to clipboard output and show a notice pill: "Not editable. Copied to clipboard." The result is never lost silently.
- Running the same command on a read-only selection is not an error. The user simply gets the clipboard result.

The last result is always kept in memory. "Copy last result" is available in the menu bar and in the pill's hover actions, so a result can be recovered even when a paste fails silently.

Before writing anything, check that the target is still valid:

- the frontmost pid is the same;
- the focused element is the same (`CFEqual`);
- the selected range is the same, when AX exposes it.

If any of these changed, copy the result to the clipboard instead and show a notice pill. Never type into the wrong place.

**Default write method: paste.**

1. Snapshot the pasteboard.
2. Write the result. Mark it with `org.nspasteboard.TransientType` and `org.nspasteboard.AutoGeneratedType`, so clipboard managers ignore it.
3. Post `⌘V` to the target app's process (§5.1).
4. After about 300 ms, restore the original pasteboard contents.

Paste is the default because it:

- works in the widest set of apps;
- creates a normal undo step (`⌘Z` restores the original text);
- keeps rich-text formatting rules consistent with what the user expects.

**Alternative: AX write.** `AXUIElementSetAttributeValue(kAXSelectedTextAttribute)`. It doesn't touch the clipboard, but some apps report success without changing anything, and undo support is inconsistent. It is offered as a per-app override and verified by reading the value back. If that fails, the app pastes instead, which is what happens in Safari, Chrome and VS Code.

### 5.4 Caret position (for the chooser and pill placement)

Use `kAXBoundsForRangeParameterizedAttribute` on the selected range. If that is unavailable, fall back to the focused element's frame, then to the mouse location.

## 6. Shortcuts and the chooser

### 6.1 Global shortcut registration

- Use **Carbon `RegisterEventHotKey`** through a thin in-house wrapper (`HotkeyService`). It registers one hotkey per distinct `KeyCombo` in `config.json`, and re-registers when the config changes. The config file is the single source of truth.
- Shortcut recorder UI: a small custom control that captures a key event while focused and produces a `KeyCombo`. The `KeyboardShortcuts` package was not used, because it keeps shortcuts in `UserDefaults`, one per name. Here they live in the config file, and several commands can share one.
- Why Carbon: it needs no permission, it consumes the keystroke so the target app never sees it, and it handles four-modifier "hyper" combinations reliably.
- The shortcut is matched by key code, so `\` works across layouts in the same physical position. The recorder displays the layout-specific character.

### 6.2 Key interception while the chooser is open

The chooser must take digit, arrow, Return, and Esc keys **without activating the app**. Activating the app would move focus away from the target, and the paste replacement depends on that focus.

- The chooser is a borderless `NSPanel` with `.nonactivatingPanel`, so it never becomes key.
- **The keys are Carbon hotkeys, reserved only while choosing.** For a shortcut that maps to a multi-command group, the app registers `1`–`9` (main row and keypad), `↑`, `↓`, `Return`, `Enter` and `Esc` as the first thing when the hotkey fires, *before* it looks at the target app, not when the chooser appears.
  - Capture can take up to about 900 ms (waiting for modifiers to be released, then the ⌘C round-trip). A bare `2` typed in that window must not reach the target app, where it would overwrite the selection. The keys are taken from the start and **buffered**. They are applied once the chooser state machine is ready, which is also what makes the §3.2 fast path work.
  - A hotkey only matches its exact modifiers, and people release them one at a time. So each key is registered with every subset of the shortcut's own modifiers.
  - While choosing, these keys win over a shortcut with the same combination. `HotkeyService` keeps one registration for both, because the system refuses a second one.
  - Hotkeys don't repeat. While `↑` or `↓` is held, the app repeats it with the delay and rate from System Settings.
  - Single-command shortcuts reserve nothing.
- **Other keys go to the target app**, and the app never sees them, so they don't close the chooser. If one changes the selection, the §5.3 check sends the result to the clipboard. Another shortcut does close the chooser.
- **Clicks** come from `NSEvent` mouse monitors. A click outside the chooser closes it and still reaches what was clicked. A click on a row runs it.
- **Closing the chooser** releases the keys at once, as do the start of the run and a safety timeout.
- None of this needs a permission.
- Rejected alternatives:
  - `NSMenu.popUp`: menu tracking may activate the app or behave inconsistently from a background agent.
  - A session `CGEventTap`, which the app used at first. It sees every key, so any other key could close the chooser. But it needs access to every app: with access to only some, macOS 27.3 creates a tap that reports itself enabled and sees no keys, and the digits land in the document.
- The selection logic (digit → index, arrows, wrap-around, Return, Esc, fast-path timer) is a pure state machine in `Core`, and it is unit tested.

### 6.3 Numbering

Commands in a group are ordered by the user, and positions 1–9 get digits. Groups with more than 9 commands still work with the arrow keys. The numbering is stable: reordering in Edit Commands changes the numbers, and the chooser always shows them.

## 7. Commands

### 7.1 Model

```swift
struct Command: Codable, Identifiable {
  var id: UUID
  var name: String                 // "Quick fix grammar"
  var shortcut: KeyCombo?          // commands sharing a KeyCombo form a group
  var order: Int                   // position within the group → digit
  var enabled: Bool
  var action: Action
  var output: OutputMode           // .replace | .clipboard
  var emptySelection: EmptySelectionPolicy
  var timeout: Duration            // default 60 s
}

enum Action: Codable {
  case prompt(PromptAction)
  case script(ScriptAction)
}

struct PromptAction: Codable {
  var provider: ProviderID         // .appleOnDevice | .openRouter | .openAI
  var model: String                // a model of OpenRouter or OpenAI; ignored for Apple
  var prompt: String               // "Fix the grammar:\n\n{{selection}}"
  var effort: ReasoningEffort?     // none | minimal | low | medium | high | xhigh | max
  var temperature: Double?         // config.json only; nil = the model's default
  var maxOutputTokens: Int?        // config.json only
  var resultKind: ResultKind       // .text | .image
  var postProcess: PostProcess     // trim, match the last line break
}

struct ScriptAction: Codable {
  var script: String               // a list of lines in config.json
  var permissions: Set<Permission> // empty by default
  var hosts: [String]              // for .network; empty means any host
}
```

- **Group key.** A group is the `KeyCombo`. The "multiple commands per shortcut" feature is derived from the commands themselves, so it needs no separate entity.
- **Placeholders.** `{{selection}}`, `{{app}}`, `{{window_title}}`, `{{url}}`, `{{clipboard}}`, `{{date}}`, `{{before:10}}` and `{{after:10}}`. The number is how many lines to send from before or after the selection (10 if left out), from at most 4,000 characters on each side. `{{url}}` is only ever an http or https address: outside a web page it is empty, so file paths are never sent. If a prompt has no `{{selection}}`, the selection is appended after a blank line. The editor colors the placeholders, with unknown ones in orange, and reports unknown placeholders; at run time they are left as written.
- **Context** means the extra information the command may send to the model. It is opt-in per command, because it can leak data (see §11): the app collects only what the prompt has a placeholder for.

### 7.2 Storage

- **Location.** Commands are stored in `~/.config/quick-transform/config.json` if it exists at launch, otherwise in `~/Library/Application Support/QuickTransform/config.json`:
  - pretty-printed JSON;
  - human-editable;
  - the file is watched, and the app reloads it when it changes;
  - a command with the same `id` as an earlier one gets a new one when the file is read.
- **Secrets.** API keys go in the Keychain only, never in the JSON.
- **Starter commands.** Written when there is no config file. Each shortcut has several commands, to show the chooser, and uses two modifiers, so it can be typed without a tool that maps a Hyper key:
  - `⌃⌥\`: "Fix Spelling and Grammar", "Make Concise", "Translate to English" and "Summarize". They use the on-device model, so they need no API key. "Draw Diagram" comes last and starts disabled. It is an example of a script that combines tools: a model on OpenRouter writes D2 code, and the `d2` command draws it. It needs a key and D2, and a comment at its start explains the setup.
  - `⌃⌥L`: "Itemize with Dashes", "Itemize with Numbers", "Itemize with Checkboxes", "Sort Lines Ascending" and "Insert Monthly Update", a snippet that goes in at the caret (§5.2). They are scripts without permissions, so they also work without Apple Intelligence.

### 7.3 Scripts

A script is a JavaScript module whose default export is the transformation. It may be `async`.

```js
export default async function (input, tools) {
  const mermaid = await tools.generateText({
    provider: "openRouter",
    model: "vendor/model",
    prompt: "Write a Mermaid diagram for this text. Return only the code.\n\n" + input.selection,
  });
  const png = await tools.shell("mmdc --input - --output - --outputFormat png", {
    stdin: mermaid,
    output: "bytes",
  });
  return { type: "image/png", data: png.stdout };
}
```

**In config.json** the script is a list of lines, so it stays readable and diffs well. A single string is read too.

```json
"action": {
  "type": "script",
  "script": [
    "export default function (input) {",
    "  return input.selection.toUpperCase();",
    "}"
  ],
  "permissions": ["url", "network"],
  "hosts": ["api.github.com"]
}
```

**Input and tools.** Everything except the selection and the date needs a permission. All are off in a new script.

| Permission | Gives the script |
|---|---|
| (always) | `input.selection`, `input.date` |
| `app` | `input.app`, `input.windowTitle` |
| `url` | `input.url`, a web address or empty, as for `{{url}}` |
| `clipboard` | `input.clipboard` |
| `surroundingText` | `input.before`, `input.after`, up to 4,000 characters each |
| `models` | `tools.generateText(options)`, `tools.generateImage(options)` |
| `commands` | `tools.runCommand(name, text)` |
| `network` | `tools.fetch(url, options)`, `https` only, limited to `hosts` when it is not empty, redirects included |
| `shell` | `tools.shell(command, options)` |

- Using something that is off stops the run: "This script needs “Run shell commands”. Turn it on in Behavior." The editor also warns when it sees the name.
- Context is read before the script starts, so it matches the moment the shortcut was pressed.
- `generateText` and `generateImage` take `provider`, `model`, `prompt`, `effort`, `temperature` and `maxOutputTokens`. `provider` is required, so a script always says where the text goes. `model` is too, except for Apple, which has no images. `generateImage` returns a result the script can return as it is.
- `runCommand` finds a command by its exact name. A missing or duplicated name is an error, a disabled one too, and renaming a command warns if a script mentions it. It returns the command's result and never writes it anywhere. A script it runs keeps its own permissions and needs its own approval. Its context comes from the app the run started in. A command that is already running further up the chain is an error, so loops end.
- `shell` runs the user's login shell (`$SHELL -l -c`) in the home folder. `stdin` is text or bytes. It returns `stdout` and `stderr` as text; `output: "bytes"` makes `stdout` a `Uint8Array`. A non-zero exit status is an error, with stderr in the log. When the shell ends, so does everything it left in the background, except a process that started a session of its own, as daemons do. Stopping a run asks its processes to end and gives them half a second to clean up. Text should go in through `stdin`: placed inside the command, it could be run as code.

**Results.** A script returns one of these:

- A string, used exactly as returned. Only plain text can replace the selection.
- `{ type, data }`, where `type` is a MIME type and `data` is a string or bytes.
- A list of them: the same thing in several formats, such as an SVG and a PNG. They go on the clipboard as one item, and the app that pastes picks one.

§10 says where each one goes.

**Approval.** config.json says which permissions a script asks for. Each Mac approves the exact script, permissions, hosts and "When nothing is selected" setting, which can give the script the clipboard. It keeps that in `LocalState` ([ADR 2](adr/0002-approve-scripts-per-mac.md)).

- A command created in the app starts approved, and editing it in the app keeps it approved.
- The starter scripts (§7.2) are approved when the app writes them to a new config.json, from the app's own copy and not from the file.
- A script that arrived or changed outside the app doesn't run. The pill says it needs approval, and **Review** shows what it asks for, what it gets when nothing is selected, what is new, and the code. It also warns about invisible characters and unusual line breaks. When the script was started by another one, the pill is the same, and **Review** opens the one that needs approval.
- While a script waits for approval, editing it doesn't approve it. The "Transform with" menu is off until then: switching to a prompt and back would look like writing the script here.

**Engine.** QuickJS-ng, vendored and running inside the app, off the main thread ([ADR 1](adr/0001-quickjs-for-scripts.md)).

- Each run gets a new engine that is released when it ends. Nothing is kept between runs.
- "Timeout" covers the whole run, nested commands included. Stopping or cancelling interrupts the script, cancels its requests, and ends the shell processes it started.
- Memory is limited, so a runaway script fails instead of slowing down the Mac. What a script returns or passes to its tools has a limit too: 256 MB and about a million values.
- `console.log` is added to the run's log entry, under the same rule as other text (§11).
- Not included: imports and npm packages, `Intl`, and timers.

## 8. Platform, permissions, distribution

### 8.1 Permissions

| Permission | Why | When it is requested |
|---|---|---|
| Accessibility | Read and write the selection over AX, post synthetic ⌘C/⌘V | Onboarding. A page of the first-run wizard opens System Settings and polls until access is granted. It can be skipped; **Grant Accessibility Access…** in the menu opens it again. From macOS 27.3, also the first time a shortcut is used in an app that isn't allowed. |
| Network (outgoing) | OpenRouter, OpenAI or a compatible server, and scripts that ask for it | Implicit (the app is not sandboxed). macOS may ask before the app reaches a server on the local network. |

**Access to only some apps.** From macOS 27.3 the user can allow all apps ("Override System Protections", with a long warning) or choose them. The app works with either and recommends choosing ([ADR 4](adr/0004-work-with-access-to-chosen-apps.md)).

- The wizard shows a silent video of these steps (`Resources/AllowAccess.mp4`), with the same steps in writing. It only shows from macOS 27.3, because older versions have other settings, and only until access is granted. A click pauses it, and with Reduce Motion it doesn't start by itself. It was recorded in a test VM, so it has nobody's data. Record it again if Apple changes that screen.
- `AXIsProcessTrusted()` is true with a single app allowed. `kAXTrustedCheckOptionTargetBundleIdentifier` tells about one app, or about all of them. There is no way to list the allowed ones.
- At the start of a run the app tries to use the target, and stops on `kAXErrorAPIDisabled`. It doesn't only check: with "Ask First", macOS asks the user when something tries.
- **Allow…** asks for that app and opens System Settings. macOS shows no dialog for this. While the pill is up, the app checks every second, for up to 5 minutes, and then says to press the shortcut again. It doesn't run the command by itself, because the selection may be another by then. No restart is needed.
- Its own windows need no access to be read, but macOS drops keys the app posts to itself. There it calls Copy, Paste and Select All directly.

### 8.2 Distribution

- **Not sandboxed:** Developer ID–signed, notarized, and distributed as a zip on GitHub (`scripts/release.sh`, [ADR 5](adr/0005-release-from-the-mac.md)). Controlling other apps through Accessibility and posting synthetic keystrokes do not work inside the App Sandbox, which rules out the Mac App Store.
- **Agent app.** `LSUIElement = YES`, with AppKit's life cycle, an `NSStatusItem` and AppKit windows hosting SwiftUI. A SwiftUI `App` with a `MenuBarExtra` takes about 4 MB more while idle. While one of its windows is open the app is also in the Dock and in ⌘-Tab; the floating Commands list doesn't count.
- **Memory.** Idle in the menu bar is the normal state, so everything else loads on demand and is released: SwiftUI (first pill, chooser or window), the model list (only while a window shows it), closed windows, and a run's text when it ends.
- **Launch at login.** Use `SMAppService.mainApp`.
- **Development note.** Accessibility grants are tied to the code signature. Sign debug builds with a stable development certificate, not ad-hoc, or the permission resets on every build.

## 9. Providers

```swift
protocol ModelProvider: Sendable {
  var id: ProviderID { get }
  func availability() async -> ProviderAvailability       // .ready | .unavailable(reason)
  func run(_ request: ModelRequest) async throws -> ModelResult  // honors Task cancellation
}
enum ModelResult { case text(String), image(Data, uti: UTType) }
```

### 9.1 Apple Foundation Models (on device)

- **One message.** The whole prompt is sent as a single user message, on every provider. Sending the text before the selection as the session's instructions, and the selection alone as the message, made the on-device model answer the selection instead of transforming it ("What is the capital of France?" was summarized as "Paris").
- **API.** `LanguageModelSession` and `respond(to:options:)`, with `GenerationOptions` for temperature and maximum response tokens. A new session is created for every run; runs share no history.
- **Availability.** Check `SystemLanguageModel.default.availability`. The model is unavailable when the device is ineligible, Apple Intelligence is turned off, or model assets are still downloading. Commands that use the on-device model show this reason in Settings and in the error pill.
- **Context limit.** The context is small: Apple documents 4096 tokens per session, and the code should read `SystemLanguageModel.contextSize` rather than hard-code it.
  - Before calling the model, estimate the token count of the prompt and the expected output.
  - If the input is too large, fail fast with "Selection too long for the on-device model. Use an OpenRouter or OpenAI model."
  - Overflow can still throw at run time; map that error to the same message.
- **Settings.** `effort` and `model` do not apply to this provider and are hidden in the UI.
- **Output.** Text only.

### 9.2 OpenRouter

**Request**

- Endpoint: `POST https://openrouter.ai/api/v1/chat/completions` (OpenAI-compatible).
- Auth: `Authorization: Bearer <key>`, with the key read from the Keychain.
- Attribution headers (`X-OpenRouter-Title`, and `X-Title` for backwards compatibility) carry only the app's generic name. `HTTP-Referer` is left out: the app has no website.

**Effort**

- Sent as `reasoning: { "effort": "<level>" }`.
- Omitted when `effort` is nil, and for models that don't support reasoning.

**Images**

- Endpoint: `POST https://openrouter.ai/api/v1/images`, with the model and the prompt.
- The image comes back in `data[0]`, as base64 or as an address to download.

**Model picker**

- `GET /api/v1/models`, cached for a day.
- Filtered by output modality according to the command's `resultKind`.
- The user can also enter a model slug by hand.

**Errors**

- HTTP status and OpenRouter error body go to the run log. The pill shows a short message.
- 401 → "Invalid OpenRouter key".
- 402 → "Out of credits".
- 429 → "Rate limited".
- Timeout → "Timed out after N s".

### 9.3 OpenAI and compatible servers

**Base URL**

- `https://api.openai.com/v1` by default. It can be any server that speaks the same API, such as LiteLLM, Ollama or LM Studio. One base URL serves every OpenAI command.
- It is per-machine state, never in config.json (docs/adr/0003). Each base URL has its own key.
- OpenAI needs a key. For other servers it is optional, and without one no `Authorization` header is sent.
- `http` only for this Mac, `.local` names and IP addresses. `NSAllowsLocalNetworking` lets macOS allow those.
- If the address has no version, saving it asks for `/v1/models`. If the server answers there, `/v1` is added.
- Redirects to another server are not followed.

**Requests**

- Text: `POST /chat/completions`. Every compatible server supports it, unlike the Responses API. Models that only work with Responses, such as the `-pro` ones, don't work.
- Effort goes in `reasoning_effort`, and is omitted when nil. Each model supports different levels, and the model list doesn't say which, so an unsupported one shows the server's error.
- `maxOutputTokens` goes in `max_completion_tokens` for OpenAI, and in `max_tokens` for other servers.
- Images: `POST /images/generations`. The result is base64 or an `https` address, which is downloaded without the key.

**Model picker**

- `GET /models`, cached for a day and forgotten when the base URL or the key changes.
- The list has only names. For OpenAI, the ones that can't answer (speech, embeddings and so on) are hidden by name. Other servers show everything. The user can always type a name.

**Errors**

- As in §9.2, plus: an unknown model names the model and the server, and a server that can't be reached is named too.

## 10. Results

| Result | `output = replace` | `output = clipboard` |
|---|---|---|
| text | Paste (or AX write) over the selection | `NSPasteboard` string |
| image | **Not allowed**: Settings forces clipboard | `NSPasteboard` PNG. Optionally also saved to `~/Downloads/QuickTransform/`. |
| other types (scripts only) | **Not allowed**: always the clipboard | `NSPasteboard` data under the type macOS has for the MIME type, such as `public.svg-image` |

For results with a type (§7.3):

- `text/plain` is the same as a plain string.
- PNG, JPEG and other bitmap images are written as PNG. SVG and PDF are kept as they are. SVG is not converted to PNG automatically: macOS leaves out HTML inside an SVG, which would lose the labels of many Mermaid diagrams.
- Text formats, such as SVG and HTML, also put their source on the clipboard as plain text, unless the script returned its own `text/plain`.
- HTML without a `<meta>` tag that names its encoding gets a `<meta charset="utf-8">`. Without it, Notes reads it as Latin-1 and breaks every accent.
- RTF is the exception among text formats: its source means nothing to a person, so it is not added as plain text.
- A type macOS doesn't know, or image data that can't be read, is an error, and nothing is copied. So is a PNG or JPEG that was cut off, or an image of more than 250 million pixels.

What apps paste, tested on macOS 27:

| App | SVG | PNG | SVG and PNG | HTML |
|---|---|---|---|---|
| TextEdit (rich text), Notes, Safari and Chrome contenteditable | its source | an image | an image | formatted text |
| VS Code | its source | nothing | its source | its source |

So a script that wants a picture returns a PNG, alone or next to the SVG.

Post-processing for text output of prompts (each step can be turned off per command):

1. Trim whitespace.
2. Keep the trailing newline only if the original selection had one.

Nothing else is removed. Whether the answer may have a lead-in ("Here is…") or a code fence is up to the prompt.

Replacement keeps undo working (§5.3). Clipboard output intentionally **does not** restore the old clipboard.

## 11. Errors, logging, privacy

- **Run log.** The app keeps the last 200 `RunRecord`s in memory and in `~/Library/Application Support/QuickTransform/runs.jsonl`. **Log** in the error pill opens the log window on that record.
  - By default, selection and result text are **not** written to disk; only lengths and metadata are. A setting, "Keep full text in the run log", turns full text on for the runs that follow. Turning it off also removes the text of earlier runs the next time the log is written.
  - Diagnostics also go to `os.Logger` (subsystem `com.diegoux.quicktransform`). Private values use `privacy: .private`.
- **Retry.** Re-runs with the captured input. Retry does not capture again, because the selection may have changed.
- **Network disclosure.** Text sent to OpenRouter or OpenAI leaves the device. For another base URL, the editor and Settings name its host, or say it is a server on this Mac. Settings labels each command "On device" or "Sends text to OpenRouter (model X)".
- **Scripts.** A script can only send text anywhere through a permission the user approved on this Mac (§7.3). The log lists the tools a run used.
  - An error message from a model or its server, one that a script wrote, or one that quotes something from a script such as a host or a command name, can hold the text it worked on. The pill shows it in full. Like that text, it is only written to disk when full text is on. Otherwise the log says what kind of error it was, and the line. The system log never has it.
- **Key handling.** The key is read from the Keychain only at request time.

## 12. Settings UI (SwiftUI)

Commands have their own window (§3.6). The command editor has: name, shortcut recorder, provider, model picker, effort, prompt with placeholder insertion menu, result kind, output mode, empty-selection policy, timeout, and clean-up options.

A standard macOS settings window (AppKit's toolbar tab style): an icon per page, the page's name as the window title, and a height that fits the page.

| Page | Contents |
|---|---|
| **General** | Launch at login, pill position (small pictures of the screen, like Appearance in System Settings), whether `⌃⌥⇧⌘` is shown as `✦` (§3.5), permissions status with "Open System Settings" buttons, config file location ("Reveal in Finder"). |
| **Providers** | OpenRouter key (Keychain), "Verify Key" button, credit balance (when the API gives it), OpenAI base URL and its key, Apple Intelligence availability status. |
| **Behavior** | Read and write method defaults, copy/paste timeouts, results. |
| **Apps** | Per-app overrides. Yours come first. The built-in ones show only with "Show built-in overrides" on, unless they were changed. |

## 13. Testing strategy

- **Core unit tests (Swift Testing).** Cover:
  - template rendering;
  - config decoding;
  - the chooser state machine;
  - the run state machine;
  - post-processing;
  - OpenRouter request encoding and response decoding (fixtures, including image responses and error bodies);
  - token estimation guards;
  - scripts: the engine and its limits, approvals, results and clipboard formats, the shell (real processes), and `fetch` (a fake network).
- **Integration.** A `FakeProvider` (configurable delay, result, or error) drives the whole pipeline without network access.
- **VM harness.** `scripts/vm-test.sh` drives the real app in a throwaway VM: the tested apps below, the chooser, and scripts from the shortcut to the clipboard, with approval, every tool, and stopping a run. It needs the network for one `fetch` case.
- **Tested apps.** The harness covers these apps:
  - Editable: TextEdit, Notes, Safari and Chrome (`<textarea>` and contenteditable), and VS Code. The word is replaced, one ⌘Z restores the original, and the clipboard keeps its earlier contents. With only a caret, nothing changes.
  - Read-only: Safari page text, Preview (PDF) and Terminal. The result goes to the clipboard and nothing is pasted.
- **By hand.** The harness doesn't cover Mail, Slack, Xcode, Pages, full-screen apps or multiple Spaces.

## 14. References

- QuickJS-ng: <https://github.com/quickjs-ng/quickjs>
- Apple, Foundation Models: <https://developer.apple.com/documentation/foundationmodels>
- Apple, Managing the context window: <https://developer.apple.com/documentation/foundationmodels/managing-the-context-window>
- OpenRouter, Image generation: <https://openrouter.ai/docs/guides/overview/multimodal/image-generation>
- OpenRouter, Reasoning tokens: <https://openrouter.ai/docs/guides/best-practices/reasoning-tokens>
- NSPasteboard transient-type convention: <http://nspasteboard.org>
