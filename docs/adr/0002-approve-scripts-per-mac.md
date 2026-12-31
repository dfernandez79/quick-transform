# Permissions travel with the command, approval stays on the Mac

config.json is meant to be shared, for example in public dotfiles, and the app reloads it when it changes. If the file alone could grant shell access, anyone who can change a shared copy could run code on the user's Mac. So the file only says which permissions a script asks for, and each Mac keeps its own approval in `LocalState`. It covers the exact script, permissions and hosts, and what the command does when nothing is selected.

## Considered options

- **Only in config.json.** Simplest, but a `git pull` could give a script the shell.
- **Only on the Mac.** Safe, but a shared command would arrive with everything off and no hint of what it needs.

## Consequences

- Any of these that changes outside the app must be approved again before the script runs.
- "When nothing is selected" is part of it because it can give the script the clipboard, without the clipboard permission.
- Editing in the app keeps an existing approval. It never creates one for a script that is waiting for approval, or a single keystroke would approve changes the user has not reviewed.
- The starter scripts are approved when the app creates config.json. They come with the app, and the approval uses the app's own copy, not the file. One of them, "Draw Diagram", asks for AI models and the shell. It starts disabled, so it does nothing until the user turns it on.
- This protects against a changed config file. It does not protect against software already running as the user, which could change the approvals too.
