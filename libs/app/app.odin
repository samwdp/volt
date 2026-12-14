// Package app wires the shell and the editor into the one production run loop.
// Both the volt executable and the Play harness drive this package.
package app

import "base:runtime"
import "core:encoding/base64"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:editor"
import "libs:host"
import "libs:input"
import "libs:markdown"
import "libs:model"
import "libs:process"
import "libs:pty"
import "libs:settings"
import "libs:shell"
import "libs:syntax"
import "libs:theme"
import "libs:ui"
import "libs:webview"
import "user:sdk"
import sdl "vendor:sdl3"

MARGIN :: f32(8)
PICKER_MARGIN :: f32(48)
// Display columns per tab stop. Matches Rust `LineCharMap` default; raw `\t` rasterizes as tofu.
TAB_WIDTH :: 4

// Emitted once the User Library packages are activated.
USER_LOADED_HOOK :: "user.loaded"

TREE_SITTER_RUNTIME :: host.TREE_SITTER_FILE

App :: struct {
	shell:              shell.Shell,
	editor:             editor.Editor,
	user:               host.User_Library,
	plugins:            host.Registry,
	settings:           settings.Options,
	theme:              theme.Theme,
	// Chrome metrics and colours for `libs/ui`, refreshed at the start of each frame.
	ui:                 ui.Ctx,
	// The loaded theme's file, reloaded when it changes.
	theme_watch:        Theme_Watch,
	// config/global.toml, reloaded when it changes.
	settings_watch:     Settings_Watch,
	// Last `shell.ticks_ms()` sample for wall-clock leader/ambiguous timeouts.
	sequence_tick_ms:   u64,
	// A window close was refused once because of unsaved Buffers; the next close quits.
	quit_warned:        bool,
	// The Pane being drawn is the focused one (it shows the cursor and current line).
	drawing_focused_pane: bool,
	// WebView host for Browser Buffers; started with the first one (nil before, or disabled).
	browser:            ^webview.Host,
	browser_failure_logged: bool,
	// Drag selection and wheel remainder (mouse.odin).
	mouse:              Mouse_State,
	// Toast cards from the last paint (mouse dismiss + browser cover). Keys view the center.
	toast_hits:         [dynamic]Toast_Hit,
	// Path of the rebuild artifact (usually `<exe>/user.dll`); owned.
	user_library_source: string,
	// Staged copy currently mapped; owned. Never the build artifact path.
	last_staged_user_library: string,
}

Shell_Open_Failed :: struct {}

Open_Error :: union {
	Shell_Open_Failed,
	host.Load_Error,
	host.Register_Error,
}

// Boots the app. With a `user_library` path, the User Library is staged then loaded and its
// packages activated before the shell opens; any failure aborts boot with nothing loaded.
// Languages and themes from the User Library feed tree-sitter highlighting: the runtime is
// `tree-sitter.dll` next to the executable and grammars come from `grammar_dir` (default:
// Odin-tree `grammars/`, else `VOLT_GRAMMAR_DIR`, else `%LOCALAPPDATA%\volt\grammars`).
open :: proc(a: ^App, options := shell.DEFAULT_OPTIONS, user_library := "", grammar_dir := "") -> (err: Open_Error) {
	// GUI PATH often lacks fnm/nvm Node; enrich once so LSP install, grammars, and
	// every later CreateProcess inherit npm/node.
	process.ensure_host_path_enriched()
	a.settings = settings.load()
	if user_library != "" {
		a.user_library_source = strings.clone(user_library)
		load_path, staged_owned := stage_for_startup(user_library)
		if staged_owned {
			a.last_staged_user_library = load_path
		}
		load_err: host.Load_Error
		a.user, load_err = host.load(load_path)
		if load_err != nil {
			release_user_library(a)
			settings.destroy_options(&a.settings)
			a^ = {}
			return load_err
		}
		if reg_err := host.register_packages(&a.plugins, a.user.packages); reg_err != nil {
			release_user_library(a)
			settings.destroy_options(&a.settings)
			a^ = {}
			return reg_err
		}
	}
	opts := options
	opts.transparent = a.settings.window_transparency != .None
	shell_ok: bool
	a.shell, shell_ok = shell.open(opts)
	if !shell_ok {
		release_user_library(a)
		settings.destroy_options(&a.settings)
		a^ = {}
		return Shell_Open_Failed{}
	}
	a.theme = theme.load(startup_theme_id(a))
	editor.init(&a.editor)
	settings_watch_arm(a)
	apply_settings_runtime(a)
	editor.set_clipboard(&a.editor, shell.clipboard_set, shell.clipboard_get, app_clipboard_get_image)
	editor.set_reload_user_library(&a.editor, editor_reload_user_library_cb, a)
	editor.set_hot_reload_after_compile(&a.editor, editor_hot_reload_after_compile_cb, a)
	if user_library != "" {
		apply_user_library(a, grammar_dir)
	}
	// Buffer syntax colors follow the TOML theme (same source as modeline chrome).
	theme_loaded(a)
	if len(a.theme.problem) > 0 {
		editor.notify_simple(&a.editor, "theme", .Warning, fmt.tprintf("theme %s has problems", a.theme.id), a.theme.problem)
	}
	return nil
}

// Where the workspace commands keep the Mark List and where projects are discovered. Both follow
// the Rust editor so the two share them: the Mark List is `marked-workspaces.txt` in the state
// dir; the roots are `VOLT_PROJECT_ROOTS` (`;`-separated, for tests), else `[workspace] roots`,
// else `P:\`, `W:\` and the home directory (Rust `config/workspace.yaml`), `depth` 4.
@(private)
configure_workspace_commands :: proc(a: ^App) {
	e := &a.editor
	if dir := settings.volt_state_dir(context.temp_allocator); len(dir) > 0 {
		marks, _ := filepath.join({dir, "marked-workspaces.txt"}, context.temp_allocator)
		editor.set_marks_path(e, marks)
		bookmarks, _ := filepath.join({dir, editor.BOOKMARKS_FILE_NAME}, context.temp_allocator)
		editor.set_bookmarks_path(e, bookmarks)
	}
	if value, found := os.lookup_env("VOLT_PROJECT_ROOTS", context.temp_allocator); found && value != "" {
		sep := ";" when ODIN_OS == .Windows else ":"
		editor.set_project_roots(e, strings.split(value, sep, context.temp_allocator))
	} else if len(a.settings.project_roots) > 0 {
		editor.set_project_roots(e, a.settings.project_roots[:])
	} else {
		roots := make([dynamic]string, context.temp_allocator)
		when ODIN_OS == .Windows {
			append(&roots, "P:/", "W:/")
			if home, ok := os.lookup_env("USERPROFILE", context.temp_allocator); ok && len(home) > 0 {
				append(&roots, home)
			}
		} else {
			if home, ok := os.lookup_env("HOME", context.temp_allocator); ok && len(home) > 0 {
				append(&roots, home)
			}
		}
		editor.set_project_roots(e, roots[:])
	}
	e.project_depth = a.settings.project_depth
	editor.project_discovery_warm(e)
	e.oil.show_hidden = a.settings.oil_show_hidden
	e.oil.trash = a.settings.oil_trash
	switch a.settings.oil_sort {
	case "name-desc":
		e.oil.sort = .Name_Desc
	case "recent":
		e.oil.sort = .Recent
	case:
		e.oil.sort = .Name
	}
}

// Application Quit: tears down every Owned Process in one global sweep of the Process Registry.
quit :: proc(a: ^App) {
	editor.quit(&a.editor)
}

close :: proc(a: ^App) -> bool {
	webview.destroy(a.browser)
	a.browser = nil
	editor.destroy(&a.editor)
	closed := shell.close(&a.shell)
	theme.destroy(&a.theme)
	delete(a.theme_watch.path)
	delete(a.settings_watch.path)
	delete(a.toast_hits)
	settings.destroy_options(&a.settings)
	release_user_library(a)
	return closed
}

@(private)
release_user_library :: proc(a: ^App) {
	host.registry_destroy(&a.plugins)
	host.unload(&a.user)
	delete(a.user_library_source)
	delete(a.last_staged_user_library)
	a.user_library_source = ""
	a.last_staged_user_library = ""
}

// Runs one loop iteration: poll input, apply it to the editor, render. False once the shell stops.
frame :: proc(a: ^App) -> bool {
	// Odin's default temp allocator is a growing arena. Without Free_All each frame it retains
	// every paint/layout scratch forever — ACP's per-frame `acp_read_layout` made that explode
	// (multi‑GB RSS + pagefile thrash that looked like "disk reading").
	defer free_all(context.temp_allocator)

	events: [dynamic]input.Event
	defer delete(events)
	defer input.destroy_events(&events)

	running := shell.poll(&a.shell, &events)
	if !running && !a.quit_warned {
		// Unsaved File Buffers: the first close only warns; closing again quits.
		if editor.warn_unsaved_quit(&a.editor) {
			a.quit_warned = true
			a.shell.running = true
			running = true
		}
	}
	if !running {
		// The window asked to quit: Application Quit runs before the loop ends.
		quit(a)
	}
	// Viewport metrics first so page scrolls and H/M/L see the current page size (of the
	// focused Pane).
	shell.reset_viewport(&a.shell)
	enter_pane(a, focused_pane_rect(a))
	sync_viewport(a)
	shell.reset_viewport(&a.shell)
	for event in events {
		editor.handle_input(&a.editor, event)
	}
	handle_mouse(a)
	// Wall-clock delta — a fixed 16ms/frame made Space leaders expire in <200ms at high FPS.
	now_ms := shell.ticks_ms()
	delta_ms: u64 = 0
	if a.sequence_tick_ms != 0 && now_ms >= a.sequence_tick_ms {
		delta_ms = now_ms - a.sequence_tick_ms
	}
	if delta_ms > 100 {
		delta_ms = 100
	}
	a.sequence_tick_ms = now_ms
	editor.tick_key_sequence(&a.editor, delta_ms)
	editor.poll_streams(&a.editor)
	editor.snippets_poll(&a.editor)
	browser_frame(a)
	theme_poll(a)
	settings_poll(a)
	// `:qa` / `:qa!`: quit like a window close (the unsaved-buffer warning applies unless forced).
	switch editor.take_quit_request(&a.editor) {
	case .None:
	case .Quit:
		if !editor.warn_unsaved_quit(&a.editor) {
			quit(a)
			a.shell.running = false
			running = false
		}
	case .Force:
		quit(a)
		a.shell.running = false
		running = false
	}

	bg := theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND)
	opacity := shell.window_surface_opacity(a.settings)
	shell.begin_frame(&a.shell, bg, opacity)
	refresh_ui(a)
	// Pane surface at window.opacity; text drawn later stays fully opaque.
	width, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	shell.fill_rect(
		&a.shell,
		0,
		0,
		width,
		height - status_h,
		shell.window_surface_color(bg, a.settings),
	)
	draw_workspace(a)
	draw_statusline(a)
	// Ligature toggle is session-state on the editor; push into the shell each frame (cheap).
	shell.apply_ligatures(&a.shell, editor.ligatures_enabled(&a.editor))
	draw_fps_overlay(a)
	presented := shell.present(&a.shell)
	return running && presented
}

