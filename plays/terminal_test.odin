package plays

import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:ui"
import "libs:pty"
import "libs:shell"

// VT Plays that type cmd.exe syntax keep an explicit cmd shell; shipped default is nu.
force_cmd_shell :: proc(p: ^play.Play) {
	delete(p.app.editor.terminal_program, p.app.editor.model.allocator)
	p.app.editor.terminal_program = strings.clone("cmd.exe", p.app.editor.model.allocator)
}

@(test)
play_terminal_popup_pty :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	play.assert_package_active(t, &p, "terminal")
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should run")
	play.assert_terminal_popup(t, &p)

	id, tracked := play.terminal_process(&p)
	testing.expect(t, tracked, "terminal should be backed by an Owned Process")
	play.assert_owned_process_running(t, &p, id)

	// cmd consumes the caret, so only the command's output contains "volt-pty".
	testing.expect(t, play.type_text(&p, "echo volt-^pty"), "text should reach the terminal")
	testing.expect(t, play.chord(&p, "enter"), "enter should reach the terminal")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-pty", 8 * time.Second),
		"terminal Buffer should show the command output",
	)
	play.assert_terminal_popup(t, &p)
	play.assert_owned_process_running(t, &p, id)
}

// cls / Clear-Host must wipe prior output (ED2), not leave stacked junk lines.
@(test)
play_terminal_cls_clears_viewport :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should run")
	play.assert_terminal_popup(t, &p)

	testing.expect(t, play.type_text(&p, "echo volt-cls-mark"), "echo should reach terminal")
	testing.expect(t, play.chord(&p, "enter"), "enter after echo")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-cls-mark", 8 * time.Second),
		"marker should appear before cls",
	)

	testing.expect(t, play.type_text(&p, "cls"), "cls command")
	testing.expect(t, play.chord(&p, "enter"), "enter after cls")
	// After clear, the marker must leave the visible Buffer mirror.
	start := time.now()
	cleared := false
	for time.since(start) < 8 * time.Second {
		testing.expect(t, app.frame(p.app), "frame while waiting for cls")
		focused := editor.focused_buffer(&p.app.editor)
		text := ""
		if focused != nil {
			text = buffer.contents(&focused.text, context.temp_allocator)
		}
		if !strings.contains(text, "volt-cls-mark") {
			cleared = true
			break
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expect(t, cleared, "cls should clear volt-cls-mark from the terminal Buffer")
}

// Terminal Buffer: Insert forwards keys to the PTY; Escape enters Normal; typing in Normal
// must not reach the shell (hjkl navigate the Buffer mirror).
@(test)
play_terminal_vim_insert_only_pty :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should run")
	play.assert_terminal_popup(t, &p)
	play.assert_mode(t, &p, .Insert)
	// GAP-003: terminal caret follows vim mode (Insert bar, Normal block).
	testing.expect_value(t, app.caret_shape(p.app), ui.Caret_Shape.Bar)

	testing.expect(t, play.type_text(&p, "echo volt-vim-term"), "insert typing reaches PTY")
	testing.expect(t, play.chord(&p, "enter"), "enter reaches PTY")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-vim-term", 8 * time.Second),
		"shell should echo marker while Insert",
	)

	testing.expect(t, play.chord(&p, "escape"), "escape should enter Normal")
	play.assert_mode(t, &p, .Normal)
	testing.expect_value(t, app.caret_shape(p.app), ui.Caret_Shape.Block)

	before := ""
	if focused := editor.focused_buffer(&p.app.editor); focused != nil {
		before = buffer.contents(&focused.text, context.temp_allocator)
	}
	testing.expect(t, play.type_text(&p, "zzz"), "Normal letters are vim chords, not PTY")
	testing.expect(t, app.frame(p.app), "frame after Normal typing")
	after := ""
	if focused := editor.focused_buffer(&p.app.editor); focused != nil {
		after = buffer.contents(&focused.text, context.temp_allocator)
	}
	testing.expect(
		t,
		!strings.contains(after, "zzz") || strings.contains(before, "zzz"),
		"Normal mode must not inject zzz into the shell Buffer",
	)
	play.assert_mode(t, &p, .Normal)

	testing.expect(t, play.chord(&p, "i"), "i should re-enter Insert")
	play.assert_mode(t, &p, .Insert)
	testing.expect_value(t, app.caret_shape(p.app), ui.Caret_Shape.Bar)
}

