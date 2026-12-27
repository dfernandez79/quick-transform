# The OpenAI base URL stays on the Mac

The OpenAI provider can send requests to any compatible server. config.json is meant to be shared and is reloaded when it changes, so if the address were in it, anyone who can change a shared copy could send the user's selected text, and their key, to a server of their own. So config.json only says that a command uses `openAI` and which model. The base URL is in `LocalState`, and the Keychain has one key for each base URL.

## Considered options

- **In config.json, for each command or for all.** A shared command would work at once on another Mac, but a `git pull` could redirect the user's text in silence.
- **In config.json, approved on each Mac, as scripts are.** Safe, but it adds a second kind of approval for a setting that is seldom changed.

## Consequences

- A new Mac needs its base URL set in Settings, even with the same config.json.
- All OpenAI commands use the same server.
- Changing the base URL never sends the old server's key to the new one, and changing it back finds the old key. For the same reason, a redirect to another server is not followed.