// Corner FPS text from shell frame timing (`ui.fps-toggle` / `[ui] show_fps`).
@(private)
draw_fps_overlay :: proc(a: ^App) {
	if !editor.fps_overlay_enabled(&a.editor) {
		return
	}
	shell.reset_viewport(&a.shell)
	fps := shell.current_fps(&a.shell)
	label := fmt.tprintf("%.0f fps", fps)
	width, _ := shell.window_output_size(&a.shell)
	cw := glyph_w(a)
	x := max(width - f32(len(label)) * cw - 8, 4)
	fg := theme_color_first(a, {"ui.modeline.muted", "ui.foreground"}, shell.DEFAULT_FOREGROUND)
	shell.draw_text(&a.shell, x, 4, label, fg)
}

// Visible text rows between the top margin and the statusline.
@(private)
visible_page_lines :: proc(a: ^App) -> int {
	_, height := shell.output_size(&a.shell)
	step := line_step(a)
	if step <= 0 {
		return 1
	}
	status_h := step + 4
	return max(int((height - status_h - buffer_panel_height(a) - MARGIN) / step), 1)
}

@(private)
sync_viewport :: proc(a: ^App) {
	page := visible_page_lines(a)
	scroll := 0
	total := 1
	kind := model.Buffer_Kind.Scratch
	if focused := editor.focused_buffer(&a.editor); focused != nil {
		scroll = focused.scroll_line
		total = buffer.line_count(&focused.text)
		kind = focused.kind
	}
	gutter := gutter_layout(a, scroll, page, total, kind)
	width, _ := shell.output_size(&a.shell)
	cols := editor.wrap_columns_for_width(width, glyph_w(a), gutter.text_x)
	editor.set_viewport(&a.editor, page, a.settings.scrolloff, cols)
}

@(private)
line_step :: proc(a: ^App) -> f32 {
	return shell.line_height(&a.shell)
}

@(private)
glyph_w :: proc(a: ^App) -> f32 {
	return shell.cell_size(&a.shell)
}

// Draws Buffer `focused` into the current Pane viewport.
@(private)
draw_pane_buffer :: proc(a: ^App, focused: ^model.Buffer) {
	if focused.kind == .Picker {
		draw_picker(a, focused)
		return
	}
	if focused.kind == .Terminal || focused.kind == .Rex {
		draw_focused_terminal(a, focused)
		return
	}
	if focused.kind == .Acp {
		draw_focused_acp(a, focused)
		return
	}
	if focused.kind == .Image && focused.image_mode == .Rendered {
		draw_focused_image(a, focused)
		return
	}
	if focused.line_wrap {
		draw_focused_buffer_wrapped(a, focused)
	} else {
		draw_focused_buffer_unwrapped(a, focused)
	}
	if focused.kind == .Browser {
		draw_browser_header(a, focused)
	}
	draw_syntax_context(a, focused)
	draw_scrollbar(a, focused)
}

// Centered, clipped blit of the Image Buffer texture (fit × zoom).
@(private)
draw_focused_image :: proc(a: ^App, focused: ^model.Buffer) {
	if len(focused.path) == 0 {
		return
	}
	width, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	vx := MARGIN
	vy := MARGIN
	vw := max(width - 2 * MARGIN, 1)
	vh := max(height - status_h - 2 * MARGIN, 1)
	svg_px := 0
	if focused.image_format == .Svg {
		svg_px = max(int(vw * max(focused.image_zoom, 1)), 256)
	}
	texture, tw, th := shell.file_texture(&a.shell, focused.path, svg_px)
	if texture == nil {
		draw_focused_buffer_unwrapped(a, focused)
		return
	}
	focused.image_w = int(tw)
	focused.image_h = int(th)
	_ = shell.draw_texture_zoomed(&a.shell, texture, tw, th, vx, vy, vw, vh, focused.image_zoom)
}

// Paints the live VT grid (per-cell SGR fg/bg), not the plain Buffer mirror.
// Cells are column-aligned so fallback symbol/emoji fonts cannot shift the prompt.
// Default cell backgrounds stay unpainted (Rust parity) so the translucent pane surface /
// mica shows through — like a normal Buffer, not an opaque black console slab.
@(private)
draw_focused_terminal :: proc(a: ^App, focused: ^model.Buffer) {
	// Lookup by the Buffer being painted, not focus — unfocused split panes still need the
	// VT grid. Falling back to the plain Buffer mirror drops ANSI colors (ACP chrome had the
	// same focus-only bug).
	g: ^pty.Grid
	if focused.kind == .Rex {
		if rex := editor.rex_terminal_for_buffer(&a.editor, focused.id); rex != nil {
			g = &rex.grid
		}
	} else if term := editor.terminal_for_buffer(&a.editor, focused.id); term != nil {
		g = &term.grid
	}
	if g == nil {
		draw_focused_buffer_unwrapped(a, focused)
		return
	}
	default_fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	default_bg := theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND)

	_, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	limit_y := height - status_h

	// Match sync_viewport gutter text_x for Terminal/Rex (GUTTER_LEFT_PAD), not MARGIN.
	text_x := gutter_layout(a, 0, 1, 1, focused.kind).text_x
	cw := glyph_w(a)
	step := line_step(a)
	rows := pty.rows(g)
	grid_cols := pty.cols(g)
	width, _ := shell.output_size(&a.shell)
	view_cols := max(int((width - text_x) / max(cw, 1)), 1)
	paint_cols := min(grid_cols, view_cols)

	sel_color := theme_color(a, "ui.selection", shell.DEFAULT_PICKER_SEL)
	flash := yank_flash_color(a, focused, sel_color)
	// Selection / caret only on the focused Pane (mirror of pane_cursor).
	this_focused := a.drawing_focused_pane
	history_view := g.normal // frozen history Buffer drives scroll_line
	selecting := this_focused && editor.terminal_navigating(&a.editor)
	scroll := focused.scroll_line if history_view else 0

	// When the Rex block is wider than the pane (app-owned size), keep the caret in view.
	origin_col := 0
	if this_focused && a.editor.vim.mode == .Insert {
		c := pty.cursor(g)
		if c.col >= paint_cols {
			origin_col = c.col - paint_cols + 1
		}
	}

	y := MARGIN
	for row in 0 ..< rows {
		if y + step > limit_y {
			break
		}
		abs_row := scroll + row if history_view else pty.abs_row_for_view(g, row)
		if selecting {
			if line, _, ok := visible_line_text(&focused.text, abs_row); ok {
				if sc, ec, sel_ok := editor.selection_display_cols(&a.editor, &focused.text, abs_row, line); sel_ok {
					draw_selection_highlight(a, text_x, y, sc - origin_col, ec - origin_col, sel_color)
				}
				if flash.a > 0 {
					if fs, fe, flash_ok := editor.yank_flash_display_cols(&a.editor, &focused.text, abs_row, line); flash_ok {
						draw_selection_highlight(a, text_x, y, fs - origin_col, fe - origin_col, flash)
					}
				}
			}
		}
		draw_terminal_row(a, g, abs_row, paint_cols, origin_col, text_x, y, cw, step, default_fg, default_bg)
		y += step
	}

	if !this_focused {
		return
	}

	cursor_line, cursor_col: int
	has_cursor: bool
	if a.editor.vim.mode == .Insert {
		c := pty.cursor(g)
		cursor_line, cursor_col, has_cursor = c.row, c.col - origin_col, c.visible
	} else if selecting {
		line, byte_col := buffer.line_col(&focused.text, focused.text.cursor)
		view_row := line - scroll
		if view_row >= 0 && view_row < rows {
			if text, _, ok := visible_line_text(&focused.text, line); ok {
				cursor_line = view_row
				cursor_col = byte_col_to_display(text, byte_col) - origin_col
				has_cursor = true
			}
		}
	}
	if has_cursor && cursor_line >= 0 && cursor_line < rows && paint_cols > 0 {
		col := max(min(cursor_col, paint_cols - 1), 0)
		cx := text_x + f32(col) * cw
		cy := MARGIN + f32(cursor_line) * step
		abs_row := scroll + cursor_line if history_view else pty.abs_row_for_view(g, cursor_line)
		cell := pty.cell_at_abs(g, abs_row, col + origin_col)
		ch := cell.ch if cell.ch != 0 else ' '
		buf, n := utf8.encode_rune(ch)
		// Insert/Replace → Bar (pty DECSCUSR shape not exposed yet); Normal/Visual → Block.
		draw_caret(a, cx, cy, string(buf[:n]))
	}
}

// Draw one VT row. ASCII batches via atlas; box-drawing uses strokes (Rust parity);
// other non-ASCII glyphs are cell-aligned so icon-font advances cannot walk columns.
@(private)
// `abs_row` is an absolute history row (scrollback + screen), not a viewport index.
// `origin_col` is the first grid column to paint (horizontal window into a wider Rex block).
draw_terminal_row :: proc(
	a: ^App,
	g: ^pty.Grid,
	abs_row, cols, origin_col: int,
	text_x, y, cw, step: f32,
	default_fg, default_bg: shell.Color,
) {
	if cols <= 0 {
		return
	}
	run_col := 0
	run_fg, run_bg, run_bg_vis := terminal_cell_colors(
		pty.cell_at_abs(g, abs_row, origin_col),
		default_fg,
		default_bg,
	)
	run_text := strings.builder_make(context.temp_allocator)
	run_ascii := true

	flush :: proc(
		a: ^App,
		text: ^strings.Builder,
		run_col: int,
		text_x, y, cw, step: f32,
		fg, bg: shell.Color,
		bg_visible: bool,
		ascii: bool,
	) {
		s := strings.to_string(text^)
		if len(s) == 0 {
			return
		}
		x := text_x + f32(run_col) * cw
		// Explicit SGR backgrounds only — default bg leaves the pane surface (mica) visible.
		if bg_visible {
			shell.fill_rect(&a.shell, x, y - 1, f32(utf8.rune_count(s)) * cw, step + 2, bg)
		}
		if ascii {
			shell.draw_text(&a.shell, x, y, s, fg)
		} else {
			col := run_col
			for r in s {
				if r == ' ' {
					col += 1
					continue
				}
				shell.draw_cell_glyph(&a.shell, text_x + f32(col) * cw, y, r, fg)
				col += 1
			}
		}
		strings.builder_reset(text)
	}

	for col in 0 ..< cols {
		cell := pty.cell_at_abs(g, abs_row, origin_col + col)
		fg, bg, bg_vis := terminal_cell_colors(cell, default_fg, default_bg)
		if .Spacer in cell.attr {
			same :=
				fg.r == run_fg.r &&
				fg.g == run_fg.g &&
				fg.b == run_fg.b &&
				fg.a == run_fg.a &&
				bg.r == run_bg.r &&
				bg.g == run_bg.g &&
				bg.b == run_bg.b &&
				bg.a == run_bg.a &&
				bg_vis == run_bg_vis &&
				run_ascii
			if !same {
				flush(a, &run_text, run_col, text_x, y, cw, step, run_fg, run_bg, run_bg_vis, run_ascii)
				run_col = col
				run_fg, run_bg, run_bg_vis = fg, bg, bg_vis
				run_ascii = true
			}
			strings.write_rune(&run_text, ' ')
			continue
		}
		ch := cell.ch if cell.ch != 0 else ' '
		// Never paint C0/DEL — leaked ESC shows as tofu "001B" boxes in some fonts.
		if ch < 0x20 || ch == 0x7f {
			flush(a, &run_text, run_col, text_x, y, cw, step, run_fg, run_bg, run_bg_vis, run_ascii)
			run_col = col + 1
			run_fg, run_bg, run_bg_vis = fg, bg, bg_vis
			run_ascii = true
			if bg_vis {
				shell.fill_rect(&a.shell, text_x + f32(col) * cw, y - 1, cw, step + 2, bg)
			}
			continue
		}
		if segs, is_box := box_drawing_segments(ch); is_box {
			flush(a, &run_text, run_col, text_x, y, cw, step, run_fg, run_bg, run_bg_vis, run_ascii)
			run_col = col + 1
			run_fg, run_bg, run_bg_vis = fg, bg, bg_vis
			run_ascii = true
			if bg_vis {
				shell.fill_rect(&a.shell, text_x + f32(col) * cw, y - 1, cw, step + 2, bg)
			}
			draw_box_drawing_cell(a, text_x + f32(col) * cw, y, cw, step, fg, segs)
			continue
		}
		ascii_ch := ch >= 0x20 && ch < 0x7f
		same :=
			fg.r == run_fg.r &&
			fg.g == run_fg.g &&
			fg.b == run_fg.b &&
			fg.a == run_fg.a &&
			bg.r == run_bg.r &&
			bg.g == run_bg.g &&
			bg.b == run_bg.b &&
			bg.a == run_bg.a &&
			bg_vis == run_bg_vis &&
			ascii_ch == run_ascii
		if !same {
			flush(a, &run_text, run_col, text_x, y, cw, step, run_fg, run_bg, run_bg_vis, run_ascii)
			run_col = col
			run_fg, run_bg, run_bg_vis = fg, bg, bg_vis
			run_ascii = ascii_ch
		}
		strings.write_rune(&run_text, ch)
	}
	flush(a, &run_text, run_col, text_x, y, cw, step, run_fg, run_bg, run_bg_vis, run_ascii)
}