// Normal mode freezes full history into the Buffer; j/k scroll like any Buffer. Insert snaps back.
@(test)
play_terminal_normal_scrollback :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup should run")
	play.assert_terminal_popup(t, &p)

	// Generate enough output to push lines into scrollback.
	for _ in 0 ..< 40 {
		testing.expect(t, play.type_text(&p, "echo volt-scroll-line"), "echo")
		testing.expect(t, play.chord(&p, "enter"), "enter")
	}
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-scroll-line", 12 * time.Second),
		"scrollback filler should appear",
	)

	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal")
	play.assert_mode(t, &p, .Normal)
	term := editor.focused_terminal(&p.app.editor)
	testing.expect(t, term != nil && term.grid.normal, "grid Normal armed")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "terminal Buffer focused")
	if focused == nil {
		return
	}
	history_lines := buffer.line_count(&focused.text)
	testing.expect(t, history_lines > pty.rows(&term.grid), "Normal mirror holds scrollback+screen")
	before_scroll := focused.scroll_line
	before_cursor := focused.text.cursor
	for _ in 0 ..< 30 {
		_ = play.chord(&p, "k")
	}
	testing.expect(
		t,
		focused.scroll_line < before_scroll || focused.text.cursor < before_cursor,
		"k in Normal should move up through history Buffer",
	)

	testing.expect(t, play.chord(&p, "i"), "i -> Insert")
	play.assert_mode(t, &p, .Insert)
	testing.expect_value(t, focused.scroll_line, 0)
	testing.expect_value(t, pty.display_offset(&term.grid), 0)
}

// Default shell is nu (config `[terminal] program`), matching Rust user/terminal.
@(test)
play_terminal_defaults_to_nu :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	prog := editor.terminal_shell_program(&p.app.editor)
	testing.expect(
		t,
		strings.contains(strings.to_lower(prog, context.temp_allocator), "nu"),
		"Odin terminal should default to nu",
	)
	testing.expect(t, !strings.contains(strings.to_lower(prog, context.temp_allocator), "cmd"), "default must not be cmd.exe")
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open should run")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Terminal, "pane terminal should focus")
	id, tracked := play.terminal_process(&p)
	testing.expect(t, tracked, "terminal process tracked")
	play.assert_owned_process_running(t, &p, id)
}

