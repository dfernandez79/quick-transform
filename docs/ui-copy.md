# UI copy

All the text in the app, by where it appears. `{…}` is filled in by the app. A dash means the text explains itself.

## Menu bar menu

| Label | What it does |
|---|---|
| Grant Accessibility Access… | Opens the welcome window at its Accessibility page. Only without that permission |
| Cancel Run | Stops the command that is running. Only during a run |
| Show Commands | Opens the small floating list of commands |
| Edit Commands… | Opens the window to create and change commands |
| Settings… | Opens Settings |
| Copy Last Result | Copies the result of the latest run again |
| Recent Runs… | Opens the run log |
| Debug | Only when the menu is opened with ⌥ held |
| Quit Quick Transform | — |

### Debug

| Label | What it does |
|---|---|
| Pause Shortcuts | Turns all shortcuts off until it is unchecked |
| Read Method | Forces how the selection is read, on this Mac only |
| Read Method: From config.json | Uses the setting |
| Read Method: AX, then ⌘C | Asks Accessibility first, then copies |
| Read Method: Always ⌘C | Always copies |
| Write Method | Forces how the result is written, on this Mac only |
| Write Method: From config.json | Uses the setting |
| Write Method: Paste (⌘V) | Pastes |
| Write Method: AX write | Writes through Accessibility |
| Fake Provider (2s, Uppercase) | Answers with the prompt in uppercase instead of asking a model |
| Force Provider Error | Makes every model request fail |
| Show Welcome Window… | Opens the welcome window again |

## Welcome window

Window title: **Welcome to Quick Transform** (hidden, but read by VoiceOver)

### Buttons on every page

| Label | What it does |
|---|---|
| Skip Setup | Closes the window for good. Not on the last page |
| Back | Goes to the previous page |

### Page 1: Welcome to Quick Transform

- Select text in any app, press a shortcut, and transform it on the fly.
- Button: **Get Started**

### Page 2: Allow Accessibility

- Quick Transform uses macOS Accessibility to read selected text and paste the results. Nothing is monitored outside a run.

| Label | What it does |
|---|---|
| Open System Settings | Asks for the permission and opens its page |
| Waiting for access… | Shows until the permission is on |
| Access granted | Shows when it is on |
| Not Now | Next page, without the permission |
| Continue | Next page, with the permission |

### Page 3: Add an API Key

- Optional. Starter commands run on-device with Apple Intelligence. Add a key to use models from OpenRouter or OpenAI.

| Label | What it does |
|---|---|
| OpenRouter, OpenAI | Switch between the two |
| Base URL | OpenAI only. Filled in with the current one |
| sk-or-…, sk-…, Optional | Placeholder of the key field. “Optional” for a server that isn’t OpenAI |
| Stored in Keychain. You can also add one later in Settings. | Note under the field |
| Key saved | Shows instead of the field when there is a key |
| Couldn’t save the key to Keychain. | Error |
| Not Now | Next page, without a key |
| Save and Continue | Saves the typed key and base URL |
| Continue | Next page, when there is a key |

### Page 4: Try it

- With this text selected, press {shortcut}
- (✦ is ⌃⌥⇧⌘)
- Press a number or use ↑, ↓, and Return to select a command. *(several commands)*
- It runs “{command}”. *(one command)*
- Assign a shortcut in Edit Commands, then select text and press it. *(no shortcuts)*
- Practice text: Their going to send the notes tommorow, and we was hoping you could review them. *(the mistakes are on purpose)*

| Label | What it does |
|---|---|
| Use Show Commands in the menu bar to see all commands. | Status before the first run |
| Replaced. It works the same way in other apps. | Status after a run |
| Copied to clipboard. | Status after a run that copies |
| Requires Accessibility access. Go back to grant it. | Status without the permission |
| Shortcuts are paused. Hold ⌥, open the menu bar icon, and turn off Debug → Pause Shortcuts. | Status while paused |
| Reset Text | Puts the practice text back |
| Open Settings | Opens Settings at Providers |
| Done | Closes the window for good |

## Commands panel

Window title: **Commands**

| Label | What it does |
|---|---|
| No shortcut | Heading of the commands without one |
| No commands | The list is empty |
| Drop to run | Shows on a command while text is dragged over it |

## Edit Commands

Window title: **Edit Commands** (hidden, but read by VoiceOver)

### Sidebar