Box_Drawing_Segments :: struct {
	up, down, left, right: bool,
	// Nushell-style arc corners (╭╮╰╯). Sharp ┌┐└┘ keep this false.
	rounded:               bool,
}

@(private)
box_drawing_segments :: proc(ch: rune) -> (Box_Drawing_Segments, bool) {
	switch ch {
	case '│', '┃', '║':
		return {true, true, false, false, false}, true
	case '─', '━', '═':
		return {false, false, true, true, false}, true
	case '╭':
		return {false, true, false, true, true}, true
	case '╮':
		return {false, true, true, false, true}, true
	case '╰':
		return {true, false, false, true, true}, true
	case '╯':
		return {true, false, true, false, true}, true
	case '┌', '┏', '╔':
		return {false, true, false, true, false}, true
	case '┐', '┓', '╗':
		return {false, true, true, false, false}, true
	case '└', '┗', '╚':
		return {true, false, false, true, false}, true
	case '┘', '┛', '╝':
		return {true, false, true, false, false}, true
	case '├', '┣', '╠':
		return {true, true, false, true, false}, true
	case '┤', '┫', '╣':
		return {true, true, true, false, false}, true
	case '┬', '┳', '╦':
		return {false, true, true, true, false}, true
	case '┴', '┻', '╩':
		return {true, false, true, true, false}, true
	case '┼', '╋', '╬':
		return {true, true, true, true, false}, true
	}
	return {}, false
}

@(private)
box_drawing_thickness :: proc(cell_w, line_h: f32) -> f32 {
	thickness := (min(cell_w, line_h) + 3) / 4
	if thickness < 1 {
		return 1
	}
	if thickness > 2 {
		return 2
	}
	return thickness
}

// Quarter-circle stroke (Konsole geometry). Screen y grows down; angles match Qt
// (0° east, CCW): samples along the arc with overlapping thickness squares.
@(private)
draw_box_drawing_arc_stroke :: proc(
	a: ^App,
	arc_cx, arc_cy, radius, thickness: f32,
	start_deg, span_deg: f32,
	color: shell.Color,
) {
	if radius < 0.5 || thickness < 1 {
		return
	}
	samples := max(int(math.ceil(radius * abs(span_deg) / 90 * 10)), 8)
	half := thickness / 2
	for i in 0 ..= samples {
		t := f32(i) / f32(samples)
		deg := start_deg + span_deg * t
		rad := deg * math.PI / 180
		px := arc_cx + radius * math.cos(rad)
		py := arc_cy - radius * math.sin(rad)
		shell.fill_rect(&a.shell, px - half, py - half, thickness, thickness, color)
	}
}

@(private)
draw_box_drawing_cell :: proc(
	a: ^App,
	x, y, cell_w, line_h: f32,
	color: shell.Color,
	segs: Box_Drawing_Segments,
) {
	width := max(cell_w, f32(1))
	height := max(line_h, f32(1))
	thickness := box_drawing_thickness(width, height)
	half := thickness / 2
	cx := x + width / 2
	cy := y + height / 2

	if segs.rounded {
		// Radius ~3/8 cell (Konsole). Arms stop at the arc join so corners stay soft.
		r := min(width, height) * 0.375
		if r < 1 {
			r = 1
		}
		if segs.down {
			h := y + height - (cy + r)
			if h >= 1 {
				shell.fill_rect(&a.shell, cx - half, cy + r, thickness, h, color)
			}
		}
		if segs.up {
			h := (cy - r) - y
			if h >= 1 {
				shell.fill_rect(&a.shell, cx - half, y, thickness, h, color)
			}
		}
		if segs.right {
			w := x + width - (cx + r)
			if w >= 1 {
				shell.fill_rect(&a.shell, cx + r, cy - half, w, thickness, color)
			}
		}
		if segs.left {
			w := (cx - r) - x
			if w >= 1 {
				shell.fill_rect(&a.shell, x, cy - half, w, thickness, color)
			}
		}
		// Arc centers sit toward the cell interior; quarter faces the outer corner.
		switch {
		case segs.down && segs.right: // ╭
			draw_box_drawing_arc_stroke(a, cx + r, cy + r, r, thickness, 90, 90, color)
		case segs.down && segs.left: // ╮
			draw_box_drawing_arc_stroke(a, cx - r, cy + r, r, thickness, 0, 90, color)
		case segs.up && segs.left: // ╯
			draw_box_drawing_arc_stroke(a, cx - r, cy - r, r, thickness, 270, 90, color)
		case segs.up && segs.right: // ╰
			draw_box_drawing_arc_stroke(a, cx + r, cy - r, r, thickness, 180, 90, color)
		}
		return
	}

	if segs.up || segs.down {
		start_y := y if segs.up else cy - half
		end_y := y + height if segs.down else cy + thickness - half
		h := end_y - start_y
		if h < 1 {
			h = 1
		}
		shell.fill_rect(&a.shell, cx - half, start_y, thickness, h, color)
	}
	if segs.left || segs.right {
		start_x := x if segs.left else cx - half
		end_x := x + width if segs.right else cx + thickness - half
		w := end_x - start_x
		if w < 1 {
			w = 1
		}
		shell.fill_rect(&a.shell, start_x, cy - half, w, thickness, color)
	}
}

// Resolves SGR colours. `bg_visible` is false for the default background (NamedColor::Background
// in Rust) so the editor pane surface shows through; inverse always paints a background.
@(private)
terminal_cell_colors :: proc(
	cell: pty.Cell,
	default_fg, default_bg: shell.Color,
) -> (
	fg, bg: shell.Color,
	bg_visible: bool,
) {
	fg = ansi_shell_color(cell.fg, default_fg)
	bg = ansi_shell_color(cell.bg, default_bg)
	bg_visible = cell.bg != pty.COLOR_DEFAULT
	if .Bold in cell.attr && cell.fg < 8 {
		fg = ansi_shell_color(cell.fg + 8, default_fg)
	}
	if .Inverse in cell.attr {
		fg, bg = bg, fg
		bg_visible = true
	}
	return
}

// xterm 16-color cube; COLOR_DEFAULT uses the theme fallback.
@(private)
ansi_shell_color :: proc(c: pty.Color, fallback: shell.Color) -> shell.Color {
	if c == pty.COLOR_DEFAULT {
		return fallback
	}
	if pty.is_rgb(c) {
		return {u8(u32(c) >> 16), u8(u32(c) >> 8), u8(u32(c)), 0xff}
	}
	if c >= 16 && c <= 231 {
		// xterm 6x6x6 cube.
		LEVELS := [6]u8{0x00, 0x5f, 0x87, 0xaf, 0xd7, 0xff}
		i := int(c) - 16
		return {LEVELS[i / 36], LEVELS[(i / 6) % 6], LEVELS[i % 6], 0xff}
	}
	if c >= 232 && c <= 255 {
		v := u8(8 + (int(c) - 232) * 10)
		return {v, v, v, 0xff}
	}
	switch u8(c) {
	case 0:
		return {0x00, 0x00, 0x00, 0xff}
	case 1:
		return {0xcd, 0x00, 0x00, 0xff}
	case 2:
		return {0x00, 0xcd, 0x00, 0xff}
	case 3:
		return {0xcd, 0xcd, 0x00, 0xff}
	case 4:
		return {0x00, 0x00, 0xee, 0xff}
	case 5:
		return {0xcd, 0x00, 0xcd, 0xff}
	case 6:
		return {0x00, 0xcd, 0xcd, 0xff}
	case 7:
		return {0xe5, 0xe5, 0xe5, 0xff}
	case 8:
		return {0x7f, 0x7f, 0x7f, 0xff}
	case 9:
		return {0xff, 0x00, 0x00, 0xff}
	case 10:
		return {0x00, 0xff, 0x00, 0xff}
	case 11:
		return {0xff, 0xff, 0x00, 0xff}
	case 12:
		return {0x5c, 0x5c, 0xff, 0xff}
	case 13:
		return {0xff, 0x00, 0xff, 0xff}
	case 14:
		return {0x00, 0xff, 0xff, 0xff}
	case 15:
		return {0xff, 0xff, 0xff, 0xff}
	}
	return fallback
}