// Bundled assets/font (NFM + Font Awesome, …) must cover starship/powerline separators.
@(test)
play_terminal_icon_fonts_cover_powerline :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, shell.icon_font_count(&p.app.shell) >= 2, "NFM+FA should load from assets/font")
	// Powerline Private Use Area (NFM) — hex so the source file stays ASCII-clean.
	glyphs := [?]rune{0xE0A0, 0xE0B0, 0xE0B1, 0xE0B2, 0xE0B3, 0xE725}
	for g in glyphs {
		testing.expectf(
			t,
			shell.covers_glyph(&p.app.shell, g),
			"U+%04X must be in bundled icon fonts (NFM/FA assets)",
			u32(g),
		)
	}
	// Starship right-prompt brackets — assets or system symbol font (Rust seguisym).
	bracket_glyphs := [?]rune{0x22EF, 0x23AA, 0x23A5}
	for g in bracket_glyphs {
		testing.expectf(
			t,
			shell.covers_glyph(&p.app.shell, g),
			"U+%04X must resolve via icon/system symbol stack",
			u32(g),
		)
	}

	// Live nu/starship prompt: dump non-ASCII cells so we know which codepoints still tofu.
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	start := time.now()
	for time.since(start) < 8 * time.Second {
		_ = app.frame(p.app)
		focused := editor.focused_buffer(&p.app.editor)
		if focused == nil {
			continue
		}
		text := buffer.contents(&focused.text, context.temp_allocator)
		// Username from starship — not the cwd path (which already contains "odin").
		if strings.contains(text, "sam") || len(strings.trim_space(text)) > 0 {
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	term_fonts := editor.focused_terminal(&p.app.editor)
	testing.expect(t, term_fonts != nil, "focused terminal session")
	g := &term_fonts.grid
	missing := 0
	esc_cells := 0
	for row in 0 ..< pty.rows(g) {
		for col in 0 ..< pty.cols(g) {
			ch := pty.cell_display(g, row, col).ch
			if ch == 0x1b {
				esc_cells += 1
				continue
			}
			if ch == 0 || ch == ' ' || (ch >= 0x20 && ch < 0x7f) {
				continue
			}
			if ch < 0x20 || ch == 0x7f {
				continue
			}
			if !shell.covers_glyph(&p.app.shell, ch) {
				missing += 1
			}
		}
	}
	testing.expectf(t, esc_cells == 0, "%d ESC (U+001B) cells leaked into the VT grid", esc_cells)
	testing.expectf(t, missing == 0, "%d non-ASCII prompt cells lack icon/primary glyphs", missing)
}

// ConPTY must force TERM=xterm-256color (not inherit host TERM=dumb) so starship/nu work.
@(test)
play_terminal_sets_term_xterm :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(t, play.wait_for_stream(&p, ">", 8 * time.Second), "prompt")
	testing.expect(t, play.type_text(&p, "echo %TERM%"), "echo TERM")
	testing.expect(t, play.chord(&p, "enter"), "enter")
	testing.expect(
		t,
		play.wait_for_stream(&p, "xterm-256color", 8 * time.Second),
		"child must see TERM=xterm-256color",
	)
}

// Rounded box-drawing (nushell-style corners) must survive ConPTY + VT + grid,
// and the stroke painter must take the arc path (frames exercise ╭╮ paint).
@(test)
play_terminal_box_drawing_round_corners :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(t, play.wait_for_stream(&p, ">", 8 * time.Second), "prompt")
	testing.expect(t, play.type_text(&p, "chcp 65001"), "chcp")
	testing.expect(t, play.chord(&p, "enter"), "enter chcp")
	testing.expect(t, play.wait_for_stream(&p, "65001", 8 * time.Second), "utf-8 code page")

	box := "echo ╭─╮"
	testing.expect(t, play.type_text(&p, box), "type box line")
	testing.expect(t, play.chord(&p, "enter"), "enter box")
	testing.expect(
		t,
		play.wait_for_stream(&p, "╭", 8 * time.Second),
		"rounded corner must appear in Buffer mirror",
	)
	term_box := editor.focused_terminal(&p.app.editor)
	testing.expect(t, term_box != nil, "focused terminal session")
	g := &term_box.grid
	found := false
	for row in 0 ..< pty.rows(g) {
		line := pty.line_plain(g, row, context.temp_allocator)
		if strings.contains(line, "╭") && strings.contains(line, "╮") {
			found = true
			break
		}
	}
	testing.expect(t, found, "VT grid must keep rounded box corners")
	// Force VT paint (arc strokes for ╭╮) — must not crash / assert.
	play.frames(&p, 3)
}

// Sanity: after open under cmd, VT grid lines are readable cmd banner/prompt (no empty grid).
@(test)
play_terminal_grid_shows_cmd_banner :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(
		t,
		play.wait_for_stream(&p, ">", 8 * time.Second),
		"prompt settles",
	)
	term_banner := editor.focused_terminal(&p.app.editor)
	testing.expect(t, term_banner != nil, "focused terminal session")
	g := &term_banner.grid
	joined := strings.builder_make(context.temp_allocator)
	for row in 0 ..< pty.rows(g) {
		line := pty.line_plain(g, row, context.temp_allocator)
		strings.write_string(&joined, line)
		strings.write_byte(&joined, '\n')
	}
	text := strings.to_string(joined)
	testing.expect(t, strings.contains(text, "Microsoft") || strings.contains(text, ">"), "grid should show cmd banner or prompt")
}

