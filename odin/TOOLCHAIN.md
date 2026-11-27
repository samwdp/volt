# Odin toolchain (pinned)

The Odin rewrite (ADR 0011, 0012) builds with a single pinned compiler. Bump this file in the same commit as any code that needs a newer compiler.

| Item | Pin |
| --- | --- |
| Odin compiler | `dev-2026-11-nightly:9a69916` |
| Install path (Windows) | `C:\tools\odin\odin.exe` (override with `$env:ODIN`) |
| SDL3 bindings | Odin's bundled `vendor:sdl3` from the same install |
| SDL3 runtime | `vendor\sdl3\SDL3.dll` from the same install, copied next to built binaries |
| Platform | Windows x64 first; macOS/Linux are post-flip |

Check the pin with `odin version`.

## Layout

- `volt/` — the executable (`package main`).
- `libs/` — Odin libraries, imported through the `libs:` collection (`-collection:libs=odin/libs`).
  - `libs/shell` — SDL3 window/renderer that hosts the editor.
  - `libs/play` — Play API for driving the real editor on a hidden shell (ADR 0013).
- `user/` — the User Library, built as `user.dll` exporting a versioned C ABI.
- `plays/` — Play tests (`odin test`).
- `build/` — build output (git-ignored).

## Build and run (from `odin/`)

```powershell
./build.ps1 build       # volt.exe + user.dll into build/
./build.ps1 run         # visible SDL hello shell; close the window to exit
./build.ps1 run-hidden  # one-frame hidden shell smoke test
./build.ps1 play        # run Plays against the hidden shell
```
