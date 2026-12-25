# Run scripts with QuickJS-ng, inside the app

Scripts need a JavaScript engine. We vendor QuickJS-ng instead of using Apple's JavaScriptCore, and run it in the app's own process. The main reasons are that it loads real modules and can always stop a script.

## Considered options

Measured on a Mac with small test programs (December 2026, QuickJS-ng 0.19.0):

| | JavaScriptCore | QuickJS-ng |
|---|---|---|
| `export default` | Syntax error. The code would have to be rewritten. | Works |
| Stopping an endless loop | The function is exported but is not in the public headers | Interrupt handler; stopped at the 500 ms limit |
| Memory limit | None in the public headers | Built in |
| First run | about 5 ms, 2.7 MB | about 1 ms, 0.2 MB |
| `Intl` | Yes | No |
| App size | Nothing | about 0.7 MB |

A separate helper process would keep an engine bug away from the app's Accessibility access. We rejected it for now: it needs a second signed program and a message for every tool call, every script that runs was approved by the user, and a script with the shell can already do more than such a bug would allow.

## Consequences

- We update the engine ourselves, including for security fixes.
- There is no locale-aware formatting. `fetch` and `console` are not part of the engine, so the app provides them.
- Moving to a helper process later must not change what scripts see, so tools only exchange plain values with the engine.