// user/terminal plugin: Ctrl+` (Global) runs terminal.open — same chord as Rust.
@(test)
play_terminal_ctrl_backtick_opens :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "terminal")
	play.assert_command_registered(t, &p, "terminal.open")
	testing.expect(t, play.chord(&p, "ctrl+`"), "ctrl+` should resolve")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Terminal, "ctrl+` opens terminal buffer")
	id, tracked := play.terminal_process(&p)
	testing.expect(t, tracked, "terminal process tracked")
	play.assert_owned_process_running(t, &p, id)
}

// picker.buffers lists Terminal and ACP Buffers (Rust parity).
@(test)
play_picker_buffers_lists_terminal_and_acp :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(t, play.chord(&p, "escape"), "leave terminal Insert so chords reach the keymap")
	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "active workspace")
	_ = model.create_buffer(&p.app.editor.model, workspace, "Grok (ACP)", .Acp)

	testing.expect(t, play.run_command(&p, "picker.buffers"), "picker.buffers")
	play.assert_picker_focus(t, &p, .Buffers)
	found_terminal := false
	found_acp := false
	for row in editor.picker_rows(&p.app.editor) {
		if strings.contains(row.label, "terminal") || strings.contains(row.label, "Terminal") || strings.contains(row.label, "*terminal*") {
			found_terminal = true
		}
		if strings.has_prefix(row.label, "Grok (ACP)") {
			found_acp = true
		}
	}
	testing.expect(t, found_terminal, "picker.buffers should list the terminal Buffer")
	testing.expect(t, found_acp, "picker.buffers should list ACP Buffers")
}

// A terminal opened in a Project Workspace starts in that Workspace's root.
@(test)
play_terminal_cwd_follows_workspace_root :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("term_cwd", {"marker.txt"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open project workspace")
	play.assert_workspace(t, &p, "term_cwd", root)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(t, play.wait_for_stream(&p, ">", 8 * time.Second), "cmd prompt")
	testing.expect(t, play.type_text(&p, "cd"), "cd")
	testing.expect(t, play.chord(&p, "enter"), "enter cd")
	testing.expect(
		t,
		play.wait_for_stream(&p, "term_cwd", 8 * time.Second),
		"terminal cwd should be the Project Workspace root",
	)
}

// Terminal Normal: Visual line select + yank copies mirror text (Rust visual yank parity).
@(test)
play_terminal_visual_line_yank :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.popup"), "terminal.popup")
	testing.expect(t, play.type_text(&p, "echo volt-yank-alpha"), "echo alpha")
	testing.expect(t, play.chord(&p, "enter"), "enter alpha")
	testing.expect(t, play.type_text(&p, "echo volt-yank-beta"), "echo beta")
	testing.expect(t, play.chord(&p, "enter"), "enter beta")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-yank-beta", 8 * time.Second),
		"beta output visible",
	)

	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal")
	play.assert_mode(t, &p, .Normal)

	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "terminal focused")
	if focused == nil {
		return
	}
	mirror := buffer.contents(&focused.text, context.temp_allocator)
	alpha_at := strings.index(mirror, "volt-yank-alpha")
	beta_at := strings.index(mirror, "volt-yank-beta")
	testing.expect(t, alpha_at >= 0 && beta_at >= 0, "mirror should hold both echo lines")
	if alpha_at < 0 || beta_at < 0 {
		return
	}
	buffer.set_cursor(&focused.text, alpha_at)
	testing.expect(t, play.chord(&p, "V"), "V line visual")
	play.assert_mode(t, &p, .Visual)
	buffer.set_cursor(&focused.text, beta_at)
	testing.expect(t, play.chord(&p, "y"), "yank selection")
	play.assert_mode(t, &p, .Normal)

	yank := p.app.editor.vim.yank
	testing.expect(t, strings.contains(yank, "volt-yank-alpha"), "yank includes alpha")
	testing.expect(t, strings.contains(yank, "volt-yank-beta"), "yank includes beta")
}

