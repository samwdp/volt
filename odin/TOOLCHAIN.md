# Odin toolchain (pinned)

The Odin rewrite (ADR 0011, 0012) builds with a single pinned compiler. Bump this file in the same commit as any code that needs a newer compiler.

| Item | Pin |
| --- | --- |
| Odin compiler | `dev-2026-11-nightly:9a69916` |
| Install path (Windows) | `C:\tools\odin\odin.exe` (override with `$env:ODIN`) |
| SDL3 bindings | Odin's bundled `vendor:sdl3` from the same install |
| SDL3 runtime | `vendor\sdl3\SDL3.dll` from the same install, copied next to built binaries |
| tree-sitter runtime | Vendored C source in `vendor/tree-sitter` (0.27.2, MIT), built to `build/tree-sitter.dll` by `build.ps1` with `gcc` (or ``) |
| Platform | Windows x64 first; macOS/Linux are post-flip |

Check the pin with `odin version`.

## Layout

- `volt/` — the executable (`package main`).
- `clients/` — protocol clients imported through the `clients:` collection.
  - `clients/jsonrpc` — shared JSON-RPC 2.0 envelopes and LSP Content-Length framing.
  - `clients/lsp_client` — Language Server Session, diagnostics, completion, and hover.
- `libs/` — Odin libraries, imported through the `libs:` collection (`-collection:libs=odin/libs`).
  - `libs/shell` — SDL3 window/renderer; turns SDL events into `libs/input` events.
  - `libs/input` — platform-neutral input events (text, key chords).
  - `libs/buffer` — gap-buffer text store with undo history.
  - `libs/model` — EditorModel: Window → Workspace → Pane → Buffer (Default Workspace at boot).
  - `libs/editor` — editor engine: owns the model, applies input to the focused Buffer.
  - `libs/treesitter` — FFI over the tree-sitter C runtime and grammar DLLs, loaded at run time with `dynlib`.
  - `libs/syntax` — highlight service: path → language id, capture spans → theme tokens, theme color resolution.
  - `libs/host` — loads the User Library (hard error on ABI version mismatch) and activates its packages into a command/hook/keybinding registry.
  - `libs/app` — shell + editor run loop shared by `volt` and Plays; boots through the User Library.
  - `libs/play` — Play API for driving the real editor on a hidden shell (ADR 0013).
- `user/` — the User Library, built as `user.dll` exporting a versioned C ABI (imported as the `user:` collection).
  - `user/sdk` — the Plugin SDK: ABI version, export symbols, and C-layout package/command/hook/keybinding types, plus optional `volt_user_languages` / `volt_user_themes` / `volt_user_snippets` exports (Snippet Definitions with `$N` Insert Points).
  - `user/lang` — treesitter/lang registrations (grammar name, highlight query, capture → `syntax.*` token map); themes live in `user/theme.odin`.
- `fixtures/user_wrong_abi/` — a User Library reporting a future ABI version, built as `user_wrong_abi.dll` for Plays.
- `plays/` — Play tests (`odin test`).

`volt` loads `user.dll` from its own directory by default; override with `--user-library <path>`.
- `build/` — build output (git-ignored).

## Build and run (from `odin/`)

```powershell
./build.ps1 build       # volt.exe + user.dll into build/
./build.ps1 run         # visible SDL hello shell; close the window to exit
./build.ps1 run-hidden  # one-frame hidden shell smoke test
./build.ps1 test        # library unit tests (libs/buffer)
./build.ps1 play        # run Plays against the hidden shell
```

## Tree-sitter grammars
 DLLs (`lib<name>.dll` exporting `tree_sitter_<lang>`) load from `VOLT_GRAMMAR_DIR`, else `%LOCALAPPDATA%\volt\grammars` — the same install the Rust editor uses. A missing runtime or grammar is not an error: the file still gets its language id, but highlighting stays inactive.