@(private)
draw_focused_buffer_unwrapped :: proc(a: ^App, focused: ^model.Buffer) {
	cursor_line, cursor_col, has_cursor := pane_cursor(a)
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	width, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	limit_y := height - status_h
	scroll := focused.scroll_line
	page := visible_page_lines(a)
	total_lines := buffer.line_count(&focused.text)
	gutter := gutter_layout(a, scroll, page, total_lines, focused.kind)
	text_x := gutter.text_x
	show_gutter := focused.kind != .Terminal && focused.kind != .Rex
	diags := frame_diagnostics(a, focused)
	paren := editor.show_paren_match(&a.editor) if a.drawing_focused_pane else {}
	pretty := editor.markdown_pretty_paint_begin(&a.editor, focused, context.temp_allocator)
	defer editor.markdown_pretty_paint_end(&pretty)

	sel_color := theme_color(a, "ui.selection", shell.DEFAULT_PICKER_SEL)
	flash := yank_flash_color(a, focused, sel_color)
	oil := focused.kind == .Directory
	y := MARGIN
	caret_y := MARGIN
	pane_text_w := int(max(width - text_x - MARGIN, 1))
	for row in scroll ..< total_lines {
		if y + line_step(a) > limit_y {
			break
		}
		line, line_start, ok := visible_line_text(&focused.text, row)
		if !ok {
			break
		}
		if draw_debug_stopped_band(a, focused, row, y, width) {
		} else if has_cursor && row == cursor_line {
			ui.row_band(&a.ui, 0, y, width, a.ui.style.current_line)
		}
		if has_cursor && row == cursor_line {
			caret_y = y
		}
		if show_gutter {
			draw_gutter_row(a, focused, gutter, row, cursor_line, has_cursor, y)
		}
		line_x := text_x
		row_fg := oil_line_color(a, line, fg) if oil else fg
		if oil {
			line_x = draw_oil_icon(a, line, text_x, y, row_fg)
		}
		if image, img_ok := editor.markdown_pretty_line_image(pretty, row); img_ok {
			rows := draw_markdown_pretty_image(a, image, line_x, y, pane_text_w, row_fg)
			draw_line_diagnostics(a, diags, row, line, 0, len(line), line_x, y, true)
			y += f32(rows) * line_step(a)
			continue
		}
		paint_line, pretty_spans, pretty_ok := editor.markdown_pretty_paint_line_colored(
			pretty,
			focused,
			row,
			line,
			line_start,
			context.temp_allocator,
		)
		if sc, ec, sel_ok := editor.selection_display_cols(&a.editor, &focused.text, row, line); sel_ok {
			draw_selection_highlight(a, line_x, y, sc, ec, sel_color)
		}
		if flash.a > 0 {
			if fs, fe, flash_ok := editor.yank_flash_display_cols(&a.editor, &focused.text, row, line); flash_ok {
				draw_selection_highlight(a, line_x, y, fs, fe, flash)
			}
		}
		draw_paren_match(a, paren, line, line_start, 0, len(line), line_x, y)
		if pretty_ok {
			if len(pretty_spans) > 0 {
				draw_spans_line(a, paint_line, 0, line_x, y, row_fg, pretty_spans)
			} else if len(paint_line) > 0 {
				draw_plain_line(a, paint_line, line_x, y, row_fg)
			}
		} else if focused.highlight_active {
			draw_highlighted_line(a, focused, line, line_start, line_x, y, row_fg)
		} else {
			draw_plain_line(a, line, line_x, y, row_fg)
		}
		draw_line_diagnostics(a, diags, row, line, 0, len(line), line_x, y, true)
		y += line_step(a)
	}

	if has_cursor && cursor_line >= scroll && cursor_line < total_lines {
		display_col := 0
		caret_ch := " "
		line_x := text_x
		if line, _, ok := visible_line_text(&focused.text, cursor_line); ok {
			display_col = byte_col_to_display(line, cursor_col)
			caret_ch = display_char_at_byte(line, cursor_col, context.temp_allocator)
			if oil {
				line_x = text_x + 2 * glyph_w(a)
			}
		}
		cx := line_x + f32(display_col) * glyph_w(a)
		draw_caret(a, cx, caret_y, caret_ch)
		draw_inline_ghost(a, cx + glyph_w(a), caret_y)
	}
}

@(private)
draw_inline_ghost :: proc(a: ^App, x, y: f32) {
	ghost := a.editor.inline_ghost
	if len(ghost) == 0 || a.editor.autocomplete.open {
		return
	}
	color := theme_color_first(a, {"ui.ghost-text", "ui.modeline.muted"}, shell.DEFAULT_FOREGROUND)
	shell.draw_text(&a.shell, x, y, ghost, color)
}

// Paints a Pretty inline image (or loading/error placeholder). Returns visual rows occupied.
@(private)
draw_markdown_pretty_image :: proc(
	a: ^App,
	image: markdown.Image,
	x, y: f32,
	pane_width_px: int,
	fg: shell.Color,
) -> int {
	max_rows := editor.markdown_pretty_image_max_rows(&a.editor)
	max_bytes := editor.markdown_pretty_image_max_bytes(&a.editor)
	step := line_step(a)
	texture, tw, th, status := markdown_pretty_image_texture(a, image, max_bytes)
	if texture == nil {
		if len(status) == 0 {
			status = "image unavailable"
		}
		icon := sdk.MD_IMAGE if image.kind != .Unsupported else sdk.MD_IMAGE_BROKEN
		if image.kind == .Https {
			icon = sdk.MD_IMAGE
		}
		draw_plain_line(a, fmt.tprintf("%s %s", icon, status), x, y, fg)
		return 1
	}
	rows := editor.markdown_pretty_image_rows(int(tw), int(th), pane_width_px, int(step), max_rows)
	vh := f32(rows) * step
	vw := f32(max(pane_width_px, 1))
	_ = shell.draw_texture_zoomed(&a.shell, texture, tw, th, x, y, vw, vh, 1)
	return rows
}

@(private)
markdown_pretty_image_texture :: proc(
	a: ^App,
	image: markdown.Image,
	max_bytes: int,
) -> (texture: ^sdl.Texture, w, h: f32, status: string) {
	switch image.kind {
	case .None:
		return nil, 0, 0, ""
	case .Unsupported:
		return nil, 0, 0, fmt.tprintf("unsupported image source: %s", image.dest)
	case .Https:
		// Lean: local + data URLs blit now; remote fetch stays a follow-up.
		return nil, 0, 0, "https image pending"
	case .Local:
		if len(image.dest) == 0 {
			return nil, 0, 0, "missing image path"
		}
		if info, err := os.stat(image.dest, context.temp_allocator); err == nil && int(info.size) > max_bytes {
			return nil, 0, 0, "local image exceeds size limit"
		}
		texture, w, h = shell.file_texture(&a.shell, image.dest)
		if texture == nil {
			return nil, 0, 0, fmt.tprintf("failed to load %s", image.dest)
		}
		return texture, w, h, ""
	case .Data:
		payload := image.dest
		if comma := strings.index_byte(payload, ','); comma >= 0 {
			payload = payload[comma + 1:]
		} else {
			return nil, 0, 0, "invalid data URL"
		}
		decoded, err := base64.decode(strings.trim_space(payload), allocator = context.temp_allocator)
		if err != nil {
			return nil, 0, 0, "invalid data URL"
		}
		if len(decoded) > max_bytes {
			return nil, 0, 0, "data URL image exceeds size limit"
		}
		key := fmt.tprintf("data:%s", image.dest[:min(len(image.dest), 64)])
		texture, w, h = shell.bytes_texture(&a.shell, key, decoded)
		if texture == nil {
			return nil, 0, 0, "failed to decode data URL"
		}
		return texture, w, h, ""
	}
	return nil, 0, 0, ""
}

@(private)
draw_focused_buffer_wrapped :: proc(a: ^App, focused: ^model.Buffer) {
	cursor_line, cursor_col, has_cursor := pane_cursor(a)
	fg := theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND)
	width, height := shell.output_size(&a.shell)
	status_h := line_step(a) + 4
	limit_y := height - status_h
	scroll := focused.scroll_line
	page := visible_page_lines(a)
	total_lines := buffer.line_count(&focused.text)
	gutter := gutter_layout(a, scroll, page, total_lines, focused.kind)
	text_x := gutter.text_x
	show_gutter := focused.kind != .Terminal && focused.kind != .Rex
	wrap_cols := editor.wrap_columns_for_width(width, glyph_w(a), text_x)
	diags := frame_diagnostics(a, focused)
	paren := editor.show_paren_match(&a.editor) if a.drawing_focused_pane else {}
	pretty := editor.markdown_pretty_paint_begin(&a.editor, focused, context.temp_allocator)
	defer editor.markdown_pretty_paint_end(&pretty)

	segs: [dynamic]editor.Wrap_Segment
	segs.allocator = context.temp_allocator

	sel_color := theme_color(a, "ui.selection", shell.DEFAULT_PICKER_SEL)
	flash := yank_flash_color(a, focused, sel_color)
	oil := focused.kind == .Directory
	y := MARGIN
	visual_row := 0
	cursor_visual := -1
	cursor_display_col := 0
	cursor_caret_ch := " "
	cursor_line_x := text_x
	pane_text_w := int(max(width - text_x - MARGIN, 1))
	for row in scroll ..< total_lines {
		if y + line_step(a) > limit_y {
			break
		}
		line, line_start_byte, ok := visible_line_text(&focused.text, row)
		if !ok {
			break
		}
		if image, img_ok := editor.markdown_pretty_line_image(pretty, row); img_ok {
			if draw_debug_stopped_band(a, focused, row, y, width) {
			} else if has_cursor && row == cursor_line {
				ui.row_band(&a.ui, 0, y, width, a.ui.style.current_line)
			}
			if has_cursor && row == cursor_line {
				cursor_visual = visual_row
				cursor_display_col = 0
				cursor_caret_ch = " "
				cursor_line_x = text_x
			}
			if show_gutter {
				draw_gutter_row(a, focused, gutter, row, cursor_line, has_cursor, y)
			}
			row_fg := oil_line_color(a, line, fg) if oil else fg
			rows := draw_markdown_pretty_image(a, image, text_x, y, pane_text_w, row_fg)
			draw_line_diagnostics(a, diags, row, line, 0, len(line), text_x, y, true)
			y += f32(rows) * line_step(a)
			visual_row += rows
			continue
		}
		paint_line, pretty_spans, pretty_ok := editor.markdown_pretty_paint_line_colored(
			pretty,
			focused,
			row,
			line,
			line_start_byte,
			context.temp_allocator,
		)
		wrap_src := paint_line if pretty_ok else line
		clear(&segs)
		editor.wrap_line_with_continuation(wrap_src, wrap_cols, &segs)
		line_sel_start, line_sel_end, line_sel_ok :=
			editor.selection_display_cols(&a.editor, &focused.text, row, line)
		flash_start, flash_end, flash_ok := 0, 0, false
		if flash.a > 0 {
			flash_start, flash_end, flash_ok = editor.yank_flash_display_cols(&a.editor, &focused.text, row, line)
		}
		for seg, seg_i in segs {
			if y + line_step(a) > limit_y {
				break
			}
			if draw_debug_stopped_band(a, focused, row, y, width) {
			} else if has_cursor && row == cursor_line {
				ui.row_band(&a.ui, 0, y, width, a.ui.style.current_line)
			}
			if show_gutter && seg_i == 0 {
				draw_gutter_row(a, focused, gutter, row, cursor_line, has_cursor, y)
			}
			line_x := text_x
			row_fg := oil_line_color(a, line, fg) if oil else fg
			if oil && seg_i == 0 {
				line_x = draw_oil_icon(a, line, text_x, y, row_fg)
			} else if oil {
				line_x = text_x + 2 * glyph_w(a)
			}
			if !pretty_ok && line_sel_ok {
				seg_abs_start := byte_col_to_display(line, seg.start_byte)
				seg_abs_end := byte_col_to_display(line, seg.end_byte)
				clip_start := max(line_sel_start, seg_abs_start)
				clip_end := min(line_sel_end, seg_abs_end)
				if clip_start < clip_end {
					draw_selection_highlight(
						a,
						line_x,
						y,
						clip_start - seg_abs_start,
						clip_end - seg_abs_start,
						sel_color,
					)
				}
			}
			if !pretty_ok && flash_ok {
				seg_abs_start := byte_col_to_display(line, seg.start_byte)
				seg_abs_end := byte_col_to_display(line, seg.end_byte)
				// The last segment owns the cell past the line end (a yanked newline).
				if seg_i == len(segs) - 1 {
					seg_abs_end = max(seg_abs_end, flash_end)
				}
				clip_start := max(flash_start, seg_abs_start)
				clip_end := min(flash_end, seg_abs_end)
				if clip_start < clip_end {
					draw_selection_highlight(a, line_x, y, clip_start - seg_abs_start, clip_end - seg_abs_start, flash)
				}
			}
			piece := wrap_src[seg.start_byte:seg.end_byte]
			if !pretty_ok {
				draw_paren_match(a, paren, line, line_start_byte, seg.start_byte, seg.end_byte, line_x, y)
			}
			if pretty_ok {
				if len(pretty_spans) > 0 {
					draw_spans_line(a, piece, seg.start_byte, line_x, y, row_fg, pretty_spans)
				} else if len(piece) > 0 {
					draw_plain_line(a, piece, line_x, y, row_fg)
				}
			} else if focused.highlight_active {
				draw_highlighted_line(a, focused, piece, line_start_byte + seg.start_byte, line_x, y, row_fg)
			} else {
				draw_plain_line(a, piece, line_x, y, row_fg)
			}
			if !pretty_ok {
				draw_line_diagnostics(
					a,
					diags,
					row,
					line,
					seg.start_byte,
					seg.end_byte,
					line_x,
					y,
					seg_i == len(segs) - 1,
				)
			}
			if has_cursor && row == cursor_line {
				caret_src := wrap_src
				rune_col := editor.rune_index_for_byte(caret_src, cursor_col if !pretty_ok else min(cursor_col, len(caret_src)))
				if editor.segment_index_for_rune(segs[:], rune_col) == seg_i {
					cursor_visual = visual_row
					cursor_display_col = editor.segment_display_col_for_byte(caret_src, seg, cursor_col if !pretty_ok else min(cursor_col, len(caret_src)))
					cursor_caret_ch = display_char_at_byte(caret_src, cursor_col if !pretty_ok else min(cursor_col, len(caret_src)), context.temp_allocator)
					cursor_line_x = line_x
				}
			}
			y += line_step(a)
			visual_row += 1
		}
	}

	if has_cursor && cursor_visual >= 0 {
		cx := cursor_line_x + f32(cursor_display_col) * glyph_w(a)
		cy := MARGIN + f32(cursor_visual) * line_step(a)
		draw_caret(a, cx, cy, cursor_caret_ch)
		draw_inline_ghost(a, cx + glyph_w(a), cy)
	}
}

