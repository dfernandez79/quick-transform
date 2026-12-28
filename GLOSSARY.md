# Commands and transformations

What a user sets up in Quick Transform, and what a command may do when it runs.

## Concepts

**Command**: A named transformation with its shortcut and behavior. It is what
the user runs. _Avoid_: Shortcut (that is only the keys), action

**Transformation**: How a command turns its input into a result: a prompt or a
script. _Avoid_: Action, provider

**Prompt**: A transformation written as text for an AI model, with placeholders.
_Avoid_: Template, instructions

**Script**: A transformation written in JavaScript. _Avoid_: Shell command,
plugin

**Provider**: What runs the AI model a prompt or a script asks for: Apple
Intelligence, OpenRouter or OpenAI. _Avoid_: Service, engine

**Base URL**: The address the OpenAI provider sends requests to: OpenAI's own, or
a compatible server's. It belongs to one Mac, so it never travels with a command.
_Avoid_: Host (that is what a script may reach), endpoint

**Key**: The secret a provider asks for. It belongs to one Mac and to one base
URL, so a server never gets another server's key. _Avoid_: Token, password

**Selection**: The text a command works on, whether it was selected, dropped, or
taken from the clipboard.

**Context**: Information about where the selection came from, beyond the
selection itself: app, window title, page URL, clipboard, and the text around it.

**Tool**: Something outside itself that a script can use: AI models, other
commands, the network, or the shell. _Avoid_: Capability, API

**Permission**: A command's request to read one kind of context or use one tool.
It is part of the command, so it travels when the command is shared. _Avoid_:
Capability, approval

**Access**: What macOS lets Quick Transform do in another app: read the selection
and write the result. The user gives it for all apps or for chosen ones. _Avoid_:
Permission

**Approval**: The user's consent, on one Mac, for a script to run with its
permissions and its "When nothing is selected" setting. It never travels with the command. _Avoid_: Permission, trust

**Result**: What a transformation produces: text, or content in one or more
formats, such as an image. _Avoid_: Output (that is where the result goes)

**Format**: One version of a result, with its type, such as SVG or PNG. A result
can offer the same content in several.

## Relationships

- **Command → Transformation**: A command has exactly one.
- **Script → Permission**: A script has only the permissions its command asks for.
- **Approval → Script**: An approval covers one script, its permissions, and what it
  gets when nothing is selected. If any changes outside the app, a new approval is
  needed.
- **Script → Command**: A script can run other commands. A script run this way keeps its own
  permissions and needs its own approval.