| Label | What it does |
|---|---|
| Search | Filters the list |
| Add command | Tooltip of the + button |
| New Command | Name a new command starts with |
| No shortcut | Heading of the commands without one |
| No matching commands | The search found nothing |
| Duplicate | Right-click menu. The copy is called “{name} copy” |
| Delete | Right-click menu |
| Delete Command | Name of the action in Undo |
| Move Command | Name of the action in Undo |

### Nothing selected

- **Select a command**
- Commands that share a shortcut appear in a numbered chooser. Drag to reorder or move between shortcut groups.

### Top of the editor

| Label | What it does |
|---|---|
| Command name | Placeholder of an empty name |
| Untitled | Stands for an empty name in the lists |
| Click to rename | Tooltip of the name |
| Disable command | Tooltip of the switch |
| Enable command | Tooltip of the switch |
| Shortcut | — |
| None | No shortcut. Click it to record one |
| Press shortcut… | While recording |
| then | Between the shortcut and the number to press |
| Change shortcut | Tooltip |
| Remove shortcut | Tooltip of ✕ |
| In use by another app | Warning: macOS didn't give the shortcut to this app |
| Enter a command name. | Warning |
| “{command}” still references “{name}”. | Warning after renaming, when a script runs the command by its name |
| “{commands}” still reference “{name}”. | The same, for several scripts |
| This script requires approval to run. | Warning for a script that came from outside the app |
| Review… | Opens the Review Script window |

### Transformation tab

| Label | What it does |
|---|---|
| Transform with | What does the work |
| AI model | Heading in that menu |
| Apple Intelligence (On-Device) | Apple's model, on this Mac |
| OpenRouter | A model on OpenRouter |
| OpenAI | A model on OpenAI or the server in Settings |
| Code | Heading in that menu |
| JavaScript | A script |
| Model | OpenRouter and OpenAI |
| vendor/model, model | Placeholder of the model field |
| Choose a model | Tooltip of the warning sign beside the field |
| Browse… | Opens the model list |
| Reasoning effort | How long the model thinks before it answers. OpenRouter and OpenAI |
| Model default | Leaves the effort to the model |
| None, Minimal, Low, Medium, High, Extra High, Max | The levels |
| Text is sent to OpenRouter. | Note under the prompt |
| Text is sent to {server}. | Note under the prompt: OpenAI, a server on this Mac, or the host |
| Text stays on this Mac. | Note under the prompt |
| Selected text is appended automatically. | Note when the prompt has no `{{selection}}` |
| Insert Placeholder | Menu that adds a placeholder to the prompt |
| Can use: {names} | Under a script: what it can use |

Warnings:

- Add an {provider} key in Settings → Providers.
- The on-device model supports text only.
- Unknown placeholder {{name}}.
- Requires “{switch}”. Enable it in Behavior.
- No command named “{name}”.
- Apple Intelligence isn’t supported on this Mac.
- Enable Apple Intelligence in System Settings.
- The on-device model is still downloading
- The on-device model is unavailable

### Insert Placeholder… menu

| Label | Inserts |
|---|---|
| Selection | `{{selection}}` |
| App name | `{{app}}` |
| Window title | `{{windowTitle}}` |
| Page URL | `{{url}}` |
| Clipboard | `{{clipboard}}` |
| 10 lines before the selection | `{{before}}` |
| 10 lines after the selection | `{{after}}` |
| Date and time | `{{date}}` |

### Model list

| Label | What it does |
|---|---|
| Search text models | Placeholder, for commands that return text |
| Search image models | Placeholder, for commands that return an image |
| Refresh the model list | Tooltip of ↻ |
| {number} text models, updated {time ago} | Status. “image models” for images |
| Loading the model list… | Status while the first list loads |
| No model list yet | Status without a list |
| Press ↻ to load the model list. | Empty list |
| No matching models | The search found nothing |

### Behavior tab

| Label | What it does |
|---|---|
| Result | What the model returns. Prompts only |
| Text | — |
| Image | — |
| Send result to | Where the result of a prompt goes |
| Send text to | The same, for a script |
| Other formats go to the clipboard. | Note for scripts, about images and other formats |
| Replace selection | Pastes over the selected text |
| Copy to clipboard | Only copies |
| Clipboard (always for images) | Shows instead of the menu for images |
| When nothing is selected | — |
| Show error | Doesn't run |
| Use clipboard | Runs on what is on the clipboard |
| Select all and run | Presses ⌘A first |
| Insert at cursor | Runs without any text and inserts the result at the cursor |
| Timeout | Time limit |
| {number} seconds | — |
| Timeout must be between 1 and 600 seconds. | Warning |

