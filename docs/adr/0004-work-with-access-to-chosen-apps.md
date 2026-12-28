# Work with access to only the apps the user chooses

macOS 27.3 split the Accessibility permission. An app can get access to every app, after five warnings about things Quick Transform doesn't do, or only to the apps the user picks. No option covers only reading and replacing a selection. We support both and recommend picking apps: it asks for less, and the user isn't told to accept a warning that sounds like malware.

## Considered options

- **Require access to every app.** Nothing would change in the code, but new users would have to accept the long warning.
- **Use more when it's there**, such as the old event tap for the chooser. The chooser would behave differently depending on a system setting, and the version new users get would be the one we use least.

## Consequences

- The app can't use anything that needs access to every app: no event taps, and no keys posted system-wide (design §5.1, §6.2).
- While the chooser is open, other keys go to the target app and don't close it.
- The first run in each new app stops until the user allows that app.
- Building needs the macOS 27.3 SDK.
