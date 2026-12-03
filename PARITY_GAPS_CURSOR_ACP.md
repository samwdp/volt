# Cursor and ACP gaps

Rescan: **2026-12-02**. Open rows only need work; done/wontfix kept for acceptance.

Paths: `libs/app/`, `libs/editor/`, `libs/pty/`, `user/acp.odin`, `assets/`.

## Status

| GAP | Topic | Status | Notes |
|---|---|---|---|
| 001 | Text caret Normal/Insert shape | **done** | `caret_shape` / `draw_caret_shape` in `libs/app/app.odin` |
| 002 | ACP input caret mode shape | **done** | Shared caret draw; empty/Normal clamp in `acp_view.odin` |
| 003 | Terminal cursor shape | **partial** | Insert→Bar; no DECSCUSR / Underline in `libs/pty` |
| 004 | Multicursor secondary look | **partial** | Outline Normal, bar Insert; no match wash (may stay intentional) |
| 005 | Inactive-pane cursor | **open** | Only focused Pane draws cursor |
| 006 | Cursor theme / roundness | **partial** | Extra tokens + default roundness 3 — intentional drift |
| 007 | ACP section focus | **done** | Plan/Output/Input in `acp_sections.odin` (footer is chrome) |
| 008 | Section nav + Esc→Output | **done** | ctrl+n/p, Esc flow; plays in `acp_sections_test` / `acp_integration_test` |
| 009 | Output scroll / tail-follow | **done** | `scroll_px` / `detached` / paused title |
| 010 | Output cursor / select / yank | **done** | Read-row draw + yank plays |
| 011 | Plan scroll (cap 8) | **done** | Cap kept; scroll when focused |
| 012 | Footer as rich focusable section | **wontfix** | Status strip + logo only; not navigable (user decision 2026-12-02) |
| 013 | Output titles + paused | **done** | Connection titles + `· paused` |
| 014 | Input grow / scroll caret | **done** | Max 10 rows; caret stays in panel |
| 015 | Mode / model / slash | **done** | Commands + keys in `user/acp.odin` |
| 016 | Mouse ACP + dock | **done** | Dock + section click/drag/wheel |
| 017 | Dock not auto-open | **done** | Toggle/focus only |
| 018 | Dock SVG logos | **done** | Image load + dock draw |
| 019 | Dock card content | **done** | Name/client/status + separators |
| 020 | Footer client logo | **done** | Drawn in footer strip |
| 021 | `pi` client catalog | **partial** | In catalog + `global.toml`; needs `pi` on PATH |
| 022 | Rich Output render | **partial** | Tool body/diff/spinner; markdown/image blit still thin |

Still open: **003, 004, 005, 006, 021, 022**.
