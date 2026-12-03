# Odin toolchain (pinned)

Volt builds with a single pinned Odin compiler. Bump this file in the same commit as any code that needs a newer compiler.

| Item | Pin |
| --- | --- |
| Odin compiler | `dev-2026-11-nightly:9a69916` |
| Install path (Windows) | `C:\tools\odin\odin.exe` (override with `$env:ODIN`) |
| SDL3 bindings | Odin's bundled `vendor:sdl3` from the same install |
| SDL3 runtime | `vendor\sdl3\SDL3.dll` from the same install, copied next to built binaries |
| tree-sitter runtime | Vendored C source in `vendor/tree-sitter` (0.27.2, MIT), built to `build/tree-sitter.dll` by `build.ps1` with `gcc` |
| WebView2 runtime | Not built: Browser Buffers use the installed Evergreen WebView2 runtime (ships with Windows 11) over COM from `libs/webview`. A `WebView2Loader.dll` next to `volt.exe` is used when present. Without a runtime, or with `VOLT_WEBVIEW=0`, Browser Buffers stay text-only. Profile data lives in `<state dir>\webview2`. |
| Platform | Windows x64 first; macOS/Linux also built in CI |

Check the pin with `odin version`.

## Language server (OLS) and formatting

OLS configs live at the repo root:

| File | Role |
| --- | --- |
| `ols.json` | Collections (`clients`, `libs`, `user`), checker profiles, `odin_command` |
| `odinfmt.json` | `odinfmt` style (tabs, width 100, LF) |

Collections match `build.ps1` (`-collection:clients|libs|user`). Default profile checks `volt`, `libs`, `clients`, `user`, and `plays` with `-vet -strict-style`. Override the compiler with `$env:ODIN` in the shell; set `odin_command` in `ols.json` if OLS cannot find `odin` on `PATH`.

## Layout

- `volt/` — the executable (`package main`).
- `clients/` — protocol clients via the `clients:` collection (`jsonrpc`, `lsp_client`, `dap_client`, `acp_client`).
- `libs/` — editor libraries via the `libs:` collection (`app`, `model`, `editor`, `buffer`, `shell`, `host`, `syntax`, `treesitter`, `webview`, `play`, …).
- `user/` — User Library (`user.dll`) with versioned C ABI; `user/sdk` is the Plugin SDK; `user/lang` registers grammars/captures.
- `plays/` — Play harness tests (`odin test`) against a hidden shell.
- `themes/`, `config/`, `snippets/`, `assets/` — shipped data staged into `build/`.
- `fixtures/user_wrong_abi/` — wrong-ABI User Library for Plays.
- `build/` — build output (git-ignored).

`volt` loads `user.dll` from its own directory by default (after staging a copy under `volt-user-hot/` so rebuilds can overwrite the artifact). Override with `--user-library <path>` or `VOLT_USER_LIBRARY`.

Release layout in `build/` (from `./build.ps1 build`):

- `volt.exe`, `user.dll`, SDL/tree-sitter DLLs
- `config/`, `themes/`, `assets/`, `snippets/` (+ `grammars/` when present)
- `user/` — editable User Source Tree (`user/build.ps1` rebuilds `../user.dll`)

Open `build/user` as the Project Workspace (default when that folder exists), edit plugins, then `workspace.compile` / `Shift+F5` or `workspace.reload-user-library` to hot-reload without restart.

## Build and run

```powershell
./build.ps1 build       # volt.exe + user.dll + User Source Tree into build/
./build.ps1 run         # visible SDL shell; close the window to exit
./build.ps1 run-hidden  # one-frame hidden shell smoke test
./build.ps1 test        # library unit tests
./build.ps1 play        # run Plays against the hidden shell
```

Unix: `./build.sh` with the same task names.

## Tree-sitter grammars

Grammar DLLs (`lib<name>.dll` exporting `tree_sitter_<lang>`) load from `VOLT_GRAMMAR_DIR`, else `%LOCALAPPDATA%\volt\grammars` (or `$XDG_DATA_HOME/volt/grammars` / `~/.local/share/volt/grammars`). A missing runtime or grammar is not an error: the file still gets its language id, but highlighting stays inactive.