**Output cleanup** (prompts that return text)

| Label | What it does |
|---|---|
| Trim whitespace | Removes spaces and line breaks around the answer |
| Preserve trailing line break | Ends with a line break only if the selected text did |

**Script permissions** (scripts)

| Label | What it does |
|---|---|
| App and window title | Gives the script the app's name and its window title |
| Page URL | Gives it the address of the web page |
| Clipboard | Gives it the text on the clipboard |
| Surrounding text | Gives it the text before and after |
| Use AI models | Lets it ask for text or images |
| Run other commands | Lets it run commands by name |
| Network access | Lets it open https addresses |
| Allowed hosts | Limits the network to some hosts |
| Any host | Placeholder of that field |
| Comma-separated host names | Tooltip of that field |
| Run shell commands | Lets it run anything in the shell |
| Selection and date are always available. | Note |
| “{host}” isn’t a valid host name (e.g., api.example.com). | Warning |

## Review Script

Window title: **Review Script**

- **Allow “{command}” to run on this Mac?**
- This script was created outside Quick Transform. Review it before allowing. *(new script)*
- This script was modified outside Quick Transform since you approved it. Review the changes before allowing. *(changed script)*
- Accesses only the selected text and date. *(no switches on)*
- Can access: *(followed by the names of the switches)*
- (any host) *(after “Network access”)*
- If nothing is selected: doesn’t run.
- If nothing is selected: uses clipboard.
- If nothing is selected: selects all text.
- If nothing is selected: runs without input.
- Contains hidden characters or unusual line breaks that can disguise code.

| Label | What it does |
|---|---|
| New | Marks what changed since the last approval |
| Don't Allow | Closes the window. The script stays blocked |
| Allow | Approves this exact script |

## Chooser

It shows only the names and numbers of the commands.

## Pill

| Label | What it does |
|---|---|
| {command}… | Running, followed by the seconds |
| Busy | A shortcut was pressed during a run |
| Cancel | Tooltip of ✕ |
| Replaced | Success |
| Inserted | Success, when nothing was selected |
| Copied to clipboard | Success |
| Copy result | Button on a notice, when the pointer is over it |
| Log | Button on an error. Opens the run in the log |
| Retry | Button on an error |
| Dismiss | Button on an error |
| Review | Button when a script needs approval |

Notices:

- Copied to clipboard.
- No target app. Copied to clipboard.
- Not editable. Copied to clipboard.
- Focus changed. Copied to clipboard.
- Can’t replace dropped text. Copied to clipboard.
- config.json: {problem}, which is one of:
  - Couldn’t read config.json: {detail}
  - The top level must be an object.
  - Missing “{field}” at {place}.
  - Unknown modifier “{name}”. Use control, option, shift, or command.
- Couldn’t save config.json: {problem}
- Launch at login: {problem}

Errors before the command runs:

- No text selected
- No text selected or on clipboard
- Password fields aren’t supported
- No active app
- Chooser requires Accessibility and Input Monitoring. Check Settings → General.

Errors from a model:

- Add an {provider} key in Settings
- Invalid {provider} key
- Add a key for {server} in Settings
- Invalid key for {server}
- Model “{model}” isn’t available on {server}
- Can’t connect to {server}
- Can’t connect to {server}. Check Privacy & Security → Local Network in System Settings.
- The server redirects to another address
- Out of credits
- Rate limited
- Request blocked by {server}
- No internet connection
- Timed out after {number} s
- Selection too long for the on-device model. Use an OpenRouter or OpenAI model.
- The on-device model returns text only
- Model ran out of tokens before answering. Increase max tokens or lower reasoning effort.
- The model is down or returned an invalid response
- No provider is available for this model
- Image download failed
- Unexpected response: {detail}
- HTTP {number}

Errors from a script:

