# Rust vs Odin parity gaps: cursors and ACP

Original audit date: 2026-11-30 (audit only; nothing was implemented then).
**Rescan: 2026-12-02** — most ACP "missing" gaps below are now implemented in tree. Trust the rescan table; leave historical GAP bodies for acceptance criteria and Rust references.

Builds on `odin/PARITY_AUDIT.md` (2026-11-28, rescanned 2026-12-02). That file already covers multicursor edit mirroring, ACP transport and permission picker, Delete/PageUp/PageDown. Mode/model/slash pickers later landed (`user/acp.odin`, `libs/editor/acp_options.odin`). This file tracked cursor and ACP rendering/navigation; the GAP write-ups below are historical unless the rescan says still open.

Paths: Rust is `crates/editor-sdl/src/shell/...` (shortened to `shell/...`), `user/*.rs`, `crates/volt/assets`. Odin is `odin/libs/...`, `odin/user/...`, `odin/assets`.

## Rescan 2026-12-02

| GAP | Topic | Status now | Notes |
|---|---|---|---|
| 001 | Text caret Normal/Insert shape | **done** | `caret_shape` / `draw_caret_shape` in `libs/app/app.odin` |
| 002 | ACP input caret mode shape | **done** | Uses shared caret draw; empty/Normal clamp in `acp_view.odin` |
| 003 | Terminal cursor shape | **partial** | Insert→Bar; no DECSCUSR / Underline in `libs/pty` |
| 004 | Multicursor secondary look | **partial** | Outline Normal, bar Insert; no match wash (may stay intentional) |
| 005 | Inactive-pane cursor | **open** | Only focused Pane draws cursor |
| 006 | Cursor theme / roundness | **partial** | Extra tokens + default roundness 3 — intentional drift |
| 007 | ACP section focus | **done** | Plan/Output/Input in `acp_sections.odin` (footer is chrome) |
| 008 | Section nav + Esc→Output | **done** | ctrl+n/p, Esc flow, plays in `acp_sections_test` / `acp_integration_test` |
| 009 | Output scroll / tail-follow | **done** | `scroll_px` / `detached` / paused title |
| 010 | Output cursor / select / yank | **done** | Read-row draw + yank plays |
| 011 | Plan scroll (cap 8) | **done** | Cap kept; scroll when focused |
| 012 | Footer as rich focusable section | **wontfix** | Status strip + logo only; not navigable (user decision 2026-12-02) |
| 013 | Output titles + paused | **done** | Connection titles + `· paused` |
| 014 | Input grow / scroll caret | **done** | Max 10 rows; caret stays in panel |
| 015 | Mode / model / slash | **done** | Commands + keys in `user/acp.odin` |
| 016 | Mouse ACP + dock | **done** | Dock + section click/drag/wheel |
| 017 | Dock not auto-open | **done** | Toggle/focus only |
| 018 | Dock SVG logos | **done** | `shell/image.odin` + dock draw |
| 019 | Dock card content | **done** | Name/client/status + separators |
| 020 | Footer client logo | **done** | Drawn in footer strip |
| 021 | `pi` client catalog | **partial** | In catalog + `global.toml`; default script args empty |
| 022 | Rich Output render | **partial** | Tool body/diff/spinner; thinner than Rust markdown/image blit |

Still open work: 003, 004, 005, 006, 021, 022.

## Working tree caveat

Historical note from 2026-11-30: two fixes were already in the working tree then (caret shape; dock not auto-open). They are now treated as done in the rescan table. Line numbers in the GAP bodies below may have drifted.

## Constraints for implementors

- The user prefers the current Odin look, feel and keybinds for the ACP buffer. Do not restyle it to match Rust, and do not rebind keys Odin already uses (`ctrl+enter` send, `I` focus input, `]` / `[` / `z a` subagent, `ctrl+l` / `ctrl+h` dock focus, `j` / `k` in the dock).
- The Odin ACP view draws a Plan panel, an Output panel with chat bubbles, an Input panel and a footer strip (`odin/libs/app/acp_view.odin:24-151`). Keep this chrome. Add navigation, scrolling, selection and yank on top of it.
- Do not copy Rust code. Rust splits ACP into four separate pane structs plus a separate input field. Odin keeps one program-owned transcript followed by the typed input in a single text Buffer (`odin/libs/editor/acp.odin:119-145`, `odin/libs/editor/vim.odin:988-995`). Build the Odin feature on that model, or replace it with a cleaner one.
- Neither Rust nor Odin blinks the cursor. Do not add blink. (`rg -i blink` over the Rust shell and Odin libs finds nothing relevant.)
- Run the Odin test and play suites before and after. Several plays assert ACP dock behaviour.

---

## A. Cursors

### What Rust does (reference)

Rust draws one cursor, whose shape depends on the Vim input mode. This is the "two cursor styles" the user sees:

| Mode | Shape | Width | Glyph under it |
|---|---|---|---|
| Normal, Visual | Block | one cell (`cell_width.max(2)`) | Redrawn in `ui.background` colour (inverted) |
| Insert, Replace | Bar (vertical line) | `(cell_width / 4).max(2)` px | Left alone |