// Theme color for an oil listing line (icon + name share the oil.* token).
@(private)
oil_line_color :: proc(a: ^App, line: string, fallback: shell.Color) -> shell.Color {
	is_dir := strings.has_suffix(line, "/")
	name := strings.trim_right(line, "/")
	token := editor.oil_entry_theme_token(name, is_dir)
	return theme_color(a, token, fallback)
}

// Draw-time oil seti icon: one cell + gap before the listing name. Returns text origin.
@(private)
draw_oil_icon :: proc(a: ^App, line: string, text_x, y: f32, color: shell.Color) -> f32 {
	cw := glyph_w(a)
	is_dir := strings.has_suffix(line, "/")
	name := strings.trim_right(line, "/")
	icon: string
	if is_dir {
		icon = editor.oil_directory_icon(name)
	} else {
		icon = editor.oil_file_icon(name)
	}
	r, _ := utf8.decode_rune_in_string(icon)
	shell.draw_cell_glyph(&a.shell, text_x, y, r, color)
	return text_x + 2 * cw
}

// `ui.yank-flash` (else the selection colour) faded by how far the Yank Flash on `pane` has run;
// alpha 0 when there is none.
@(private)
yank_flash_color :: proc(a: ^App, pane: ^model.Buffer, fallback: shell.Color) -> shell.Color {
	strength := editor.yank_flash_strength(&a.editor, &pane.text)
	if strength <= 0 {
		return {}
	}
	c := theme_color(a, "ui.yank-flash", fallback)
	c.a = u8(f32(c.a) * strength)
	return c
}

// Paints Visual selection (char / line / block) as a `ui.selection` backdrop under the glyphs.
@(private)
draw_selection_highlight :: proc(
	a: ^App,
	text_x, y: f32,
	start_col, end_col: int,
	color: shell.Color,
) {
	if end_col <= start_col {
		return
	}
	x := text_x + f32(start_col) * glyph_w(a)
	ui.row_band(&a.ui, x, y, f32(end_col - start_col) * glyph_w(a), color)
}

caret_shape :: proc(a: ^App) -> ui.Caret_Shape {
	if editor.mode(&a.editor) == .Insert {
		return .Bar
	}
	return .Block
}

// `ui.cursor.insert` / `ui.cursor.normal` fall back to `ui.cursor`.
@(private)
caret_color :: proc(a: ^App, shape: ui.Caret_Shape) -> shell.Color {
	base := theme_color(a, "ui.cursor", shell.DEFAULT_CURSOR)
	if shape == .Bar {
		return theme_color(a, "ui.cursor.insert", base)
	}
	return theme_color(a, "ui.cursor.normal", base)
}

@(private)
draw_caret :: proc(a: ^App, cx, cy: f32, caret_ch: string) {
	shape := caret_shape(a)
	ui.caret(&a.ui, cx, cy, shape, caret_color(a, shape), caret_ch, theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND))
}

// Visible line `row` via line index + text_slice (temp allocator; no full-buffer copy).
@(private)
visible_line_text :: proc(b: ^buffer.Buffer, row: int) -> (line: string, start: int, ok: bool) {
	start = buffer.offset_of_line(b, row)
	if start < 0 {
		return "", -1, false
	}
	end := buffer.line_end(b, start)
	line, ok = buffer.text_slice(b, start, end, context.temp_allocator)
	return line, start, ok
}

@(private)
PICKER_PREVIEW_MIN_CONTENT_WIDTH :: f32(420)
// Rust `user/picker.rs` SPLIT_FRACTION default.
PICKER_PREVIEW_SPLIT :: f32(0.5)

// List-band geometry shared by paint and mouse hit-test (click on a row accepts).
Picker_List_Geom :: struct {
	panel_x, panel_y, panel_w, panel_h: f32,
	list_top, list_bottom, list_width:  f32,
	content_left:                       f32,
	page:                               int,
}

@(private)
picker_list_geom :: proc(a: ^App) -> Picker_List_Geom {
	width, height := shell.output_size(&a.shell)
	g: Picker_List_Geom
	g.panel_x = PICKER_MARGIN
	g.panel_y = PICKER_MARGIN
	g.panel_w = width - 2 * PICKER_MARGIN
	g.panel_h = height - 2 * PICKER_MARGIN - (line_step(a) + 4)
	if g.panel_w < 200 {
		g.panel_w = width - 16
		g.panel_x = 8
	}
	if g.panel_h < 120 {
		g.panel_h = height / 2
		g.panel_y = 24
	}
	g.list_top = g.panel_y + MARGIN + 2 * line_step(a)
	g.list_bottom = g.panel_y + g.panel_h - MARGIN
	g.page = int((g.list_bottom - g.list_top) / line_step(a))
	if g.page < 1 {
		g.page = 1
	}
	g.content_left = g.panel_x + MARGIN
	content_width := g.panel_w - 2 * MARGIN
	g.list_width = content_width
	show_preview := editor.picker_shows_preview(&a.editor)
	preview_text := editor.picker_preview_text(&a.editor)
	if show_preview && len(preview_text) > 0 && content_width >= 2 {
		gap := f32(18)
		usable := content_width - gap
		if usable >= 280 + 240 {
			g.list_width = clamp(usable * PICKER_PREVIEW_SPLIT, 280, usable - 240)
		} else {
			g.list_width = clamp(usable * PICKER_PREVIEW_SPLIT, 1, usable - 1)
		}
		preview_w := usable - g.list_width
		if preview_w <= 0 || g.list_width <= 0 {
			g.list_width = content_width
		}
	}
	return g
}

// Filtered row under (`x`, `y`), if the pointer is on a non-divider list row.
picker_row_at :: proc(a: ^App, x, y: f32) -> (index: int, ok: bool) {
	if !editor.picker_open(&a.editor) {
		return -1, false
	}
	g := picker_list_geom(a)
	if x < g.content_left || x > g.content_left + g.list_width {
		return -1, false
	}
	if y < g.list_top || y >= g.list_bottom {
		return -1, false
	}
	step := line_step(a)
	if step <= 0 {
		return -1, false
	}
	scroll := editor.picker_scroll(&a.editor)
	rows := editor.picker_rows(&a.editor)
	row_y := g.list_top
	for row_i in scroll ..< len(rows) {
		if row_y + step > g.list_bottom {
			break
		}
		if y >= row_y && y < row_y + step {
			if rows[row_i].divider {
				return -1, false
			}
			return row_i, true
		}
		row_y += step
	}
	return -1, false
}

// Window point at the middle of filtered row `index` (Plays aim clicks with it).
picker_row_point :: proc(a: ^App, index: int) -> (x, y: f32, ok: bool) {
	if !editor.picker_open(&a.editor) {
		return 0, 0, false
	}
	rows := editor.picker_rows(&a.editor)
	if index < 0 || index >= len(rows) || rows[index].divider {
		return 0, 0, false
	}
	g := picker_list_geom(a)
	editor.picker_set_page_size(&a.editor, g.page)
	scroll := editor.picker_scroll(&a.editor)
	if index < scroll {
		return 0, 0, false
	}
	step := line_step(a)
	row_y := g.list_top + f32(index - scroll) * step
	if row_y + step > g.list_bottom {
		return 0, 0, false
	}
	return g.content_left + g.list_width * 0.5, row_y + step * 0.5, true
}

