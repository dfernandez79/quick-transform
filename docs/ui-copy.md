# UI copy

All the text in the app, by where it appears. `{…}` is filled in by the app. A dash means the text explains itself.

## Menu bar menu

| Label | What it does |
|---|---|
| Grant Accessibility Access… | Opens the welcome window at its Accessibility page. Only without that permission |
| Cancel Current Run | Stops the command that is running. Only during a run |
| Show Commands | Opens the small floating list of commands |
| Edit Commands… | Opens the window to create and change commands |
| Settings… | Opens Settings |
| Copy Last Result | Copies the result of the latest run again |
| Recent Runs… | Opens the run log |
| Pause Shortcuts | Turns all shortcuts off until it is unchecked |
| Debug | Only when the menu is opened with ⌥ held |
| Quit Quick Transform | — |

### Debug

| Label | What it does |
|---|---|
| Read method | Forces how the selection is read, on this Mac only |
| Read method: From config.json | Uses the setting |
| Read method: AX, then ⌘C | Asks Accessibility first, then copies |
| Read method: Always ⌘C | Always copies |
| Write method | Forces how the result is written, on this Mac only |
| Write method: From config.json | Uses the setting |
| Write method: Paste (⌘V) | Pastes |
| Write method: AX write | Writes through Accessibility |
| Fake provider (2 s, uppercase) | Answers with the prompt in uppercase instead of asking a model |
| Force provider error | Makes every model request fail |
| Show Welcome Window… | Opens the welcome window again |

## Welcome window

Window title: **Welcome to Quick Transform** (hidden, but read by VoiceOver)

### Buttons on every page

| Label | What it does |
|---|---|
| Skip Setup | Closes the window for good. Not on the last page |
| Back | Goes to the previous page |

### Page 1: Welcome to Quick Transform

- Select text in any app, press a shortcut, and get it back transformed.
- Button: **Get Started**

### Page 2: Allow Accessibility

- Quick Transform reads the selected text, and pastes the result back, through macOS Accessibility. Nothing is monitored outside a run.

| Label | What it does |
|---|---|
| Open System Settings | Asks for the permission and opens its page |
| Waiting for access… | Shows until the permission is on |
| Access allowed | Shows when it is on |
| Not Now | Next page, without the permission |
| Continue | Next page, with the permission |

### Page 3: Add an OpenRouter key

- Optional. The starter commands run on device with Apple Intelligence. Add a key to use OpenRouter models; text sent there leaves this Mac.

| Label | What it does |
|---|---|
| sk-or-… | Placeholder of the key field |
| Kept in your Keychain. You can add it later in Settings. | Note under the field |
| Key saved | Shows instead of the field when there is a key |
| The key couldn't be saved in the Keychain. | Error |
| Not Now | Next page, without a key |
| Save and Continue | Saves the typed key |
| Continue | Next page, when there is a key |

### Page 4: Try it

- With this text selected, press {shortcut}
- (✦ is ⌃⌥⇧⌘)
- Then pick a command by its number, or with ↑ ↓ and Return. *(several commands)*
- It runs “{command}”. *(one command)*
- Give a command a shortcut in Edit Commands, then select text and press it. *(no shortcuts)*
- Practice text: Their going to send the notes tommorow, and we was hoping you could review them. *(the mistakes are on purpose)*

| Label | What it does |
|---|---|
| Show Commands in the menu bar lists them all. | Status before the first run |
| Replaced. It works the same way in other apps. | Status after a run |
| The result is on the clipboard. | Status after a run that copies |
| This needs Accessibility access. Go back to allow it. | Status without the permission |
| Shortcuts are paused. Resume them from the menu bar. | Status while paused |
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
| Add a command | Tooltip of the + button |
| New command | Name a new command starts with |
| No shortcut | Heading of the commands without one |
| No matching commands | The search found nothing |
| Duplicate | Right-click menu. The copy is called “{name} copy” |
| Delete | Right-click menu |
| Delete Command | Name of the action in Undo |
| Move Command | Name of the action in Undo |

### Nothing selected

- **Select a command**
- Commands that share a shortcut appear in a numbered chooser. Drag a command to change its number, or into another group to change its shortcut.

### Top of the editor

| Label | What it does |
|---|---|
| Command name | Placeholder of an empty name |
| Untitled | Stands for an empty name in the lists |
| Click to rename | Tooltip of the name |
| Turn off this command | Tooltip of the switch |
| Turn on this command | Tooltip of the switch |
| Shortcut | — |
| None | No shortcut. Click it to record one |
| Type a shortcut… | While recording |
| then | Between the shortcut and the number to press |
| Click to change the shortcut | Tooltip |
| Remove the shortcut | Tooltip of ✕ |
| In use by another app | Warning: macOS didn't give the shortcut to this app |
| The command needs a name. | Warning |
| “{command}” still uses the old name, “{name}”. | Warning after renaming, when a script runs the command by its name |
| “{commands}” still use the old name, “{name}”. | The same, for several scripts |
| This script needs your approval to run on this Mac. | Warning for a script that came from outside the app |
| Review… | Opens the Review Script window |