// Leader `space d b` / buffer.close closes any Buffer kind, including Terminal and ACP.
@(test)
play_buffer_close_closes_terminal_and_acp :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "workspace")
	acp_id := model.create_buffer(&p.app.editor.model, workspace, "Grok (ACP)", .Acp)
	testing.expect(t, model.focus_buffer(workspace, acp_id), "focus ACP")
	testing.expect(t, play.run_command(&p, "buffer.close"), "buffer.close ACP")
	testing.expect(t, model.find_buffer(workspace, acp_id) == nil, "ACP Buffer removed")

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Terminal, "terminal focused")
	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal")
	play.assert_mode(t, &p, .Normal)

	testing.expect(t, play.chord(&p, "space"), "leader")
	testing.expect(t, play.chord(&p, "d"), "d")
	testing.expect(t, play.chord(&p, "b"), "b -> buffer.close")
	focused = editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused == nil || focused.kind != .Terminal, "terminal Buffer closed")
	testing.expect(t, !editor.terminal_any_open(&p.app.editor), "ConPTY session torn down")
}

// Terminal Normal mode must still run Workspace/Global keybinds (leader, alt+x).
@(test)
play_terminal_normal_keeps_global_keybinds :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal")
	play.assert_mode(t, &p, .Normal)

	testing.expect(t, play.chord(&p, "alt+x"), "alt+x from terminal Normal")
	play.assert_picker_focus(t, &p, .Commands)
	testing.expect(t, play.chord(&p, "escape"), "close commands picker")
	play.assert_picker_closed(t, &p)
	play.assert_mode(t, &p, .Normal)

	testing.expect(t, play.chord(&p, "space"), "leader Space starts a sequence")
	testing.expect(t, play.chord(&p, "b"), "leader b continues")
	testing.expect(t, play.chord(&p, "b"), "leader b b runs picker.buffers")
	play.assert_picker_focus(t, &p, .Buffers)
}

// Buffer_Id is per-Workspace. A live terminal in Workspace A must not poll/sync into a File
// Buffer in Workspace B that happens to share the same numeric id (screenshot: index.html
// showing Vite output).
@(test)
play_terminal_poll_stays_in_owner_workspace :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("term_ws_bleed", {"alpha/a.txt", "beta/index.html"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	alpha := play.fixture_path(root, "alpha", context.temp_allocator)
	beta := play.fixture_path(root, "beta", context.temp_allocator)
	index := play.fixture_path(root, "beta/index.html", context.temp_allocator)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, alpha), "open alpha workspace")
	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open in alpha")
	focused_term := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused_term != nil && focused_term.kind == .Terminal, "terminal focused in alpha")
	if focused_term == nil {
		return
	}
	term_id := focused_term.id

	// Keep the PTY damaged after we leave so poll_terminal keeps syncing.
	testing.expect(t, play.type_text(&p, "for /L %i in (1,1,40) do @echo volt-bleed-%i"), "bleed loop")
	testing.expect(t, play.chord(&p, "enter"), "enter bleed loop")
	testing.expect(
		t,
		play.wait_for_stream(&p, "volt-bleed-1", 8 * time.Second),
		"terminal should start emitting bleed marks",
	)

	testing.expect(t, play.open_project_workspace(&p, beta), "open beta workspace")
	testing.expect(t, play.open_file(&p, index), "open index.html in beta")
	play.assert_focus_file(t, &p, index)
	file := editor.focused_buffer(&p.app.editor)
	testing.expect(t, file != nil && file.id == term_id, "File Buffer id collides with Terminal id")

	// Pump while the alpha terminal keeps printing.
	start := time.now()
	for time.since(start) < 2 * time.Second {
		testing.expect(t, app.frame(p.app), "frame while terminal polls")
		time.sleep(20 * time.Millisecond)
	}

	play.assert_focus_file(t, &p, index)
	text := buffer.contents(&editor.focused_buffer(&p.app.editor).text, context.temp_allocator)
	testing.expectf(t, text == "index.html", "File Buffer text stayed on disk contents, got %q", text)
	testing.expect(t, !strings.contains(text, "volt-bleed-"), "terminal output must not overwrite the File Buffer")
}