draw_picker :: proc(a: ^App, focused: ^model.Buffer) {
	c := &a.ui
	p := c.style.picker
	fg, muted := p.foreground, p.muted
	g := picker_list_geom(a)
	panel_x, panel_y, panel_w := g.panel_x, g.panel_y, g.panel_w
	list_top, list_bottom, list_width := g.list_top, g.list_bottom, g.list_width
	content_left := g.content_left

	ui.scrim(c)
	ui.panel(c, {panel_x, panel_y, panel_w, g.panel_h}, p)

	title := "picker"
	if workspace := model.active_workspace(&a.editor.model); workspace != nil && len(workspace.popup.title) > 0 {
		title = workspace.popup.title
	}
	ui.text(c, panel_x + MARGIN, panel_y + MARGIN, title, fg)
	query_y := panel_y + MARGIN + c.style.line_h
	query_bg := theme_color_first(a, {"ui.input.background", "ui.picker.background"}, p.background)
	query_fg := theme_color_first(a, {"ui.input.foreground", "ui.picker.foreground"}, fg)
	ui.fill(c, {panel_x + MARGIN, query_y, panel_w - 2 * MARGIN, c.style.line_h}, query_bg)
	query_line := strings.concatenate({"> ", editor.picker_query(&a.editor)}, context.temp_allocator)
	ui.text(c, panel_x + MARGIN, query_y, query_line, query_fg)

	editor.refresh_picker_preview(&a.editor)

	rows := editor.picker_rows(&a.editor)
	selected := editor.picker_selected_index(&a.editor)
	scroll := min(editor.picker_scroll(&a.editor), len(rows))
	editor.picker_set_page_size(&a.editor, g.page)

	cw := c.style.cell_w
	content_width := panel_w - 2 * MARGIN
	preview_x: f32
	preview_w: f32
	preview_text := editor.picker_preview_text(&a.editor)
	stub_preview := content_width < PICKER_PREVIEW_MIN_CONTENT_WIDTH
	show_preview := editor.picker_shows_preview(&a.editor) && len(preview_text) > 0 && list_width < content_width
	if show_preview {
		gap := f32(18)
		preview_w = content_width - gap - list_width
		preview_x = content_left + list_width + gap
		if preview_w > 0 {
			ui.vline(c, preview_x - gap * 0.5, list_top, list_bottom - list_top, p.border)
		} else {
			show_preview = false
		}
	}

	// The list band spans the list pane; paths are pre-shrunk so they never bleed into preview.
	list_rect := Rect{content_left - ui.LIST_PAD_X / 2, list_top, list_width + ui.LIST_PAD_X, list_bottom - list_top}
	label_room := list_width - ui.LIST_PAD_X
	visible := rows[scroll:]
	items := make([]ui.List_Row, min(len(visible), g.page), context.temp_allocator)
	for &item, i in items {
		row := visible[i]
		if row.divider {
			item.divider = true
			continue
		}
		room := label_room
		if len(row.icon) > 0 {
			item.icon, _ = utf8.decode_rune_in_string(row.icon)
			item.icon_color = theme_color(a, editor.oil_entry_theme_token(row.path if len(row.path) > 0 else row.label, false), fg)
			room -= ui.LIST_ICON_COLS * cw
		}
		item.label = ui.truncate_label(row.label, max(ui.cols_in(c, room), 1), context.temp_allocator)
	}
	ui.list(c, list_rect, items, selected - scroll, p)

	if show_preview {
		draw_picker_preview_pane(
			a,
			preview_text,
			editor.picker_preview_spans(&a.editor),
			preview_x,
			list_top,
			preview_w,
			list_bottom - list_top,
			fg,
			muted,
			stub_preview,
		)
	}
}

@(private)
draw_picker_preview_pane :: proc(
	a: ^App,
	preview: string,
	spans: []model.Highlight_Span,
	x, y, w, h: f32,
	fg, muted: shell.Color,
	stub: bool,
) {
	step := line_step(a)
	if stub {
		draw_plain_line(a, "Preview unavailable (narrow window)", x, y, muted)
		return
	}
	max_rows := max(int(h / max(step, 1)), 1)
	lines := picker_preview_visible_lines(preview, max_rows, context.temp_allocator)
	preview_cols := max(int(w / max(glyph_w(a), 1)), 1)
	row_y := y
	search_from := 0
	for line in lines {
		line_start := 0
		if rel := strings.index(preview[search_from:], line); rel >= 0 {
			line_start = search_from + rel
			search_from = line_start + len(line)
			if search_from < len(preview) && preview[search_from] == '\n' {
				search_from += 1
			}
		}
		visible := ui.clip_cols(line, preview_cols)
		if len(spans) > 0 {
			draw_spans_line(a, visible, line_start, x, row_y, fg, spans)
		} else {
			draw_plain_line(a, visible, x, row_y, fg)
		}
		row_y += step
		if row_y + step > y + h {
			break
		}
	}
}

// Windows the preview around a `> NNNN` target marker (Rust picker_preview_lines).
@(private)
picker_preview_visible_lines :: proc(preview: string, max_lines: int, allocator := context.allocator) -> []string {
	raw := strings.split_lines(preview, allocator)
	if len(raw) == 0 {
		return raw
	}
	// Drop trailing empty from final newline.
	if len(raw) > 0 && len(raw[len(raw) - 1]) == 0 {
		raw = raw[:len(raw) - 1]
	}
	if len(raw) <= max_lines {
		return raw
	}
	target := -1
	for line, i in raw {
		if preview_target_marker(line) {
			target = i
			break
		}
	}
	if target < 0 {
		return raw[:max_lines]
	}
	pin_header := target > 0 && !preview_context_line(raw[0])
	body_origin := 1 if pin_header else 0
	body_slots := max_lines - body_origin
	if body_slots <= 0 {
		out := make([]string, 1, allocator)
		out[0] = raw[target]
		return out
	}
	start := max(target - body_slots / 2, body_origin)
	end := min(start + body_slots, len(raw))
	if end - start < body_slots {
		start = max(end - body_slots, body_origin)
	}
	n := (1 if pin_header else 0) + (end - start)
	out := make([]string, n, allocator)
	i := 0
	if pin_header {
		out[0] = raw[0]
		i = 1
	}
	for j in start ..< end {
		out[i] = raw[j]
		i += 1
	}
	return out
}

@(private)
preview_target_marker :: proc(line: string) -> bool {
	return strings.has_prefix(line, ">") && preview_context_line(line)
}

@(private)
preview_context_line :: proc(line: string) -> bool {
	if len(line) < 7 {
		return false
	}
	if line[0] != '>' && line[0] != ' ' {
		return false
	}
	if line[1] != ' ' || line[6] != ' ' {
		return false
	}
	has_digit := false
	for b in line[2:6] {
		if b >= '0' && b <= '9' {
			has_digit = true
		} else if b != ' ' {
			return false
		}
	}
	return has_digit
}

// Left-edge layout of the text area: fringe, fixed line-number gutter, then text.
// Matches Rust `buffer_text` / `wrap_columns_for_width_with_fringe`: left pad 12, one fringe
// cell, then five cells for numbers (`{:>4}` plus slack). Width is constant so scrolling
// past 99/100 (or any digit boundary) never shifts the text column.
Gutter_Layout :: struct {
	// Digits used to right-align the line number label (Rust `{:>4}`).
	digits:   int,
	gutter_x: f32,
	gutter_w: f32,
	fringe_x: f32,
	fringe_w: f32,
	text_x:   f32,
}

// Git fringe: thin bar drawn inside the fringe cell.
FRINGE_BAR_W :: f32(3)
FRINGE_GAP :: f32(3)

// Rust parity: `rect.x() + 12`, `fringe` = 1 cell, `line_number_width` = 5 cells.
GUTTER_LEFT_PAD :: f32(12)
LINE_NUMBER_DIGITS :: 4
LINE_NUMBER_CELLS :: 5

// Fixed gutter geometry (Rust parity). `scroll` / `page` / `total_lines` are unused for width —
// kept so call sites stay stable. Terminal buffers use no gutter — full width for the VT grid.
@(private)
gutter_layout :: proc(
	a: ^App,
	scroll, page, total_lines: int,
	kind: model.Buffer_Kind = .Scratch,
) -> Gutter_Layout {
	_ = scroll
	_ = page
	_ = total_lines
	// Terminal / Rex VT grid: no line-number gutter. Oil/Directory keeps the normal gutter (Rust).
	if kind == .Terminal || kind == .Rex {
		return {
			digits = 0,
			gutter_x = GUTTER_LEFT_PAD,
			gutter_w = 0,
			fringe_x = GUTTER_LEFT_PAD,
			fringe_w = 0,
			text_x = GUTTER_LEFT_PAD,
		}
	}
	cw := glyph_w(a)
	fringe_w := cw
	gutter_w := f32(LINE_NUMBER_CELLS) * cw
	fringe_x := GUTTER_LEFT_PAD
	gutter_x := fringe_x + fringe_w
	return {
		digits = LINE_NUMBER_DIGITS,
		gutter_x = gutter_x,
		gutter_w = gutter_w,
		fringe_x = fringe_x,
		fringe_w = fringe_w,
		text_x = gutter_x + gutter_w,
	}
}

// The line number shown for `row`: absolute normally; with `relative_line_numbers`, distance
// from the cursor line, keeping the absolute number on the cursor line itself.
@(private)
gutter_number :: proc(row, cursor_line: int, has_cursor, relative: bool) -> int {
	if relative && has_cursor && row != cursor_line {
		return abs(row - cursor_line)
	}
	return row + 1
}

// Full-width wash for the DAP stopped line (`ui.debug.stopped`). True when this row is the stop.
@(private)
draw_debug_stopped_band :: proc(a: ^App, b: ^model.Buffer, row: int, y, width: f32) -> bool {
	_, stopped := editor.debug_line_marks(&a.editor, b, row)
	if !stopped {
		return false
	}
	ui.row_band(
		&a.ui,
		0,
		y,
		width,
		theme_color(a, "ui.debug.stopped", shell.Color{0x5a, 0x4a, 0x10, 0xff}),
	)
	return true
}

// Draws the line number and git fringe bar for buffer line `row` at screen `y`.
@(private)
draw_gutter_row :: proc(
	a: ^App,
	b: ^model.Buffer,
	g: Gutter_Layout,
	row, cursor_line: int,
	has_cursor: bool,
	y: f32,
) {
	step := line_step(a)
	if gutter_bg, ok := optional_theme_color(a, "ui.gutter"); ok {
		shell.fill_rect(&a.shell, 0, y - 1, g.text_x, step + 2, gutter_bg)
	}
	// Debugging: breakpoint dots live in the gutter; the stopped-line wash is full-width (draw_debug_stopped_band).
	if breakpoint, _ := editor.debug_line_marks(&a.editor, b, row); breakpoint {
		dot := step * 0.5
		color := theme_color_first(a, {"ui.debug.breakpoint", "ui.diagnostic.error"}, shell.Color{0xe0, 0x6c, 0x75, 0xff})
		shell.fill_rounded_rect(&a.shell, 2, y + (step - dot) / 2, dot, dot, int(dot / 2), color)
	}
	active := has_cursor && row == cursor_line
	number_color: shell.Color
	if active {
		number_color = theme_color_first(
			a,
			{"ui.line-number.active", "ui.line-number.current"},
			theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
		)
	} else if !a.drawing_focused_pane {
		number_color = theme_color_first(
			a,
			{"ui.statusline.inactive.foreground", "ui.line-number", "ui.gutter.foreground"},
			dim_color(
				theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
				theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND),
			),
		)
	} else {
		number_color = theme_color_first(
			a,
			{"ui.line-number", "ui.gutter.foreground"},
			dim_color(
				theme_color(a, "ui.foreground", shell.DEFAULT_FOREGROUND),
				theme_color(a, "ui.background", shell.DEFAULT_BACKGROUND),
			),
		)
	}
	number := gutter_number(row, cursor_line, has_cursor, a.settings.relative_line_numbers)
	label := fmt.aprintf("%d", number, allocator = context.temp_allocator)
	pad := max(g.digits - len(label), 0)
	shell.draw_text(&a.shell, g.gutter_x + f32(pad) * glyph_w(a), y, label, number_color)

	draw_fringe_mark(a, g, editor.git_fringe_kind(b, row), y)
}

