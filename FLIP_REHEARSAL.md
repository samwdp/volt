# Flip rehearsal gate (#113)

Record for ADR 0012 / issue #113. Dark rewrite stays non-daily; this file proves MUST-path readiness on Windows without deleting Rust.

## Environment

| Field | Value |
| --- | --- |
| Host | Windows x64 |
| Tip | `e1d7286` (`feature/odinrewrite`, merge: Odin remaining MUST plugins #111) |
| Date | 2026-11-27 |
| Toolchain | Odin via `C:\tools\odin\odin.exe` (see `TOOLCHAIN.md`) |
| Project under rehearsal | `P:\volt\odin-113` (this Volt checkout — Rust oracle + `odin/` tree) |

## Local Play suite (MUST paths)

Command (from `odin/`):

```powershell
./build.ps1 play
```

Result:

- **75 / 75** Plays successful in **29.3s** (`ODIN_TEST_THREADS=1`)
- Random seed: `573723045996826`

Supporting smoke:

```powershell
./build.ps1 run-hidden
```

- User Library ABI v2 loaded, **21 packages**, **78 commands** active
- Hidden shell rendered one frame

### MUST bar → Play coverage

| MUST item | Proof |
| --- | --- |
| Windows SDL shell + Play open/close | `play_open_close`, `run-hidden` |
| Scratch / File Buffer edit + undo | `play_scratch_*`, `play_file_*` |
| Vim Normal / Insert / Visual | `play_vim_*`, `play_vim_keymap_comes_from_plugins` |
| User Library C ABI + chrome exports | `play_user_library_*`, `play_statusline_export`, `play_theme_export` |
| Builtin Plugins buffer + vim | `play_builtin_plugins_load`, `play_command_dispatch_drives_vim` |
| tree-sitter highlight + themes | `play_highlight_*` |
| LSP diagnostics / completion / hover | `play_lsp_diagnostics_completion_and_hover` |
| Picker Popup Minor Mode | `play_picker_*` |
| oil + workspace + Workspace Dock | `play_oil_*`, `play_workspace_*` |
| Process Registry + Command Stream | `play_command_stream` |
| git status / fringe | `play_git_status_fringe_after_save` |
| Terminal PTY in Popup | `play_terminal_popup_pty` |
| ACP Dock + ACP Subagent in parent | `play_acp_dock_and_subagent_in_parent_buffer` |
| Remaining MUST plugins (snippets, multicursor, compile, help, rainbow_parens, show_paren, undotree, pane) | `play_remaining_must_plugins_load_from_user_library`, `play_snippet_*`, `play_multicursor_*`, `play_*` in `plugin_surfaces_test.odin` |
| Workspace Close + Application Quit teardown | `play_workspace_close_*`, `play_application_quit_*`, `play_share_key_*` |

## Real-project flip rehearsal checklist

Rehearsal target: this Volt repository as a Project Workspace root (`P:\volt\odin-113`), exercised through the hidden real SDL shell via Plays (ADR 0013). Manual GUI dogfood is not required for this gate; Plays drive production paths.

- [x] Open / close shell without crash (`play_open_close`, `run-hidden`)
- [x] Edit Scratch Buffer; undo restores text
- [x] Open / save File Buffer under the project tree
- [x] Vim Normal → Insert → Visual → Normal on project text
- [x] User Library loads (21 packages / 78 commands); wrong ABI hard-fails
- [x] tree-sitter highlights a Rust file from the oracle tree
- [x] LSP session: diagnostics, completion, hover observables
- [x] Command picker open → navigate → select
- [x] oil lists directories; opens a Project Workspace
- [x] Workspace Dock cycles Project Workspaces; Default Workspace skipped
- [x] External Command streams into Command Stream Popup
- [x] git fringe updates after save in a Project Workspace File
- [x] Terminal PTY Popup accepts input / shows output
- [x] ACP Dock navigates sessions; ACP Subagent stays in parent Buffer
- [x] Snippet Mode + Insert Point tab walk; Multicursor Mode chords
- [x] help / compile / undotree / pane / rainbow_parens / show_paren surfaces reachable
- [x] Workspace Close kills only that Workspace’s Owned Processes; Application Quit empties Process Registry; Share Key dies with last tag
- [x] Rust oracle still present (`crates/`, `user/`, root `Cargo.toml`); no cutover deletion in this ticket

## Explicit non-goals (this ticket)

- Do **not** delete the Rust tree
- Do **not** flip daily-driver cutover / retire Rust (post-rehearsal human decision)
- Do **not** enable Play CI gating yet (post-flip per ADR 0013)
- Post-flip scope remains deferred: DAP, webview façade, remaining Builtin Plugins, macOS/Linux

## Verdict

MUST-path Play suite green on Windows against tip `e1d7286`. Flip rehearsal checklist complete for this Volt checkout. Rust tree retained as behavior oracle.
