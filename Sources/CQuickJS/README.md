# QuickJS-ng 0.19.0

The JavaScript engine for scripts ([why](../../docs/adr/0001-quickjs-for-scripts.md)). `quickjs-amalgam.c` and `include/quickjs.h` are copied unchanged from `quickjs-amalgam.zip` in the [v0.19.0 release](https://github.com/quickjs-ng/quickjs/releases/tag/v0.19.0) (SHA-256 `755a7a2f1c432402e31d7b7e903be09ce30d73a3be6ed4c9f219e1c0621946c7`). `include/CQuickJS.h` is ours.

To update: replace those two files and `LICENSE` with the ones from the new release, change the version and checksum here, and run `swift test`. Watch the project's releases for security fixes.