// One fringe mark: full-height bar for Added/Modified, a short stub for Removed.
@(private)
draw_fringe_mark :: proc(a: ^App, g: Gutter_Layout, kind: model.Git_Fringe_Kind, y: f32) {
	step := line_step(a)
	switch kind {
	case .None:
	case .Added:
		color := theme_color(a, "git.fringe.added", shell.Color{0x98, 0xc3, 0x79, 0xff})
		shell.fill_rect(&a.shell, g.fringe_x, y, FRINGE_BAR_W, step, color)
	case .Modified:
		color := theme_color(a, "git.fringe.modified", shell.Color{0xe5, 0xc0, 0x7b, 0xff})
		shell.fill_rect(&a.shell, g.fringe_x, y, FRINGE_BAR_W, step, color)
	case .Removed:
		color := theme_color(a, "git.fringe.removed", shell.Color{0xe0, 0x6c, 0x75, 0xff})
		shell.fill_rect(&a.shell, g.fringe_x, y, FRINGE_BAR_W, min(step, 4), color)
	}
}

// Mixes `fg` halfway into `bg` so line numbers recede behind text when the theme has no token.
@(private)
dim_color :: proc(fg, bg: shell.Color) -> shell.Color {
	return blend_color(bg, fg, 0.5)
}

// Linear blend: `base*(1-amount) + tint*amount`.
@(private)
blend_color :: proc(base, tint: shell.Color, amount: f32) -> shell.Color {
	t := clamp(amount, 0, 1)
	lerp :: proc(a, b: u8, t: f32) -> u8 {
		return u8(f32(a) * (1 - t) + f32(b) * t)
	}
	return {lerp(base.r, tint.r, t), lerp(base.g, tint.g, t), lerp(base.b, tint.b, t), 0xff}
}

// Theme token that must exist (no fallback color).
@(private)
optional_theme_color :: proc(a: ^App, token: string) -> (shell.Color, bool) {
	if c, ok := theme.color(&a.theme, token); ok {
		return c, true
	}
	if rgba, ok := host.theme_color(&a.user, token); ok {
		return shell.color_from_rgba(rgba), true
	}
	return {}, false
}

// First of `tokens` the theme defines, else `fallback`.
@(private)
theme_color_first :: proc(a: ^App, tokens: []string, fallback: shell.Color) -> shell.Color {
	for token in tokens {
		if c, ok := optional_theme_color(a, token); ok {
			return c
		}
	}
	return fallback
}

// Draws `line` with tabs expanded; unhighlighted bytes use the chrome foreground.
@(private)
draw_highlighted_line :: proc(
	a: ^App,
	b: ^model.Buffer,
	line: string,
	line_start: int,
	text_x, y: f32,
	fallback: shell.Color,
) {
	draw_line_expanded(a, line, line_start, text_x, y, fallback, b, nil)
}

// Ephemeral highlight (hover / picker preview): same expand + run blit path as buffers.
@(private)
draw_spans_line :: proc(
	a: ^App,
	line: string,
	line_start: int,
	text_x, y: f32,
	fallback: shell.Color,
	spans: []model.Highlight_Span,
) {
	draw_line_expanded(a, line, line_start, text_x, y, fallback, nil, spans)
}

@(private)
draw_plain_line :: proc(a: ^App, line: string, text_x, y: f32, color: shell.Color) {
	draw_line_expanded(a, line, -1, text_x, y, color, nil, nil)
}

// Expands tabs/controls, then draws one blit per same-color run (atlas-friendly; far fewer
// RenderTexture calls than per-cell draws). Plain lines with no controls/tabs are a single blit.
@(private)
draw_line_expanded :: proc(
	a: ^App,
	line: string,
	line_start: int,
	text_x, y: f32,
	fallback: shell.Color,
	b: ^model.Buffer,
	spans: []model.Highlight_Span,
) {
	if len(line) == 0 {
		return
	}
	runs: [dynamic]syntax.Color_Run
	runs.allocator = context.temp_allocator
	if b != nil && line_start >= 0 {
		editor.highlight_color_runs(&a.editor, b, line_start, line_start + len(line), &runs)
	} else if len(spans) > 0 && line_start >= 0 {
		syntax.color_runs_for_range(
			&a.editor.syntax,
			spans,
			line_start,
			line_start + len(line),
			&runs,
		)
	}
	// Fast path: no tabs/controls and no per-byte highlight → one atlas lookup for the whole line.
	if len(runs) == 0 && !line_needs_expand(line) {
		shell.draw_text(&a.shell, text_x, y, line, fallback)
		return
	}
	run_i := 0

	builder := strings.builder_make(context.temp_allocator)
	x := text_x
	display_col := 0
	run_x := text_x
	run_color := fallback
	run_style: theme.Style
	run_started := false
	i := 0

	flush_run :: proc(a: ^App, b: ^strings.Builder, run_x, y: f32, color: shell.Color, style: theme.Style) {
		if strings.builder_len(b^) == 0 {
			return
		}
		shell.draw_text(&a.shell, run_x, y, strings.to_string(b^), color, theme.to_text_style(style))
		strings.builder_reset(b)
	}

	for i < len(line) {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		color := fallback
		style: theme.Style
		if len(runs) > 0 {
			abs := line_start + i
			for run_i + 1 < len(runs) && abs >= runs[run_i].end {
				run_i += 1
			}
			if run_i < len(runs) &&
			   runs[run_i].ok &&
			   abs >= runs[run_i].start &&
			   abs < runs[run_i].end {
				color = shell.color_from_rgba(runs[run_i].rgba)
				style = runs[run_i].style
			}
		}
		if b != nil && line_start >= 0 && is_bracket(line[i]) && editor.rainbow_parens_enabled(&a.editor) {
			if depth, ok := editor.paren_depth_at(b, line_start + i); ok {
				color = rainbow_color(a, depth, color)
			}
		}
		if !run_started {
			run_color = color
			run_style = style
			run_x = x
			run_started = true
		} else if color.r != run_color.r ||
		   color.g != run_color.g ||
		   color.b != run_color.b ||
		   color.a != run_color.a ||
		   run_style != style {
			flush_run(a, &builder, run_x, y, run_color, run_style)
			run_color = color
			run_style = style
			run_x = x
		}

		width := editor.display_columns_for_rune(r, display_col, TAB_WIDTH)
		if width == 0 {
			// BOM / ZWJ / variation selectors: wrap+vim already skip these; paint must too.
			i += size
			continue
		}
		if r == '\t' {
			strings.write_string(&builder, tab_spaces(width))
		} else if r < 0x20 {
			strings.write_byte(&builder, '^')
			strings.write_rune(&builder, rune(u32(r) + 0x40))
		} else if r == 0x7f {
			strings.write_string(&builder, "^?")
		} else {
			strings.write_string(&builder, line[i:i + size])
		}
		x += f32(width) * glyph_w(a)
		display_col += width
		i += size
	}
	flush_run(a, &builder, run_x, y, run_color, run_style)
}

@(private)
line_needs_expand :: proc(line: string) -> bool {
	for r in line {
		if r == '\t' || r < 0x20 || r == 0x7f || editor.is_zero_width_display_rune(r) {
			return true
		}
	}
	return false
}

@(private)
tab_spaces :: proc(width: int) -> string {
	switch clamp(width, 0, TAB_WIDTH) {
	case 1:
		return " "
	case 2:
		return "  "
	case 3:
		return "   "
	case 4:
		return "    "
	}
	return ""
}

// Display column of the byte offset `byte_col` on `line` (same rules as wrap / vim).
@(private)
byte_col_to_display :: proc(line: string, byte_col: int) -> int {
	col := 0
	i := 0
	limit := clamp(byte_col, 0, len(line))
	for i < limit {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		if i + size > limit {
			break
		}
		col += editor.display_columns_for_rune(r, col, TAB_WIDTH)
		i += size
	}
	return col
}

// Single display cell under the caret at `byte_col` (space when the source byte is a tab).
@(private)
display_char_at_byte :: proc(line: string, byte_col: int, allocator := context.allocator) -> string {
	if byte_col < 0 || byte_col >= len(line) {
		return ""
	}
	r, size := utf8.decode_rune_in_string(line[byte_col:])
	if editor.is_zero_width_display_rune(r) {
		return ""
	}
	if r == '\t' {
		return " "
	}
	if r < 0x20 {
		return fmt.aprintf("^%c", rune(u32(r) + 0x40), allocator = allocator)
	}
	if r == 0x7f {
		return "^?"
	}
	if r == utf8.RUNE_ERROR && size == 1 {
		return " "
	}
	return strings.clone(line[byte_col:byte_col + size], allocator)
}

@(private)
app_clipboard_get_image :: proc(allocator: runtime.Allocator) -> (editor.Clipboard_Image, bool) {
	data, ok := shell.clipboard_get_image(allocator)
	if !ok {
		return {}, false
	}
	return editor.Clipboard_Image{name = data.name, mime_type = data.mime_type, data_b64 = data.data_b64}, true
}

sibling_path :: proc(name: string) -> string {
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return strings.clone(name)
	}
	defer delete(dir)
	path, _ := os.join_path({dir, name}, context.allocator)
	return path
}

// Prefers the active TOML theme, then User Library chrome tokens, then `fallback`.
theme_color :: proc(a: ^App, token: string, fallback: shell.Color) -> shell.Color {
	if c, ok := theme.color(&a.theme, token); ok {
		return c
	}
	if rgba, ok := host.theme_color(&a.user, token); ok {
		return shell.color_from_rgba(rgba)
	}
	return fallback
}

// Renders the exported statusline segments as left- and right-aligned text.
// Caller owns both strings.
statusline_text :: proc(a: ^App, allocator := context.allocator) -> (left, right: string) {
	left_builder := strings.builder_make(allocator)
	right_builder := strings.builder_make(allocator)
	for segment in sdk.chrome_statusline(a.user.chrome) {
		text := segment_text(a, segment)
		defer delete(text)
		if len(text) == 0 {
			continue
		}
		out := &left_builder if segment.align == .Left else &right_builder
		if strings.builder_len(out^) > 0 {
			strings.write_byte(out, ' ')
		}
		strings.write_string(out, text)
	}
	return strings.to_string(left_builder), strings.to_string(right_builder)
}