- Colour: `ui.cursor` (default `rgb(110,170,255)`). There are no separate insert and normal tokens.
- Corner radius: option `OPTION_CURSOR_ROUNDNESS`, clamped 0..16, default 2.
- Height: full line height.
- No blink.
- Shape selection: `shell/render/buffer_text.rs:590-594`. Rect: `:595-607`. Inverted glyph overlay: `:917-931`. Drawn last, over the text: `:1030-1038`.
- Colour and roundness: `:190`, `:200-203`.

### GAP-001: Text-buffer caret does not change shape between Normal and Insert
- Area: cursor
- Severity: partial (landed, uncommitted)
- Rust: `shell/render/buffer_text.rs:590-607` and `:917-931`. Normal/Visual is a full-cell block with an inverted glyph. Insert/Replace is a bar of `max(cell/4, 2)` px with the glyph left alone.
- Odin: `odin/libs/app/app.odin:945-991`, working tree. `caret_shape` returns `.Bar` only for `Mode.Insert` and `.Block` otherwise. `draw_caret_shape` draws the bar width and skips the glyph overlay for `.Bar`. Replace is `Insert` plus `vim.replace_mode` (`odin/libs/editor/vim.odin:116`), so it gets the bar like Rust. Before this change `draw_caret` was always a full-cell block (the user's report).
- Behavior gap: The primary caret now has two shapes. The code is uncommitted, so it is unverified. No play asserts the shape. Odin adds `ui.cursor.insert` and `ui.cursor.normal` theme tokens that Rust does not have (see GAP-006). Visual mode is `.Block`, which matches Rust.
- Acceptance:
  - [ ] Normal and Visual draw a full-cell block with the glyph inverted.
  - [ ] Insert and Replace draw a bar of `max(cell/4, 2)` px with the glyph unchanged.
  - [ ] Wrapped and unwrapped paths both use `draw_caret` (`app.odin:752` and `:884`).
  - [ ] Add a play or unit test that checks the shape per mode. `libs/play` currently has no pixel assertions, so a pure helper test of `caret_shape` and `caret_bar_width` is enough.
  - [ ] Commit the working-tree change.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Do not add blink.

### GAP-002: ACP input caret ignores the Vim mode
- Area: cursor
- Severity: visual
- Rust: `shell/render/plugin.rs:530-560` (input panel) and `shell/render/buffer_text.rs:1170-1215`. In Insert/Replace the caret is a bar. In Normal/Visual it is a block over the character, clamped to the last character (`cursor_char.min(char_count - 1)`), with the glyph drawn in `base_background`. In Normal mode with empty input no caret is drawn (`if char_count > 0`). The colour is `ui.cursor`.
- Odin: `odin/libs/app/acp_view.odin:360-390` (`draw_acp_input_caret`) always fills a full-cell block (`:389`). It redraws the glyph in the panel colour (`:390`). It draws a space block at end of input in every mode. The colour is `accent`, which is `ui.acp-dock.accent` and falls back to `ui.cursor` (`:43`, called at `:139`). It bypasses `caret_shape` and `caret_color`.
- Behavior gap: When typing a prompt in Insert mode, the ACP input shows a wide block instead of a bar. This is the most visible instance of the one-cursor-style complaint, because the ACP input is where the user types most. In Normal mode Odin shows a block past the last character; Rust sits on the last character.
- Acceptance:
  - [ ] `draw_acp_input_caret` uses `caret_shape(a)` and `caret_color(a, shape)`, or an equivalent helper.
  - [ ] Insert gives a bar; the glyph is not recoloured.
  - [ ] Normal and Visual give a block with the glyph inverted.
  - [ ] In Normal and Visual the caret clamps to the last input character. Decide the empty-input behaviour and document it (Rust draws nothing).
  - [ ] The caret stays inside the input box when the input is scrolled (see GAP-014).
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the panel chrome and the `ctrl+enter` send flow.

### GAP-003: Terminal cursor shape is always a block
- Area: cursor
- Severity: visual
- Rust: `shell/terminal.rs:879-925`. In Insert/Replace the live terminal cursor is drawn with the shape the terminal program requested (`TerminalCursorSnapshot` shape, resolved by `terminal_cursor_shape_for_input_mode`). In Normal/Visual, or when the pane is inactive, the buffer cursor is drawn as a Block. Beam is the fallback for Insert (`:896-903`).
- Odin: `odin/libs/app/app.odin:389-405`. It always calls `draw_caret_shape(..., .Block, cursor_color)`. In Insert it uses the pty cursor position (`pty.cursor(g)`); otherwise the vi viewport cursor.
- Behavior gap: A terminal in Insert mode shows a block instead of the beam or underline the program asked for. Rust shows the requested shape. The Normal-mode block matches.
- Acceptance:
  - [ ] In Insert, the terminal cursor shape follows the pty cursor style if `libs/pty` exposes it (DECSCUSR), else Bar.
  - [ ] Normal and Visual stay Block.
  - [ ] `Caret_Shape` may need an `Underline` variant. Keep it private to `libs/app`.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-004: Multicursor secondary cursors look different from Rust
- Area: cursor
- Severity: partial
- Rust: `shell/render/buffer_text.rs:968-983` collects one rect per secondary point, with the same mode-dependent `cursor_width` as the primary. `:1030-1032` fills them with `ui.cursor` and the same rounding. `:751-770` also draws a selection wash for each secondary match range (`blend_color(selection, cursor, 0.25)`).
- Odin: `odin/libs/app/panes.odin:256-286`, working tree. In Normal/Visual it draws a 1px outline of a full cell. In Insert it draws a rounded bar of `caret_bar_width`. It does not draw per-match selection washes. `draw_secondary_carets` runs from `draw_workspace` (`panes.odin:142`).
- Behavior gap: In Insert both match (bar). In Normal/Visual Odin outlines the cell and Rust fills it. Rust fills the cell after the text is drawn and has no glyph overlay for secondary cursors, so the character under a secondary block is hidden. The Odin outline keeps the character readable, which is arguably better. The per-match selection wash is missing.
- Acceptance:
  - [ ] Decide whether the outline stays. Recommendation: keep it, because it is more readable, and record the decision in `PARITY_AUDIT.md`.
  - [ ] Secondary cursors follow the same Insert bar shape as the primary. Already true in the working tree.
  - [ ] Optional: draw a selection wash over each linked match range.
  - [ ] Secondary cursors must be clipped to the Pane. `cell_origin` visibility already does this.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Do not hide glyphs under secondary cursors.

### GAP-005: Cursor is not drawn in inactive Panes
- Area: cursor
- Severity: visual
- Rust: `shell/render/buffer_text.rs:587-607`. `primary_cursor_rect` is not gated by `active`. Only the multicursor points are (`:548`). Inactive Panes therefore keep a cursor. Verify this at runtime before implementing.
- Odin: `odin/libs/app/panes.odin:88-93` (`pane_cursor` returns `ok = false` unless `drawing_focused_pane`).
- Behavior gap: With a split, Rust shows where the cursor sits in the unfocused Pane. Odin shows none, so there is no marker for the position the Pane will resume at.
- Acceptance:
  - [ ] Confirm the Rust behaviour with a split-pane run.
  - [ ] If confirmed, draw an inactive-Pane cursor. A dimmed or outlined block would keep the focused Pane's cursor distinct, which is better than Rust's identical shape.
  - [ ] The inactive Pane's cursor position comes from per-Pane view state, not from the global cursor.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-006: Cursor theme tokens and default roundness differ
- Area: cursor
- Severity: visual
- Rust: `shell/render/buffer_text.rs:190` uses `ui.cursor` only. Roundness defaults to 2 (`:200-203`) and is clamped 0..16.
- Odin: `odin/libs/app/app.odin:959-966` adds `ui.cursor.insert` and `ui.cursor.normal`, falling back to `ui.cursor`. `odin/libs/settings/settings.odin:73` defaults `cursor_roundness` to 3. `settings.odin:377-378` accepts 0..32. `odin/user/chrome.odin:23` and the `themes/*.toml` files only define `ui.cursor`.
- Behavior gap: This is a superset, not a regression. The extra tokens are undocumented and no theme sets them. The default roundness is one pixel larger than Rust.
- Acceptance:
  - [ ] Document `ui.cursor.insert` and `ui.cursor.normal` in the theme docs, or drop them.
  - [ ] Decide whether the default roundness of 3 is intentional. If it is, leave it.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

---

## B. ACP buffer sections, navigation and output

### What Rust does (reference)

The Rust ACP buffer has four sections, called panes in the code: **Plan**, **Output**, **Input**, **Footer** (`shell/buffer_types.rs:79-84`).

- **Active section:** `AcpBufferState.active_pane`. The default is `Output` (`shell/buffer_types.rs:503`).
- **Cycle sections:** Ctrl+Tab runs `acp.switch-pane` (`user/acp.rs:147-152`, binding `:237`, scope Workspace). The order is Plan → Output → Input → Footer → Plan (`shell/shell_buffer_acp.rs:23-33`). The handler `acp_switch_pane` (`shell/acp/input.rs:1113-1133`) sets the Vim target to `Input` when the Input section is active, otherwise to `Buffer`. It forces Normal mode when the section is read-only.
- **Read-only sections:** Plan, Output and Footer (`shell/shell_buffer_acp.rs:108-113`). Only Input is editable.
- **Focus input:** `I` in Normal mode runs `acp.focus-input` (`user/acp.rs:157-162`, `:250`). It focuses the Input section and enters Insert.
- **Esc, Esc:** From Insert, the first Esc gives Normal mode on the Input target. The second Esc gives the Buffer target, so `h`, `j`, `k`, `l` and `v` act on the Output section and the input text is untouched. See test `shell/tests/vim.rs:470-565`.
- **Chrome per section:** a rounded panel with a header band and a title (`shell/render/plugin.rs:924-1000`).
  - The active section gets `ui.statusline.active` as its border colour (`:740`, `:960-964`).
  - Section layout is computed in `shell/render/plugin.rs:601-698`: Plan, Output, Input, Footer from top to bottom with an 8px gap.
  - Plan is capped at 10 rows (`:631-632`).
  - Input grows to `MAX_VISIBLE_INPUT_TEXT_ROWS = 10` (`shell/render/layout.rs:10`).
- **Output behaviour:**
  - It scrolls with `scroll_visual_row` and tracks the tail via `should_follow_output`.
  - Its header reads `Output · live`, `Output · paused` or `Output · N` (`shell/acp_view.rs:533-556`).
  - Navigation is by visual (wrapped) row (`shell/vim_operators.rs:647-667`).
- **Subagents:** `]` and `[` select the next and previous subagent region, and `za` toggles its fold (`user/acp.rs:251-261`). Odin already has these.

### GAP-007: ACP buffer has no internal sections or section focus
- Area: acp
- Severity: missing
- Rust: `shell/buffer_types.rs:79-84` (`AcpPane` enum), `:503` (default `Output`), `shell/shell_buffer_acp.rs:23-90`, `shell/render/plugin.rs:741-846` (each section is drawn with its own active flag, selection and yank flash).
- Odin: MISSING. `odin/libs/app/acp_view.odin:24-151` draws the Plan, Output, Input and footer panels as visual chrome only. `odin/libs/editor/acp.odin:119-145` stores a single Buffer that is the transcript followed by the typed input, with `transcript_len` as the boundary. There is no per-section state: no active section, no per-section cursor or scroll, no per-section read-only flag.
- Behavior gap: The user cannot move focus between Plan and Output, so there is no way to read earlier Output or the Plan with the cursor. The only editable region is the input, via `I`. The panels look like sections but behave as one text Buffer.
- Acceptance:
  - [ ] Each ACP section (Plan, Output, Input, Footer) has focus state, a cursor and a scroll offset.
  - [ ] Default focus is Output, as in Rust. The user may prefer Input. Confirm before changing.
  - [ ] Plan, Output and Footer are read-only. Edits are rejected there.
  - [ ] The focused section is marked in the chrome, for example with an accent border or header. Reuse the existing `draw_acp_section_frame` (`acp_view.odin:153-185`) with a focused variant. Do not change its normal look.
  - [ ] The single-Buffer model may be kept, but the cursor must be mapped to a section by offset range (Plan, Output, Input). If it is kept, `insert_edit_floor` (`odin/libs/editor/vim.odin:988-995`) must keep protecting the transcript.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the Odin chat-bubble look.

### GAP-008: No section navigation keybinds or Esc-Esc flow
- Area: acp
- Severity: missing
- Rust: `user/acp.rs:147-152` and `:237` (Ctrl+Tab `acp.switch-pane`). `shell/acp/input.rs:1113-1133`. The Esc-Esc flow is tested at `shell/tests/vim.rs:470-565`. `shell/tests/acp_protocol.rs:433-461` covers the switch.
- Odin: MISSING. `odin/user/acp.odin:25-35` has no section-cycle command. `I` is wired in `odin/libs/editor/vim.odin:696-700` and runs `acp_focus_input` (`odin/libs/editor/acp.odin:668-675`), which puts the cursor at the end of the Buffer. `PARITY_AUDIT.md:190` notes Rust's `ctrl+tab` was left out on purpose.
- Behavior gap: There is no way to leave the input and move through the Output or Plan. Rust gives Ctrl+Tab to cycle and Esc, Esc to return to Output.
- Acceptance:
  - [ ] Add an `acp.switch-section` (or similarly named) command that cycles Plan, Output, Input, Footer. Pick a chord that does not clash with Odin's `ctrl+tab` pane switching or the calculator. Record the choice.
  - [ ] Add `acp.focus-output` (or equivalent), and an Esc flow: Esc leaves Insert in Input. A second Esc, or a dedicated key, moves focus to Output. Check it does not shadow the existing Esc binding that leaves the ACP dock (`user/acp.odin:29`, which is in the `Acp_Dock` scope only).
  - [ ] `I` still focuses the input and enters Insert.
  - [ ] Existing keys are unchanged: `ctrl+enter`, `]`, `[`, `z a`, `ctrl+l`, `ctrl+h`.
  - [ ] Add a play that cycles through all four sections and checks which one is focused.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Do not rebind existing Odin keys; add new ones.

### GAP-009: Output panel has no scrolling and cuts off the newest messages
- Area: acp
- Severity: missing
- Rust: `shell/render/plugin.rs:999-1008` (rows drawn from `scroll_top`), `shell/buffer_types.rs:757-850` (`scroll_visual_row`, `should_follow_output`), `shell/acp_view.rs:533-556` (header shows `live`, `paused` or the item count).
- Odin: `odin/libs/app/acp_view.odin:187-246`. `draw_acp_chat_body` starts at the first item and stops at `if row_y + step > limit { break }` (`:199`). There is no scroll offset.
- Behavior gap: Once the transcript is taller than the Output panel, the oldest messages stay on screen and the newest are cut off. The user cannot see the agent's latest reply and cannot scroll back. This is a functional bug. It also blocks GAP-010.
- Acceptance:
  - [ ] Output follows the tail by default, so the newest content is visible while the agent streams.
  - [ ] Scrolling up (`ctrl+u`, `ctrl+b`, `k`, mouse wheel) pauses follow. Reaching the bottom or pressing `G` resumes it.
  - [ ] The Output header shows the paused state, as Rust does (`Output · paused`). The current Odin titles are covered by GAP-013.
  - [ ] Scrolling is by wrapped visual row, not by item.
  - [ ] Add a play that adds more than a panel of content and checks the last item is visible.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the bubble look.

### GAP-010: Output cursor, visual selection and highlight are not rendered
- Area: acp
- Severity: missing
- Rust: `shell/render/plugin.rs:995-1001` (the block cursor is shown when the section is active and the mode is not Insert or Replace) and `:1096-1126` (selection and yank-flash fills). `:1166-1200` draws the block cursor and the inverted glyph. The visual selection is computed from the section text without the visual prefix (test `shell/tests/vim.rs:183-205`).
- Odin: MISSING. `acp_view.odin:187-246` draws bubbles from `client.items`. It does not draw the Buffer cursor in the transcript, and `draw_acp_input_caret` returns early when `cursor < session.transcript_len` (`acp_view.odin:370-372`). No selection or yank flash is drawn anywhere in the ACP view.
- Behavior gap: In the ACP Buffer the Vim cursor can move through the hidden transcript text, but nothing shows where it is. A Visual selection there is invisible. The painted text (bubbles, wrapped, with Thought items skipped at `acp_view.odin:214-216`) does not map to the Buffer offsets.
- Acceptance:
  - [ ] The cursor is visible in the Output section when it is focused (block in Normal/Visual).
  - [ ] Visual selection (`v`, `V`) in Output is drawn over the painted text. Selection offsets map to the text the user sees, so that yank (see "Output yank: how it works in Rust" below) returns what is highlighted.
  - [ ] Wrapped bubbles select correctly across wrap points. Bubble padding and prefix characters are not selectable.
  - [ ] Yank flash is drawn for the yanked range, as in the main Buffer (`shell/render/frame.rs:100` shows where Rust fetches it).
  - [ ] Add a play with `v`, motion, `y`, then check the register contents.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the current bubble look.

### Output yank: how it works in Rust

This documents Priority A item 3. The implementation work is covered by GAP-009 and GAP-010.

1. Focus reaches the Output section either through Ctrl+Tab or through Esc, Esc from the input (GAP-008). The Vim target is then `Buffer`, not `Input`.
2. `h`, `j`, `k`, `l` move a cursor inside the Output section. The section is read-only, so edit keys do nothing. Vertical motion works on wrapped visual rows (`shell/vim_operators.rs:647-667`, test `shell/tests/vim.rs:209-277`).
3. `v` (or `V`) starts Visual mode. The anchor is stored as a point plus a character offset (`visual_anchor` and `visual_anchor_char_offset`).
4. The anchor is re-mapped when the Output re-renders during streaming, so a selection survives new output (`shell/vim_ex.rs:606-630`, called from `shell/acp/session.rs:38`, test `shell/tests/vim.rs:281`).
5. The selection is computed from the Output section text only. The rendered prefix (icons, spinner) is not part of it (`shell/tests/vim.rs:183-205`).
6. `y` runs the normal Vim yank operator (`apply_visual_operator(Yank)`). It stores the text in the register and the system clipboard. A yank flash is shown (`plugin.rs:1112-1126`).
7. The Input section has its own visual yank (test `shell/tests/vim.rs:402`).

### GAP-011: Plan panel is capped at 8 rows and cannot scroll
- Area: acp
- Severity: partial
- Rust: `shell/render/plugin.rs:631-632` caps Plan at 10 rows and `:655-661` shrinks it if space is short. The Plan section has its own scroll and cursor.
- Odin: `odin/libs/app/acp_view.odin:69-72` caps Plan at 8 rows and `:306-310` clips what does not fit. There is no scroll.
- Behavior gap: A long plan is cut off with no way to read the rest.
- Acceptance:
  - [ ] Plan can be scrolled when it is focused (GAP-007).
  - [ ] The row cap is intentional. Keep 8 if the user likes the layout.
  - [ ] An empty Plan stays collapsed, as now.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-012: Footer is a status label, not a section with session title and logo
- Area: acp
- Severity: wontfix (2026-12-02)
- Decision: Odin keeps the footer as **status chrome only** (logo + agent/mode/model line). It is **not** a navigable section — no focus, no cycle, no mouse hit. Better than Rust’s focusable footer pane for this UI.
- Rust: `shell/render/plugin.rs:849-920` draws the footer as a focusable text panel.
- Odin now: strip under Input in `acp_view.odin`; `Acp_Section` is Plan/Output/Input only.
- Acceptance:
  - [ ] The footer shows the session title if known, else the client label.
  - [ ] The client logo is drawn at its leading edge once GAP-020 lands.
  - [ ] The footer can take focus as a read-only section (GAP-007).
  - [ ] The cancel hint text matches the real binding.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the current compact look.

### GAP-013: Output and Input header titles differ
- Area: acp
- Severity: visual
- Rust: `shell/acp_view.rs:533-556` titles Output `Output · live` (a tool call is running), `Output · paused` (scrolled away from the tail), `Output · N` (item count) or `Output`.
- Odin: `odin/libs/app/acp_view.odin:408-420` titles it by connection state: `Output · connecting`, `Output · working`, `Output · failed`, `Output`. The Input title includes hint text (`:422-434`).
- Behavior gap: Both are valid. Odin conveys connection state; Rust conveys tool activity and follow state. The follow state needs a place once GAP-009 lands.
- Acceptance:
  - [ ] Keep the Odin titles. Append `· paused` when follow is off.
  - [ ] Do not remove the connection-state text.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-014: Input panel height is limited to 6 rows and does not scroll
- Area: acp
- Severity: partial
- Rust: `shell/render/layout.rs:10` (`MAX_VISIBLE_INPUT_TEXT_ROWS = 10`). `shell/render/plugin.rs:615-648` sizes the input from 1 to 10 rows and then limits it by the room left. The caret scrolls with `first_visible_row` (`:547-552`).
- Odin: `odin/libs/app/acp_view.odin:59-62` uses `clamp(input_lines, 2, 6)`. `draw_acp_wrapped_text` draws only the first `input_rows` rows (`:314-357`). The caret is computed from the whole prefix (`:379`).
- Behavior gap: A prompt of more than 6 wrapped rows shows only its first 6. The caret then moves below the box and is not clipped, so the user types where they cannot see.
- Acceptance:
  - [ ] The Input panel grows up to a larger maximum (10 in Rust), or scrolls to keep the caret row visible.
  - [ ] The caret is always inside the panel.
  - [ ] The minimum of 2 rows can stay if the user prefers it.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-015: No ACP mode cycle, model picker or slash commands
- Area: acp
- Severity: missing
- Rust: `user/acp.rs:122-146` and `:168-172` declare `acp.pick-mode`, `acp.pick-model`, `acp.cycle-mode`, `acp.complete-slash`, `acp.permission-approve` and `acp.permission-deny`. Bindings: Shift+Tab (Insert), Ctrl+M (Normal), Ctrl+S (Normal) at `:233-239`.
- Odin: MISSING. `odin/user/acp.odin:5-23` has no such commands. This is already recorded in `PARITY_AUDIT.md:74` and `:190`. Odin does have `acp.pick-session` and `acp.pick-client`.
- Behavior gap: The user cannot change the agent's mode or model from the editor, and slash-command completion is absent.
- Acceptance:
  - [ ] Out of scope for the cursor/section work. Track it as a separate task.
  - [ ] `PARITY_AUDIT.md` already lists it. Do not duplicate it elsewhere.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Do not bind keys that shadow save or the calculator, as the earlier audit decided.

### GAP-016: Mouse ignores ACP buffers and the ACP dock
- Area: acp
- Severity: missing
- Rust: `shell/shell_state_events.rs:108-122` resolves a click on an ACP dock card with `acp_dock_entry_at_point` (`shell/acp_dock.rs:160-181`), switches to that buffer and sets dock focus.
- Odin: `odin/libs/app/mouse.odin:84` returns early for `.Acp` Buffers, so clicks and drags do nothing there. There is no dock hit-test. The ACP dock cards are drawn in `odin/libs/app/panes.odin:200-252`.
- Behavior gap: Dock cards cannot be clicked. The mouse wheel cannot scroll the Output, and drag cannot select Output text.
- Acceptance:
  - [ ] Clicking a dock card activates its session (`acp_activate`, `odin/libs/editor/acp.odin:346`).
  - [ ] The wheel scrolls the Output section under the pointer (needs GAP-009).
  - [ ] Optional: drag selection in Output (needs GAP-010).
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-022: Output items are rendered more simply than in Rust
- Area: acp
- Severity: partial
- Rust: `shell/acp_view.rs:553-` (`acp_render_diff`) and `shell/render/plugin.rs:1004-1260` render tool-call diffs, markdown, syntax-highlighted code (`syntax_spans`), inline images (`AcpRenderedLine::Image`), a spinner prefix (`acp_spinner_frame`) and row fills.
- Odin: `odin/libs/app/acp_view.odin:187-246` renders tool calls as one line `• title [status]`. Agent and user text are plain wrapped text in a bubble. There is no markdown, diff, code highlight, image or spinner.
- Behavior gap: Agent output that contains code, diffs or images looks flat. Tool calls do not show their content.
- Acceptance:
  - [ ] Optional and lower priority. Pick the pieces the user wants: code blocks and diffs first.
  - [ ] Keep text selectable (GAP-010).
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

---

## C. ACP dock

### What Rust does (reference)

- **Default state:** closed. `acp_dock_open: false` at `shell/ui_state.rs:1068`. It changes only through `toggle_acp_dock_open` (`:1227-1232`), which is called from the command `acp.dock.toggle` (`shell/workspace.rs:224-227`) and bound to `space a d` (`user/vim.rs:1018`). Starting an ACP session does not open it. Rust's toggle does not focus the dock; focus comes from Ctrl+L.
- **Cards:** three lines per card: name, session title (falls back to `New session`) and client label, plus an active highlight, a bottom separator and a logo at the right of the card (`shell/acp_dock.rs:184-345`). Entries come from `collect_acp_dock_entries` (`shell/workspace.rs:378-423`). There is no "ACP" header.
- **Logos:** each client config has `logo: Some("acp/<name>.svg")` (`user/config.rs:319,328,341,350,359`). `load_acp_logo` (`shell/acp/logo.rs:70-88`) finds the file under `assets/` or `crates/volt/assets/` (candidates at `:12`), parses it as SVG text and rasterizes it (`rasterize_svg_text`). It caches the result. The logo is fitted to one text line (`acp_logo_dest_rect`, `:105-131`).

### GAP-017: ACP dock should not open by default
- Area: acp
- Severity: partial (landed, uncommitted)
- Rust: `shell/ui_state.rs:976-977`, `:1068-1069`. The dock is closed by default and only `acp.dock.toggle` changes it (`shell/workspace.rs:224-227`).
- Odin: `Acp_Dock.open` is zero-initialised, so false (`odin/libs/editor/acp.odin:27-31`). The earlier code set `e.acp_dock.open = true` in `start_acp_session` (old `acp.odin:70`). The working tree has removed it. `odin/plays/command_stubs_test.odin:582-592` asserts that a session leaves the dock closed and that `acp.dock.toggle` opens it and focuses it. `acp_dock_open` also requires at least one session (`acp.odin:365-367`). `acp_dock_focus` still sets `open = true` (`:322-328`), which is the `ctrl+l` flow, so it opens the dock on purpose.
- Behavior gap: With the working-tree change the dock is closed by default. One difference from Rust remains: Odin's `acp_dock_toggle` also focuses the dock when it opens (`acp.odin:550-553`), while Rust only toggles visibility. The play asserts the Odin behaviour, so treat it as intended.
- Acceptance:
  - [ ] Commit the working-tree change.
  - [ ] A fresh launch with no config draws no ACP dock. Check this at runtime, not only in the play.
  - [ ] Starting a session from `acp.pick-client` does not open the dock.
  - [ ] Check that no startup config key or saved layout opens it.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the toggle-focuses-dock behaviour that the play asserts.

### GAP-018: ACP dock icons exist in `odin/assets/acp/` but none are drawn
- Area: acp
- Severity: missing
- Rust: `shell/acp_dock.rs:311-329` draws each card's logo. The loader is `shell/acp/logo.rs:70-88`, and the five paths come from `user/config.rs:310-361`.
- Odin: MISSING. `odin/assets/acp/` holds the five SVGs, but `rg -i svg` over `odin/libs` finds only icon-font references in `libs/editor/icons.odin`. There is no SVG parser, rasterizer or image-draw call. `libs/shell/shell.odin` creates textures only for text (`:645-668`). The Odin dock (`odin/libs/app/panes.odin:200-252`) has no icon slot. `settings.assets_dir` (`odin/libs/settings/settings.odin:158`) already resolves the assets folder, and `build.ps1:46-48` copies `assets` next to the exe.
- Behavior gap: The dock cards have no logo. The assets are in the repo, so this is a missing renderer, not missing files.
- Acceptance:
  - [ ] Add an SVG-to-bitmap path and an image-draw call to `libs/shell`. The files are small, 469 to 1759 bytes, and use simple `<path>` data. A minimal path rasterizer would work, or pre-rasterized PNGs generated at build time.
  - [ ] Add a logo field to `Acp_Client` (`odin/libs/editor/acp.odin:490-495`) and set it for each catalog entry.
  - [ ] Cache the decoded bitmap per path.
  - [ ] Draw the logo in a one-line square slot at the right of each card, fitted to the slot and centred.
  - [ ] If the file is missing, draw nothing and do not fail.
  - [ ] Check the SVG fills. `agent.svg` uses `fill="#FFFFFF"`, so a white logo on a light theme would be invisible.
  - [ ] Add a unit test that the loader finds all five files.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-019: Dock card content differs (no session title, no separator)
- Area: acp
- Severity: partial
- Rust: `shell/acp_dock.rs:296-345`. Three text lines per card (name, session title, client label), separators between cards, a left-accent highlight on the active card and a `+N more` overflow line. The entry data is in `shell/workspace.rs:378-423`.
- Odin: `odin/libs/app/panes.odin:200-252`. It draws an `ACP` header, then per card the buffer name and a status string (`connecting`, `ready`, `working`, `failed`). The active card has a rounded fill with a left accent. It has no separators and no `+N more` clipping beyond a basic version. It has no session title because `Acp_Session` does not store one.
- Behavior gap: Odin shows live status, which Rust does not. Rust shows the session title and the client label, which Odin does not. Both are useful.
- Acceptance:
  - [ ] Keep Odin's status line. Add the session title and the client label if they are known.
  - [ ] Decide whether the `ACP` header stays. Rust has none, but Odin matches its workspace dock heading style.
  - [ ] Keep card geometry compatible with the click hit-test (GAP-016).
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred. Keep the Odin card style.

### GAP-020: ACP buffer footer has no client logo
- Area: acp
- Severity: missing
- Rust: `shell/render/plugin.rs:849-920` loads `state.client_logo` and draws it at the leading edge of the footer header. The footer text is inset to make room (`:853-867`).
- Odin: MISSING. `odin/libs/app/acp_view.odin:142-151` draws text only. `Acp_Session` has no logo field.
- Behavior gap: The ACP buffer does not show which agent it belongs to.
- Acceptance:
  - [ ] Reuse the loader from GAP-018.
  - [ ] Draw the logo at the footer's leading edge, sized to one text line, and inset the footer text.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

### GAP-021: `pi` client missing from the Odin catalog
- Area: acp
- Severity: missing
- Rust: `user/config.rs:352-360` defines a fifth client, `pi` (`Pi (ACP)`, command `node`, args `PI_ACP_LOCATION`, logo `acp/pi.svg`). The test at `user/acp.rs:367-371` expects `acp/pi.svg`.
- Odin: `odin/libs/editor/acp.odin:497-504` (`DEFAULT_ACP_CLIENTS`) lists only `agent`, `codex`, `copilot` and `opencode`. `odin/assets/acp/pi.svg` exists but nothing uses it.
- Behavior gap: Pi cannot be started from `acp.pick-client`.
- Acceptance:
  - [ ] Add the `pi` entry. Look up `PI_ACP_LOCATION` in `user/acp.rs` for the script path, and check it works on Odin's install layout.
  - [ ] Add its logo field once GAP-018 lands.
  - [ ] Update the Odin test that counts catalog entries, if there is one.
- Do NOT: copy Rust verbatim; rewrite better in Odin idioms; preserve Odin look/feel/keybinds where user preferred.

---

## D. Icon inventory

| File | Rust path (used by `user/config.rs`) | In `odin/assets/acp/` | Wired in Odin |
|---|---|---|---|
| `agent.svg` (Cursor Agent) | `crates/volt/assets/acp/agent.svg` (`acp/agent.svg`, `config.rs:319`) | yes, 469 B | no |
| `codex.svg` | `crates/volt/assets/acp/codex.svg` (`config.rs:328`) | yes, 1585 B | no |
| `copilot.svg` | `crates/volt/assets/acp/copilot.svg` (`config.rs:341`) | yes, 1759 B | no |
| `opencode.svg` | `crates/volt/assets/acp/opencode.svg` (`config.rs:350`) | yes, 612 B | no |
| `pi.svg` | `crates/volt/assets/acp/pi.svg` (`config.rs:359`) | yes, 473 B | no, and `pi` is not in the Odin catalog |

Other assets in `odin/assets/`: `banner.png`, `logo.png`, `logo_32x32.png`, `logo.ico`, `logo.svg`, `browser/{bookmark,buffer,tab}.svg`, `browser/README.md`, `font/`, `grammars/`. The Rust browser dock icons (`shell/browser.rs:1197-1198`) use the same loader, so the pipeline from GAP-018 also helps there.

Missing from `odin/assets/acp/`: nothing. All five Rust ACP icons are present. The gap is the renderer, plus the `pi` catalog entry.

Rust resolves `acp/<name>.svg` relative to `assets/`, searching up from the exe and the working directory, in `crates/volt/assets` and then `assets` (`shell/acp/logo.rs:12`, `:21-63`).

---

## Summary

Rescan 2026-12-02 (supersedes the 2026-11-30 counts):

| Status | Count | GAPs |
|---|---|---|
| done | 15 | 001, 002, 007, 008, 009, 010, 011, 013, 014, 015, 016, 017, 018, 019, 020 |
| partial | 5 | 003, 004, 006, 021, 022 |
| open | 1 | 005 |
| wontfix | 1 | 012 (footer = status chrome, not a section) |
| Total | 22 | |

Suggested order (remaining only):

1. GAP-005: draw cursor in inactive Panes (if wanted).
2. GAP-022: richer Output (markdown pretty / image blit) if ACP parity needs it.
3. GAP-021: real default `pi` args (catalog already uses `npx -y pi-acp`).
4. GAP-003 / 004 / 006: terminal DECSCUSR, multicursor wash, cursor theme polish — low priority / intentional drift.
