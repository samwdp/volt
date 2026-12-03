> [!WARNING]
> Volt is in early development and issues are to be expected. Please feel free to report bugs and issues in the Issues section.

![volt](./assets/banner.png)

<p align="center">
  <a href="https://github.com/samwdp/volt/releases"><img alt="Latest Release" src="https://img.shields.io/github/v/release/samwdp/volt?style=flat-square&color=blue" /></a>
  <a href="https://github.com/samwdp/volt/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/samwdp/volt?style=flat-square" /></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Linux-brightgreen?style=flat-square" />
  <img alt="License" src="https://img.shields.io/github/license/samwdp/volt?style=flat-square" />
  <a href="https://github.com/samwdp/volt/actions"><img alt="Build" src="https://img.shields.io/github/actions/workflow/status/samwdp/volt/ci.yml?style=flat-square&label=build" /></a>
  <a href="https://github.com/samwdp/volt/actions"><img alt="Build" src="https://img.shields.io/github/actions/workflow/status/samwdp/volt/release.yml?style=flat-square&label=release" /></a>
</p>

---

`volt` is a greenfield native text editor built in Odin. The direction is an Emacs-inspired, 4coder-style editor with an Odin core, a compiled `user` extension library (versioned C ABI), and native SDL3 rendering.

---

## Workspace layout

- `volt/` — process entry point (`package main`)
- `libs/` — editor libraries via the `libs:` collection (`app`, `model`, `editor`, `buffer`, `shell`, `host`, `syntax`, `treesitter`, …)
- `clients/` — protocol clients via the `clients:` collection (`jsonrpc`, `lsp_client`, `dap_client`, `acp_client`)
- `user/` — compiled User Library and Builtin Plugins (`user/sdk` is the Plugin SDK)
- `plays/` — Play harness tests that drive the real editor on a hidden shell
- `themes/`, `config/`, `snippets/`, `assets/` — shipped data staged into `build/`
- `vendor/` — vendored C (tree-sitter) and related deps
- `docs/` — VitePress documentation site (submodule)

See `TOOLCHAIN.md` for the pinned compiler, OLS, and deeper layout notes.

## Developer commands

Windows (PowerShell):

```powershell
./build.ps1 build        # volt.exe + user.dll into build/
./build.ps1 run          # build and launch
./build.ps1 run-hidden   # one-frame hidden SDL smoke
./build.ps1 play         # full Play suite
```

Unix:

```bash
./build.sh build
./build.sh run
./build.sh run-hidden
./build.sh play
```

Override the compiler with `$env:ODIN` / `ODIN` (default on Windows: `C:\tools\odin\odin.exe`).

### Release-style out dir

```powershell
./build.ps1 build c:/tools/volt/release
```

The staged tree includes `volt` / `volt.exe`, the User Library, SDL/tree-sitter runtime libs, plus `config/`, `themes/`, `assets/`, `snippets/`, and an editable `user/` source tree for hot reload (`workspace.compile` / `workspace.reload-user-library`).

## Linux native dependencies

SDL3 / GTK / WebKit packages matching CI. If `pkg-config` fails for GTK or WebKit:

```bash
sudo apt-get install -y build-essential pkg-config \
  libsdl3-dev libsdl3-ttf-dev libsdl3-image-dev \
  libgtk-3-dev libwebkit2gtk-4.1-dev \
  libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev \
  libgl1-mesa-dev libasound2-dev
```

## Current status

Odin is the product tree. The editor covers the Window → Workspace → Pane/Popup → Buffer model, Vim-shaped editing, User Library plugins, tree-sitter highlight and themes, LSP/DAP/ACP clients, pickers, oil/workspace flows, terminal PTY, git status, and the Play harness.

## License

See [LICENSE](./LICENSE).
