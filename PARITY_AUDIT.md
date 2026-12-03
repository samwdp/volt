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
| P2 | Multicursor secondary wash | Outline/bar only; match wash may stay intentional. |

## Intentional omissions

| Item | Why |
| --- | --- |
| Browser dock / tabs / popup browser | Buffer-as-tab; use Panes + buffer picker. URLs: `space o b` / `space o n`. |
| `git.status-open-popup` | Status stays in Pane (room for sections); Popup holds pickers/streams. |
| `interactive.*` | ACP + calculator cover it. |
| ACP footer as navigable section | Status chrome only (user decision 2026-12-02). |
| ACP `ctrl+s` / `ctrl+tab` overrides | Would shadow save and calculator pane switch. |

## Cursor / ACP detail

Open ACP/cursor GAPs: **003, 004, 005, 006, 021, 022** — see `PARITY_GAPS_CURSOR_ACP.md`.