@(private)
segment_text :: proc(a: ^App, segment: sdk.Statusline_Segment) -> string {
	focused := editor.focused_buffer(&a.editor)
	switch segment.kind {
	case .Text:
		return strings.clone(string(segment.text))
	case .Mode:
		return strings.clone(mode_chip_label(a))
	case .Buffer_Name:
		if focused != nil {
			if editor.buffer_modified(focused) {
				return strings.concatenate({editor.COD_DIFF_MODIFIED, " ", focused.name})
			}
			return strings.clone(focused.name)
		}
	case .Cursor_Position:
		if line, col, ok := editor.cursor(&a.editor); ok {
			return fmt.aprintf("%d:%d", line + 1, col + 1)
		}
	case .Git_Branch:
		if branch := editor.workspace_branch(&a.editor); len(branch) > 0 {
			added, removed := editor.fringe_diff_counts(&a.editor)
			return fmt.aprintf(
				"%s %s %s %d %s %d",
				editor.DEV_GIT_BRANCH,
				branch,
				editor.COD_ARROW_UP,
				added,
				editor.COD_ARROW_DOWN,
				removed,
			)
		}
	case .Diagnostics:
		errors, warnings := editor.diagnostic_counts(&a.editor)
		switch {
		case errors > 0 && warnings > 0:
			return fmt.aprintf(
				"%s %d %s %d",
				editor.COD_ERROR,
				errors,
				editor.COD_WARNING,
				warnings,
			)
		case errors > 0:
			return fmt.aprintf("%s %d", editor.COD_ERROR, errors)
		case warnings > 0:
			return fmt.aprintf("%s %d", editor.COD_WARNING, warnings)
		}
	case .Language:
		if focused != nil && len(focused.language) > 0 {
			// Rust modeline: filetype glyph alone (name lives in buffer segment).
			icon := editor.language_icon(focused.language)
			if len(icon) > 0 {
				return strings.clone(icon)
			}
			return strings.clone(focused.language)
		}
	case .Language_Server:
		if name, ready, ok := editor.focused_language_server(&a.editor); ok {
			label := name if ready else strings.concatenate({name, "…"}, context.temp_allocator)
			return strings.concatenate({editor.MD_LSP, " ", label})
		}
	}
	return strings.clone("")
}

// Colour of a statusline segment: `ui.statusline.<id>` when the theme has it; diagnostics use
// the diagnostic colours, the rest the statusline foreground.
@(private)
segment_color :: proc(a: ^App, segment: sdk.Statusline_Segment, fg: shell.Color) -> shell.Color {
	if c, ok := optional_theme_color(a, fmt.tprintf("ui.statusline.%s", segment.id)); ok {
		return c
	}
	#partial switch segment.kind {
	case .Diagnostics:
		errors, _ := editor.diagnostic_counts(&a.editor)
		return diagnostic_color(a, .Error if errors > 0 else .Warning)
	case .Git_Branch:
		return theme_color(a, "ui.modeline.git.branch", fg)
	case .Buffer_Name:
		focused := editor.focused_buffer(&a.editor)
		if focused != nil && focused.kind == .Directory {
			return theme_color(a, "oil.header", fg)
		}
		return theme_color_first(a, {"ui.modeline.foreground", "ui.statusline.foreground"}, fg)
	case .Language:
		return theme_color(a, "oil.file.code", fg)
	case .Language_Server:
		return theme_color(a, "ui.acp-dock.accent", fg)
	}
	return fg
}

@(private)
draw_statusline :: proc(a: ^App) {
	width, height := shell.output_size(&a.shell)
	bar_height := line_step(a) + 4
	y := height - bar_height
	// Pending cmdline (`:`/`/`/`?`) uses commandline/input tokens; unfocused chrome uses inactive.
	prompt, prompt_ok := editor.vim_pending_prompt(&a.editor)
	cmdline := prompt_ok && (
		strings.has_prefix(prompt, ":") ||
		strings.has_prefix(prompt, "/") ||
		strings.has_prefix(prompt, "?")
	)
	bar_bg: shell.Color
	if cmdline {
		bar_bg = theme_color_first(
			a,
			{"ui.commandline.background", "ui.modal.scrim", "ui.statusline.background"},
			shell.DEFAULT_BACKGROUND,
		)
	} else if editor.dock_focused(&a.editor) || editor.popup_focused(&a.editor) {
		bar_bg = theme_color_first(a, {"ui.statusline.inactive", "ui.statusline.background"}, shell.DEFAULT_BACKGROUND)
	} else {
		bar_bg = theme_color(a, "ui.statusline.background", shell.DEFAULT_BACKGROUND)
	}
	shell.fill_rect(
		&a.shell,
		0,
		y,
		width,
		bar_height,
		shell.window_surface_color(bar_bg, a.settings),
	)

	x := MARGIN
	mode_label := mode_chip_label(a)
	chip_fg, chip_bg := mode_chip_colors(a)
	if cmdline {
		chip_fg = theme_color_first(a, {"ui.input.foreground", "ui.statusline.foreground"}, chip_fg)
		chip_bg = theme_color_first(a, {"ui.input.background", "ui.commandline.background"}, chip_bg)
	}
	chip_pad := f32(6)
	chip_w := f32(len(mode_label)) * glyph_w(a) + 2 * chip_pad
	chip_r := min(a.settings.corner_radius, int(bar_height / 2))
	shell.fill_rounded_rect(&a.shell, x, y + 1, chip_w, bar_height - 2, chip_r, chip_bg)
	shell.draw_text(&a.shell, x + chip_pad, y + 2, mode_label, chip_fg)
	x += chip_w + glyph_w(a)

	// The other segments, each in its own colour: left ones after the mode chip, right ones
	// right-aligned in order.
	fg := theme_color_first(
		a,
		{"ui.statusline.foreground", "ui.modeline.foreground"},
		shell.DEFAULT_FOREGROUND,
	)
	if editor.dock_focused(&a.editor) || editor.popup_focused(&a.editor) {
		fg = theme_color_first(a, {"ui.statusline.inactive.foreground", "ui.statusline.muted"}, fg)
	}
	muted := theme_color_first(a, {"ui.statusline.muted", "ui.modeline.muted"}, fg)
	gap := 2 * glyph_w(a)
	Drawn :: struct {
		text:  string,
		color: shell.Color,
	}
	right_parts := make([dynamic]Drawn, context.temp_allocator)
	right_w := f32(0)
	for segment in sdk.chrome_statusline(a.user.chrome) {
		if segment.kind == .Mode {
			continue
		}
		if segment.kind == .Git_Branch {
			drawn, w := draw_git_branch_segment(a, x, y + 2, fg)
			if drawn {
				x += w + gap
			}
			continue
		}
		text := segment_text(a, segment)
		if len(text) == 0 {
			delete(text)
			continue
		}
		owned := strings.clone(text, context.temp_allocator)
		delete(text)
		color := segment_color(a, segment, fg)
		if segment.kind == .Cursor_Position || segment.kind == .Text {
			if c, ok := optional_theme_color(a, fmt.tprintf("ui.statusline.%s", segment.id)); ok {
				color = c
			} else {
				color = muted
			}
		}
		if segment.align == .Left {
			shell.draw_text(&a.shell, x, y + 2, owned, color)
			x += text_width(a, owned) + gap
		} else {
			if len(right_parts) > 0 {
				right_w += gap
			}
			right_w += text_width(a, owned)
			append(&right_parts, Drawn{owned, color})
		}
	}
	right_x := width - MARGIN - right_w
	for part in right_parts {
		shell.draw_text(&a.shell, right_x, y + 2, part.text, part.color)
		right_x += text_width(a, part.text) + gap
	}
}

// Git branch + ahead/behind counts: branch uses modeline.git.branch; counts use added/removed.
@(private)
draw_git_branch_segment :: proc(a: ^App, x, y: f32, fg: shell.Color) -> (drawn: bool, width: f32) {
	branch := editor.workspace_branch(&a.editor)
	if len(branch) == 0 {
		return false, 0
	}
	added, removed := editor.fringe_diff_counts(&a.editor)
	branch_fg := theme_color(a, "ui.modeline.git.branch", fg)
	added_fg := theme_color(a, "ui.modeline.git.added", branch_fg)
	removed_fg := theme_color(a, "ui.modeline.git.removed", branch_fg)
	parts := [?]struct {
		text:  string,
		color: shell.Color,
	} {
		{fmt.tprintf("%s %s ", editor.DEV_GIT_BRANCH, branch), branch_fg},
		{fmt.tprintf("%s %d ", editor.COD_ARROW_UP, added), added_fg},
		{fmt.tprintf("%s %d", editor.COD_ARROW_DOWN, removed), removed_fg},
	}
	cx := x
	for part in parts {
		shell.draw_text(&a.shell, cx, y, part.text, part.color)
		cx += text_width(a, part.text)
	}
	return true, cx - x
}

// Width of `text` in cells of the monospace grid.
@(private)
text_width :: proc(a: ^App, text: string) -> f32 {
	return f32(utf8.rune_count_in_string(text)) * glyph_w(a)
}

@(private)
mode_chip_label :: proc(a: ^App) -> string {
	if prompt, ok := editor.vim_pending_prompt(&a.editor); ok {
		return prompt
	}
	if reg, recording := editor.macro_recording(&a.editor); recording {
		return fmt.tprintf("recording @%c", reg)
	}
	// Multicursor Mode owns the chip while linked cursors exist (Insert edits stay mirrored).
	if editor.multicursor_active(&a.editor) {
		return "MULTICURSOR"
	}
	if a.editor.vim.replace_mode && editor.mode(&a.editor) == .Insert {
		return "REPLACE"
	}
	switch editor.mode(&a.editor) {
	case .Normal:
		return "NORMAL"
	case .Insert:
		return "INSERT"
	case .Visual:
		return "VISUAL"
	}
	return "NORMAL"
}

@(private)
mode_chip_colors :: proc(a: ^App) -> (fg, bg: shell.Color) {
	fg_token, bg_token: string
	if editor.multicursor_active(&a.editor) {
		fg_token = "ui.modeline.mode.multicursor.foreground"
		bg_token = "ui.modeline.mode.multicursor.background"
	} else if a.editor.vim.replace_mode && editor.mode(&a.editor) == .Insert {
		fg_token = "ui.modeline.mode.replace.foreground"
		bg_token = "ui.modeline.mode.replace.background"
	} else {
		switch editor.mode(&a.editor) {
		case .Normal:
			fg_token = "ui.modeline.mode.normal.foreground"
			bg_token = "ui.modeline.mode.normal.background"
		case .Insert:
			fg_token = "ui.modeline.mode.insert.foreground"
			bg_token = "ui.modeline.mode.insert.background"
		case .Visual:
			fg_token = "ui.modeline.mode.visual.foreground"
			bg_token = "ui.modeline.mode.visual.background"
		}
	}
	fg = theme_color(a, fg_token, shell.DEFAULT_BACKGROUND)
	bg = theme_color(a, bg_token, theme_color(a, "ui.statusline.mode", shell.DEFAULT_CURSOR))
	return
}