### Transformation tab

| Label | What it does |
|---|---|
| Transform with | What does the work |
| AI model | Heading in that menu |
| Apple, on device | Apple's model, on this Mac |
| OpenRouter | A model on OpenRouter |
| Code | Heading in that menu |
| JavaScript | A script |
| Model | OpenRouter only |
| vendor/model | Placeholder of the model field |
| Choose a model. | Tooltip of the warning sign beside the field |
| Browse… | Opens the model list |
| Reasoning effort | How long the model thinks before it answers. OpenRouter only |
| Model default | Leaves the effort to the model |
| None, Minimal, Low, Medium, High, Xhigh, Max | The levels |
| Text is sent to OpenRouter. | Note under the prompt |
| Text stays on this Mac. | Note under the prompt |
| The selected text is added at the end. | Note when the prompt has no `{{selection}}` |
| Insert Placeholder… | Menu that adds a placeholder to the prompt |
| Can use: {names} | Under a script: what it can use |

Warnings:

- Add an OpenRouter API key in Settings → Providers.
- The on-device model returns text only. Choose an OpenRouter image model.
- Unknown placeholder {{name}}.
- The script uses something that is off. Turn on “{switch}” in Behavior.
- The script runs “{name}”, but no command has that name.
- This Mac can't run Apple Intelligence
- Turn on Apple Intelligence in System Settings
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
| No matching models. | The search found nothing |

### Behavior tab

| Label | What it does |
|---|---|
| Result | What the model returns. Prompts only |
| Text | — |
| Image | — |
| Send it to | Where the result of a prompt goes |
| Send text to | The same, for a script |
| Anything else goes to the clipboard. | Note for scripts, about images and other formats |
| Replace selection | Pastes over the selected text |
| Copy to clipboard | Only copies |
| Clipboard, always for images | Shows instead of the menu for images |
| When nothing is selected | — |
| Show an error | Doesn't run |
| Use the clipboard | Runs on what is on the clipboard |
| Select all, then run | Presses ⌘A first |
| Insert the result | Runs without any text and inserts the result at the cursor |
| Stop after | Time limit |
| {number} seconds | — |
| Timeout must be between 1 and 600 seconds. | Warning |

**Clean up the answer** (prompts that return text)

| Label | What it does |
|---|---|
| Trim whitespace | Removes spaces and line breaks around the answer |
| Match the selection’s last line break | Ends with a line break only if the selected text did |

**The script can use** (scripts)

| Label | What it does |
|---|---|
| App and window title | Gives the script the app's name and its window title |
| Page URL | Gives it the address of the web page |
| Clipboard | Gives it the text on the clipboard |
| Text around the selection | Gives it the text before and after |
| Ask AI models | Lets it ask for text or images |
| Run other commands | Lets it run commands by name |
| Fetch from the network | Lets it open https addresses |
| Only these hosts | Limits the network to some hosts |
| Any host | Placeholder of that field |
| Host names, separated by commas | Tooltip of that field |
| Run shell commands | Lets it run anything in the shell |
| The selection and the date are always available. | Note |
| “{host}” isn't a host name. Write it like api.example.com. | Warning |

## Review Script

Window title: **Review Script**

- **Allow “{command}” to run on this Mac?**
- This script didn't come from this app on this Mac. Read it before you allow it. *(new script)*
- This script changed outside the app since you allowed it. Read it before you allow it again. *(changed script)*
- It only gets the text to work on and the date. *(no switches on)*
- It can use: *(followed by the names of the switches)*
- (any host) *(after “Fetch from the network”)*
- When nothing is selected, it doesn't run.
- When nothing is selected, it gets what is on the clipboard.
- When nothing is selected, it gets all the text.
- When nothing is selected, it runs without any text.
- It has invisible characters or unusual line breaks, which can make code look like something else.

| Label | What it does |
|---|---|
| New | Marks what changed since the last approval |
| Don't Allow | Closes the window. The script stays blocked |
| Allow on This Mac | Approves this exact script |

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

- Result copied to clipboard.
- No target. Result copied to clipboard.
- Not editable. Result copied to clipboard.
- Focus changed. Result copied to clipboard.
- Can't replace dropped text here. Result copied to clipboard.
- config.json: {problem}, which is one of:
  - config.json is version {number}, but this app reads up to version {number}. Update Quick Transform.
  - config.json could not be read: {detail}
  - The top level must be an object.
  - No migration from version {number}.
  - missing "{field}" at {place}
  - Unknown modifier "{name}". Use control, option, shift or command.
- Could not save config.json: {problem}
- Launch at login: {problem}

Errors before the command runs:

- No text selected
- No text selected, and the clipboard has no text
- Password fields are not supported
- No app is focused
- The chooser needs Accessibility and Input Monitoring access. Check Settings → General.

Errors from a model:

