# Permissions travel with the command, approval stays on the Mac

config.json is meant to be shared, for example in public dotfiles, and the app reloads it when it changes. If the file alone could grant shell access, anyone who can change a shared copy could run code on the user's Mac. So the file only says which permissions a script asks for, and each Mac keeps its own approval of the exact script and permissions in `LocalState`.

## Considered options

- **Only in config.json.** Simplest, but a `git pull` could give a script the shell.
- **Only on the Mac.** Safe, but a shared command would arrive with everything off and no hint of what it needs.

## Consequences

- A script or permission that changes outside the app must be approved again before it runs.
- Editing in the app keeps an existing approval. It never creates one for a script that is waiting for approval, or a single keystroke would approve changes the user has not reviewed.
- This protects against a changed config file. It does not protect against software already running as the user, which could change the approvals too.
