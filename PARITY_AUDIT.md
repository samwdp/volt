# Open work (post-cutover)

Odin is the product tree at repo root (2026-12-03). Historical Rust→Odin pass notes live in git history before `0a70385`.

**Rewrite rule:** capability first, lean Odin seams. Skip awkward old patterns. Document intentional omissions below.

## Still open

| Pri | Gap | Notes |
| --- | --- | --- |
| P2 | `workspace.format` | Format-on-save / LSP format polish. |
| done | `workspace.clone` | URL → bare? → oil dest → streamed clone; bare runs fetch refspec then dashboard. |
| done | `workspace.create` | `+ Create New` oil → `git init` → open Project Workspace. |
| P2 | DAP config / recent / thread pickers | Commands + Ex wired; picker UIs still stubs. |
| P2 | LSP polish | Copilot opt-in ghost path; archive install recipes for ols/clangd/zls/lua-ls/marksman; completion snippet expand on accept. |
| P2 | Issues place / jump-refs stubs | Board MVP done. |
| P2 | Multi-csproj picker polish | `dotnet.open` / `dotnet.search` bound (`space n o` / `space n s`). |
| P2 | PDF page blit | Lean MVP: text stub + `pdf.open-external`. Optional pdftocairo or WebView2 `file:///`. |
| done | Ligatures | `[ui] ligatures` → HB-shaped ASCII atlas runs fitted to N×cell_w (kerning stays off; per-cell when off). |
| P2 | ACP Output rich render | Tool body/diff/spinner; thinner than full markdown/image blit. See `PARITY_GAPS_CURSOR_ACP.md`. |
| P2 | Terminal DECSCUSR / underline cursor | Insert→Bar only. |
| P2 | Inactive-pane cursor | Only focused Pane draws cursor. |
| P2 | Multicursor secondary wash | Done: match wash on every linked range + MULTICURSOR mode chip. |
| P2 | `libs/ui` migration (ADR 0015) | Done: picker, autocomplete, hover, toasts, plugin Buffer panel, scrollbar, carets, line/selection bands. Still raw `shell` draws: statusline, workspace/ACP docks, ACP view, popup chrome, gutter, FPS overlay. |

## Intentional omissions

| Item | Why |
| --- | --- |
| Browser dock / tabs / popup browser | Buffer-as-tab; use Panes + buffer picker. URLs: `space o b` / `space o n`. |
| `git.status-open-popup` | Status stays in Pane (room for sections); Popup holds pickers/streams. |
| `interactive.*` | ACP + calculator cover it. |
| ACP footer as navigable section | Status chrome only (user decision 2026-12-02). |
| Markdown table 1-wide columns | Rust padded body cells to 1 but delimiters to 3, misaligning narrow columns; Odin pads every column to at least 3 (`libs/markdown/table.odin`). |
| ACP `ctrl+s` override | Would shadow save. ACP `ctrl+tab` is a plain Workspace binding to `acp.section.next`; calculator's `Plugin_Buffer` binding wins inside its Buffers. |

## Self-contained plugins (SDK ABI 4)

The calculator is the reference self-contained plugin: evaluator (`user/calculator/`), commands, keys and completion items all compile into the User Library; the host has no calculator code. Seams it uses, generic for any package:

| Seam | What |
| --- | --- |
| `Action_Kind.Native` + `Host_Api` | Command runs User Library code; host table: log, focused Buffer name, read / write / focus Buffers by name, Buffer panel. `libs/editor/plugin_api.odin`. |
| Plugin-owned Buffers | `set_buffer_text` creates Scratch Buffers tagged `Buffer.plugin`; only the owner may rewrite them or set `panel_title` / `panel_text`. |
| `Keymap_Scope.Plugin_Buffer` | Binding applies only while a Buffer the declaring package owns is focused; beats Workspace, else falls through. Replaces the old image/calculator ctrl+c ctrl+c cross-dispatch. |
| `Completion_Source` | Package items for a named Buffer: exclusive autocomplete (no LSP) + hover docs (`Autocomplete_Provider.Plugin`, `Hover_Provider_Id.Plugin`). |

## Cursor / ACP detail

Open ACP/cursor GAPs: **003, 004, 005, 006, 021, 022** — see `PARITY_GAPS_CURSOR_ACP.md`.