- Add an OpenRouter key in Settings
- Invalid OpenRouter key
- Out of credits
- Rate limited
- Request blocked by OpenRouter
- No internet connection
- Timed out after {number} s
- Selection too long for the on-device model. Use an OpenRouter model.
- The on-device model returns text only
- The model used its whole token budget before answering. Raise max tokens or lower the effort.
- The model is down or returned an invalid response
- No provider is available for this model
- Image download failed
- Unexpected response: {detail}
- HTTP {number}

Errors from a script:

- “{command}” needs your approval to run
- This script needs “{switch}”. Turn it on in Behavior.
- The script needs “export default” with a function.
- The script waits for something that never happens.
- The script used too much memory.
- The script threw something that can't be shown.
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
- An object is nested too deeply, or contains itself.
- There is no tool called “{name}”.
- tools.{tool} needs an object with options, not {kind}.
- tools.{tool} doesn't have an option “{name}”.
- tools.{tool}: “{name}” must be {kind}, not {kind}.
- tools.{tool}: “{name}” can be {values}.
- tools.{tool}: “maxOutputTokens” is out of range.
- tools.{tool} needs a “prompt”.
- tools.{tool} needs a “model” for OpenRouter.
- tools.generateImage only works with OpenRouter.
- tools.runCommand needs the name of a command and the text to give it.
- There is no command called “{name}”.
- There are {number} commands called “{name}”. Give them different names.
- “{name}” is turned off.
- “{name}” is already running, so it can't run again inside itself.
- tools.fetch needs an address.
- tools.fetch needs a full address, like https://example.com.
- tools.fetch only opens https addresses.
- tools.fetch can't send a “body” with {method}. Set “method”, for example to POST.
- This script can't reach {host}. Add it to the hosts in Behavior.
- The answer is larger than {number} MB.
- The server's answer can't be read.
- tools.shell needs a command.
- tools.shell can't run a command with a zero character. Pass text with “stdin”.
- The shell command failed with status {number}. The log has what it printed.
- The shell command printed more than {number} MB.
- The shell didn't start: {problem}

## Settings

The window title is the name of the tab.

### General

| Label | What it does |
|---|---|
| Startup: | — |
| Launch at login | — |
| Show feedback: | Where the pill appears |
| Top center | — |
| Near the text | — |
| Bottom center | — |
| Accessibility: | State of the permission |
| Reads and replaces the selection, and posts ⌘C/⌘V. | Note |
| Input Monitoring: | State of the permission |
| May be needed for the chooser's keyboard handling. | Note |
| Granted | — |
| Not granted | — |
| Open System Settings | Asks for the permission and opens its page |
| Configuration file: | Where the file is |
| Reveal in Finder | — |
| Open in Editor | Opens the file |
| Reload | Reads the file again |
| To share it, for example in dotfiles, move it to ~/.config/quick-transform/config.json (a symlink works) and relaunch. API keys and this Mac's state are never stored in it. | Note |

### Providers

| Label | What it does |
|---|---|
| OpenRouter key: | — |
| sk-or-… | Placeholder of the key field |
| Save to Keychain | Saves the key and checks it |
| Saved in the Keychain | Shows instead of the field when there is a key |
| Verify Key | Checks the key with OpenRouter |
| Remove Key | Deletes it from the Keychain |
| Text sent to OpenRouter leaves this Mac. The key is read from the Keychain only when a request is made. | Note |
| Key name: | After verifying |
| Credit remaining: | After verifying |
| Usage: | After verifying, for a key without a limit |
| Apple Intelligence: | — |
| Available | Or one of the reasons listed under the Transformation tab |
| Runs on this Mac. The context window is small, so long selections need an OpenRouter model. | Note |

### Behavior

| Label | What it does |
|---|---|
| Read the selection with: | — |
| Accessibility, then ⌘C | Asks Accessibility first, and copies if that gives nothing |
| Always ⌘C | Always copies |
| Replace the selection with: | — |
| Paste (⌘V, undoable) | Pastes |
| Accessibility write | Writes the text through Accessibility, and pastes if that fails |
| Copy timeout: | Longest wait for the app to copy, after ⌘C |
| Restore clipboard after paste: | How long after pasting your clipboard comes back |
| Wait for modifier keys: | Longest wait for you to let go of ⌃⌥⇧⌘ before the app presses ⌘C or ⌘V |
| {number} ms | — |
| Results: | — |
| Also save images to ~/Downloads/QuickTransform | — |
| Keep full text in the run log | Saves the selected text and the result too |
| For debugging. This one applies only to this Mac. | Note |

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
| AX write | Writes through Accessibility |
| Remove | Tooltip of the trash button |
| Restore the built-in default | Tooltip, for a built-in override that was changed |
| Add App… | Chooses an app |
| Add | Button in the file dialog |
| Show built-in overrides | Also lists the terminals that come with the app |
| Clipboard-only apps never get a paste: results go to the clipboard. Terminals are clipboard-only by default, because pasting can run commands. | Note |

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
| accessibility, copy, clipboard, selectAllCopy, nothing, drop | Captured with |
| appleOnDevice, openRouter | Provider |
| paste, axWrite, clipboard | Delivered by |
| replaced, copied, copiedFallback | Outcome |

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