// terminal.open always creates a new ConPTY Buffer — many Terminals per Workspace.
@(test)
play_terminal_open_creates_multiple_buffers :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "first terminal.open")
	first := editor.focused_buffer(&p.app.editor)
	testing.expect(t, first != nil && first.kind == .Terminal, "first Terminal focused")
	first_id := first.id
	first_name := strings.clone(first.name, context.temp_allocator)
	first_proc, first_ok := play.terminal_process(&p)
	testing.expect(t, first_ok, "first ConPTY tracked")

	testing.expect(t, play.run_command(&p, "terminal.open"), "second terminal.open")
	second := editor.focused_buffer(&p.app.editor)
	testing.expect(t, second != nil && second.kind == .Terminal, "second Terminal focused")
	if second == nil {
		return
	}
	second_id := second.id
	testing.expect(t, second_id != first_id, "second Terminal is a new Buffer")
	testing.expect(t, second.name != first_name, "second Terminal gets a distinct name")
	second_proc, second_ok := play.terminal_process(&p)
	testing.expect(t, second_ok, "second ConPTY tracked")
	testing.expect(t, second_proc != first_proc, "second Terminal has its own ConPTY")

	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "workspace")
	term_count := 0
	for &b in workspace.buffers {
		if b.kind == .Terminal {
			term_count += 1
		}
	}
	testing.expect_value(t, term_count, 2)

	// Closing the focused (second) Terminal must leave the first session alive.
	testing.expect(t, play.chord(&p, "escape"), "escape -> Normal")
	testing.expect(t, play.run_command(&p, "buffer.close"), "close second terminal")
	testing.expect(t, editor.terminal_any_open(&p.app.editor), "first ConPTY still live")
	testing.expect(t, model.find_buffer(workspace, first_id) != nil, "first Terminal Buffer remains")
	testing.expect(t, model.find_buffer(workspace, second_id) == nil, "second Terminal Buffer gone")
}

// Unfocused terminal panes keep the VT grid. Looking up by focus alone fell back to the plain
// Buffer mirror and dropped ANSI colors in the split.
@(test)
play_terminal_unfocused_split_keeps_vt_grid :: proc(t: ^testing.T) {
	path, wrote := play.write_fixture("term_split_sibling.txt", "sibling\n")
	testing.expect(t, wrote, "fixture file")
	if !wrote {
		return
	}
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	force_cmd_shell(&p)
	testing.expect(t, play.run_command(&p, "terminal.open"), "terminal.open")
	term_buf := editor.focused_buffer(&p.app.editor)
	testing.expect(t, term_buf != nil && term_buf.kind == .Terminal, "Terminal focused")
	if term_buf == nil {
		return
	}
	term_id := term_buf.id
	term := editor.focused_terminal(&p.app.editor)
	testing.expect(t, term != nil, "live ConPTY")
	if term == nil {
		return
	}

	// Stamp a non-default SGR fg so the grid is observably "colored" (home + red R).
	pty.feed(&term.grid, transmute([]u8)string("\x1b[H\x1b[31mR\x1b[0m"))
	cell := pty.cell_at(&term.grid, 0, 0)
	testing.expect_value(t, cell.fg, pty.Color(1))
	testing.expect_value(t, cell.ch, 'R')
	play.run_command(&p, "pane.split-vertical")
	play.assert_pane_layout(t, &p, 2, 1, .Vertical)
	testing.expect(t, play.open_file(&p, path), "open sibling file in the new Pane")
	play.assert_pane_buffer(t, &p, 0, "*terminal*")
	play.assert_pane_buffer(t, &p, 1, "term_split_sibling.txt")

	testing.expect(t, editor.focused_terminal(&p.app.editor) == nil, "focus left the Terminal")
	testing.expect(
		t,
		editor.terminal_for_buffer(&p.app.editor, term_id) == term,
		"session still keyed by Buffer for VT paint",
	)
	testing.expect(t, play.frames(&p, 2), "unfocused Terminal Pane still paints")
	cell = pty.cell_at(&term.grid, 0, 0)
	testing.expect_value(t, cell.fg, pty.Color(1))
}