- “{command}” needs your approval to run
- This script needs “{switch}”. Turn it on in Behavior.
- Script must export a default function.
- Script waited on an operation that never finished.
- The script used too much memory.
- Script threw an unprintable error.
- {message} (line {number}) *(added when the line is known)*
- The script returned nothing. {help}
- The script returned an empty list. {help}
- The script returned {kind}. {help}
- The script returned {kind} without “type” and “data”. {help}
- `{help}` is: Return a string, or an object like { type: "image/png", data: bytes }.
- The script returned “{type}” twice.
- “data” must be a string or bytes, not {kind}.
- macOS doesn't know the type “{type}”.
- The {type} data isn't an image that can be read.
- The image has more than {number} million pixels.
- A script can only pass text, numbers, bytes, lists and objects.
- A script can't pass a function here.
- Object is nested too deeply or has a circular reference.
- There is no tool called “{name}”.
- tools.{tool} needs an object with options, not {kind}.
- tools.{tool} doesn't have an option “{name}”.
- tools.{tool}: “{name}” must be {kind}, not {kind}.
- tools.{tool}: “{name}” can be {values}.
- tools.{tool}: “maxOutputTokens” is out of range.
- tools.{tool} needs a “prompt”.
- tools.{tool} needs a “provider”: appleOnDevice, openRouter, openAI.
- tools.{tool} needs a “model” for {provider}.
- tools.generateImage needs openRouter or openAI as its “provider”.
- tools.runCommand needs the name of a command and the text to give it.
- There is no command called “{name}”.
- There are {number} commands called “{name}”. Give them different names.
- “{name}” is turned off.
- “{name}” is already running and can’t run recursively.
- tools.fetch needs an address.
- tools.fetch needs a full address, like https://example.com.
- tools.fetch only opens https addresses.
- tools.fetch can’t send a body with {method}. Use a method like POST.
- This script can't reach {host}. Add it to the hosts in Behavior.
- Response exceeds {number} MB.
- Couldn’t read server response.
- tools.shell needs a command.
- tools.shell commands can’t contain null bytes. Pass text via “stdin”.
- Shell command failed (exit {number}). Check Run Log for output.
- The shell command printed more than {number} MB.
- The shell didn't start: {problem}

## Settings

The window title is the name of the tab.

### General

| Label | What it does |
|---|---|
| Startup: | — |
| Launch at login | — |
| Feedback position: | Where the pill appears |
| Top center | — |
| Near the text | — |
| Bottom center | — |
| Accessibility: | State of the permission |
| Reads and replaces selected text using ⌘C/⌘V. | Note |
| Input monitoring: | State of the permission |
| May be needed for chooser keyboard navigation. | Note |
| Granted | — |
| Not granted | — |
| Open System Settings | Asks for the permission and opens its page |
| Config file: | Where the file is |
| Reveal in Finder | — |
| Open in Editor | Opens the file |
| Reload | Reads the file again |
| To sync via dotfiles, move or symlink this file to ~/.config/quick-transform/config.json, then relaunch. API keys and local state aren’t stored in this file. | Note |

### Providers

