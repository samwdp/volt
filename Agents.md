# Copilot instructions for `volt`

## Build, test, and lint

- Windows: `./build.ps1 build`, `./build.ps1 run`, `./build.ps1 run-hidden`, `./build.ps1 play`
- Unix: `./build.sh build`, `./build.sh run`, `./build.sh run-hidden`, `./build.sh play`
- Full Play suite is the primary validation gate: `./build.ps1 play` (or `./build.sh play`)
- Single Play: `odin test ./plays -out:./build/plays_one -collection:clients=./clients -collection:libs=./libs -collection:user=./user -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_NAMES=<play_name>`
- Before finishing a task, run `./build.ps1 run-hidden` (or `./build.sh run-hidden`) unless the user asks to skip runtime checks
- Pin and notes: `TOOLCHAIN.md`. Override compiler with `$env:ODIN` / `ODIN`
- OLS / format: root `ols.json` and `odinfmt.json`

## Architecture

- Odin tree at repo root. Entry: `volt/` (`package main`). Build scripts stage binaries under `build/`.
- Model shape: `Window -> Workspace -> Pane/Popup -> Buffer` (`libs/model`).
- `libs/app` owns the shell + editor run loop shared by `volt` and Plays.
- `libs/editor` applies input to the focused Buffer; `libs/buffer` is the gap-buffer text store.
- `libs/host` loads the User Library (hard error on ABI mismatch) and activates packages into command/hook/keybinding registries.
- `user/` is the compiled User Library (`user.dll` / `.so` / `.dylib`) exporting a versioned C ABI. `user/sdk` defines the Plugin SDK types.
- `clients/` holds protocol clients (`jsonrpc`, `lsp_client`, `dap_client`, `acp_client`) via the `clients:` collection.
- `libs/syntax` + `libs/treesitter` + `user/lang` drive highlight; themes live under `themes/` and `user/theme.odin`.
- `plays/` are Play harness tests that drive the real editor on a hidden shell (ADR 0013).
- Product language: root `CONTEXT.md`. Architecture decisions: `docs/adr/`.

## Repository conventions

- Keep user-facing behavior in `user/*.odin` when possible: Vim, picker, statusline, themes, languages, LSP/DAP defaults, workspace discovery.
- `user/user.odin` (packages export) is the source of compiled-in packages. Respect `auto_load` / activation rules already used by packages.
- Prefer package metadata + Actions over ad hoc shell wiring. If a package emits a hook or binds a command to a hook detail, the runtime/UI layer must subscribe or the feature does nothing.
- Keybindings are scoped and can be Vim-mode-specific. Match existing scope/mode usage before adding bindings.
- Workspace discovery roots live in `user/workspace.odin` (not hard-coded in `libs/`).
- Syntax and themes couple by token names: `user/lang/*.odin` maps captures to `syntax.*` tokens; theme files must define those tokens.
- Grammars install under the per-user Volt grammar directory (`%LOCALAPPDATA%\volt\grammars` on Windows, `$XDG_DATA_HOME/volt/grammars` or `~/.local/share/volt/grammars` elsewhere), or `VOLT_GRAMMAR_DIR`.
- Prefer lean Odin seams over cloning old patterns. Document intentional design choices in `PARITY_AUDIT.md` when relevant.

## caveman
You are in caveman mode. Use the caveman skill

## graphify

This project has a graphify knowledge graph at graphify-out/.

Rules:
- Before answering architecture or codebase questions, read graphify-out/GRAPH_REPORT.md for god nodes and community structure
- If graphify-out/wiki/index.md exists, navigate it instead of reading raw files
- For cross-module "how does X relate to Y" questions, prefer `graphify query "<question>"`, `graphify path "<A>" "<B>"`, or `graphify explain "<concept>"` over grep — these traverse the graph's EXTRACTED + INFERRED edges instead of scanning files
- After modifying code files in this session, run `graphify update .` to keep the graph current (AST-only, no API cost)

## Cursor Cloud specific instructions

These notes are for cloud agents on the pre-provisioned VM. They capture non-obvious runtime caveats.

### Toolchain / build
- Odin compiler required (see `TOOLCHAIN.md`). Set `ODIN` if not on `PATH`.
- Linux native libraries (GTK3, WebKit2GTK 4.1, SDL3/X11/mesa/audio) are required. Reinstall from `.github/workflows/ci.yml` if `pkg-config` errors reappear.

### Running the GUI (non-obvious)
- Volt is a native SDL3 desktop app, so it needs a display. Use VNC on `DISPLAY=:1`, or headless `Xvfb`.
- No GPU: export `LIBGL_ALWAYS_SOFTWARE=1` and a writable `XDG_RUNTIME_DIR` (e.g. `/tmp/xdg-runtime`, `chmod 700`).
- Browser buffers may need WebKitGTK on Linux; hidden smoke still wants a valid display.
- Run: `DISPLAY=:1 XDG_RUNTIME_DIR=/tmp/xdg-runtime LIBGL_ALWAYS_SOFTWARE=1 ./build.sh run`
- Hidden one-frame smoke: `./build.sh run-hidden`
- Plays: `./build.sh play`

## Agent skills

### Landing review

After a subagent lands feature/package work, run `.agents/skills/odinrewrite-review/SKILL.md` before marking `PARITY_AUDIT.md` done. Rewrite bar: Odin seams over lift-and-shift clones.

### Issue tracker

Issues live in GitHub Issues for `samwdp/volt` (via `gh`). See `docs/agents/issue-tracker.md`.

### Triage labels

Canonical role names used as-is (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: root `CONTEXT.md` + `docs/adr/`. See `docs/agents/domain.md`.

### Docs sync (subagent)

`docs/` is the `volt-docs` submodule (VitePress help site). After product changes that affect user-facing docs — new or changed user packages, plugins, themes, commands, technologies, or help-relevant behavior — **spawn a fresh subagent**. Do not update or commit docs inline on the main thread.

Subagent brief must include: what changed, Volt paths touched, issue numbers if any, and scope (`drift-only` default or `full`).

1. Read and follow `.agents/skills/update-volt-docs/SKILL.md`
2. Then read and follow `.agents/skills/commit-volt-docs/SKILL.md`

Portable Agent Skills layout (any provider that scans `.agents/skills/`): update + commit live in the Volt repo; page authoring skills live in `docs/.agents/skills/` (`create-volt-docs`, `refresh-volt-docs`).