| Label | What it does |
|---|---|
| OpenRouter key: | — |
| sk-or-… | Placeholder of the key field |
| Save to Keychain | Saves the key and checks it |
| Saved in Keychain | Shows instead of the field when there is a key |
| Verify Key | Checks the key with OpenRouter |
| Remove Key | Deletes it from the Keychain |
| Text is sent to OpenRouter. The key is read from Keychain only during requests. | Note |
| Key name: | After verifying |
| Credit remaining: | After verifying |
| Usage: | After verifying, for a key without a limit |
| OpenAI base URL: | — |
| Save | Saves the address, and adds `/v1` if it is missing |
| Reset to OpenAI | Goes back to OpenAI’s address |
| Saved, but not checked. {reason} | The server didn’t answer |
| Enter a full address (e.g., https://litellm.example.com/v1). | Error |
| Use https. Only this Mac, .local names, and IP addresses can use http. | Error |
| Also works with servers compatible with OpenAI, such as LiteLLM, Ollama, and LM Studio. Saved only on this Mac. | Note |
| OpenAI key: | The rest is as for OpenRouter |
| sk-… | Placeholder of the key field |
| Optional | Placeholder for a server that isn’t OpenAI |
| Verify | Checks the address and the key |
| Connected to {server} | It worked |
| Text is sent to {server}. Each base URL has its own key. | Note |
| Apple Intelligence: | — |
| Available | Or one of the reasons listed under the Transformation tab |
| Runs on this Mac. Long selections may exceed its context window. | Note |

### Behavior

| Label | What it does |
|---|---|
| Read selection with: | — |
| Accessibility, then ⌘C | Asks Accessibility first, and copies if that gives nothing |
| Always ⌘C | Always copies |
| Replace selection with: | — |
| Paste (⌘V, undoable) | Pastes |
| Accessibility write | Writes the text through Accessibility, and pastes if that fails |
| Copy timeout: | Longest wait for the app to copy, after ⌘C |
| Restore clipboard after: | How long after pasting your clipboard comes back |
| Wait for modifier keys: | Longest wait for you to let go of ⌃⌥⇧⌘ before the app presses ⌘C or ⌘V |
| {number} ms | — |
| Results: | — |
| Save images to ~/Downloads/QuickTransform | — |
| Keep full text in the run log | Saves the selected text and the result too |

### Apps

- Change how Quick Transform reads and writes text in specific apps.

| Label | What it does |
|---|---|
| No apps added | The list is empty |
| Built-in | Marks an override that comes with the app |
| Clipboard only | Never pastes into that app |
| Read with ⌘C | Always copies in that app |
| Write | How the result is written in that app |
| Default | Uses the Behavior setting |
| Paste | — |
| Accessibility write | Writes through Accessibility |
| Remove | Tooltip of the trash button |
| Restore default | Tooltip, for a built-in override that was changed |
| Add App… | Chooses an app |
| Add | Button in the file dialog |
| Show built-in overrides | Also lists the terminals that come with the app |
| Results for clipboard-only apps are never pasted. Terminals default to clipboard-only mode because pasting can execute commands. | Note |

## Run Log

Window title: **Run Log**

| Label | What it does |
|---|---|
| Clear Log | Deletes all the runs |
| No runs yet | The list is empty |
| Select a run | Nothing is selected |

**Details of a run**

| Section | Labels |
|---|---|
| Run | Command, Started, Duration, Captured after, Status |
| Target | App, PID, Captured with, Input length |
| Provider | Provider, Model, Effort |
| Output | Delivered by, Outcome, Output length |
| Error | The message and its detail |
| Script | Tools used, and what the script printed |
| Text (debug) | The selected text and the result |

| Value | Where |
|---|---|
| Succeeded, Failed, Cancelled, Running | Status |
| {number} characters | Input length |
| Accessibility, Copy (⌘C), Clipboard, Select All & Copy, None, Drag & Drop | Captured with |
| Apple Intelligence, OpenRouter, OpenAI | Provider |
| None, Minimal, Low, Medium, High, Extra High, Max | Effort |
| Paste (⌘V), Accessibility write, Clipboard | Delivered by |
| Replaced, Copied, Copied (fallback) | Outcome |

Messages kept in the log instead of private ones:

- The script failed on line {number}. Its message isn't kept in the log.
- The model failed.
- There is no command with the name the script gave.
- There are {number} commands with the name the script gave.
- A command the script runs is turned off.
- A command the script runs is already running, so it can't run again inside itself.
- A command the script runs needs your approval to run
- This script can't reach a host that isn't in its list. Add it to the hosts in Behavior.
- tools.{tool} got an option it doesn't have.
- tools.fetch failed with network error {number}.
- The script returned a type twice.
- macOS doesn't know the type of the result.
- The data isn't an image that can be read.
- The model's server blocked the request.
- The model's server answered with HTTP {number}.
- AX reported an empty selection twice ({number} ms apart), so ⌘C was not tried.
- … The rest was left out.

## Starter commands

- Fix grammar
- Summarize
- Make concise
- Translate to English

## Only for VoiceOver

| Where | Text |
|---|---|
| Menu bar icon | Quick Transform |
| Menu bar icon | Quick Transform, running |
| Menu bar icon | Quick Transform, paused |
| Pill | Running {command} |
| Pill | Cancel {command} |
| Pill | Error: {message} |
| Pill | Busy. Cancel the current run first. |
| Chooser | Choose a command: {numbers and names} |
| Welcome window | Page {number} of {number} |
| Welcome window | Practice text |
| Edit Commands | Add Command |
| Edit Commands | Enabled |
| Edit Commands | Renames the command |
| Edit Commands | Shortcut: {shortcut}. Click to record. |
| Edit Commands | Shortcut: {shortcut}. Recording. |
| Edit Commands | Remove shortcut |
| Edit Commands | {tab} needs attention |
| Edit Commands | Prompt |
| Edit Commands | Script |
| Edit Commands | Loading the model list |
| Settings, Apps | Remove override for {app} |
| Settings, Apps | Restore default for {app} |

## Menus that are never shown

macOS doesn't show the main menu of a menu bar app. These exist only so that their shortcuts work.

- Quick Transform: Settings…, Hide Quick Transform, Quit Quick Transform
- File: Close
- Edit: Undo, Redo, Cut, Copy, Paste, Paste and Match Style, Select All
- View: Toggle Sidebar, Enter Full Screen
- Window: Minimize
