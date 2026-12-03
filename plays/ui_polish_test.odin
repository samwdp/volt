package plays

import "core:strings"
import "core:testing"
import "libs:app"
import "libs:play"
import "libs:settings"
import "libs:shell"

// `[ui]` parses ligatures / show_fps / golden_ratio_panes; golden split sizes ~61.8%.
@(test)
play_ui_settings_and_golden_split :: proc(t: ^testing.T) {
	opts := settings.DEFAULT_OPTIONS
	opts.font = strings.clone("x")
	opts.emoji_font = strings.clone("x")
	opts.theme_id = strings.clone("x")
	opts.terminal_program = strings.clone("x")
	defer settings.destroy_options(&opts)

	testing.expect(t, opts.ligatures, "default ligatures on")
	testing.expect(t, !opts.show_fps, "default show_fps off")
	testing.expect(t, opts.golden_ratio_panes, "default golden_ratio_panes on")

	settings.apply_toml(&opts, `[ui]
ligatures = false
show_fps = true
golden_ratio_panes = false
`)
	testing.expect(t, !opts.ligatures, "ligatures false")
	testing.expect(t, opts.show_fps, "show_fps true")
	testing.expect(t, !opts.golden_ratio_panes, "golden_ratio_panes false")
	testing.expect_value(t, len(opts.warnings), 0)

	// Focused share ≈ total/φ (gap reserved). 1000px → free 999 → ~617.
	size := app.golden_split_size(1000)
	testing.expectf(t, size >= 610 && size <= 625, "golden size %v", size)

	shipped := settings.load()
	defer settings.destroy_options(&shipped)
	testing.expect(t, shipped.ligatures, "shipped ligatures")
	testing.expect(t, !shipped.show_fps, "shipped show_fps")
	testing.expect(t, shipped.golden_ratio_panes, "shipped golden_ratio_panes")
}

@(test)
play_ui_polish_commands_and_golden_panes :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_command_registered(t, &p, "ui.ligatures-toggle")
	play.assert_command_registered(t, &p, "ui.fps-toggle")
	play.assert_command_registered(t, &p, "pane.golden-ratio-toggle")

	testing.expect(t, p.app.editor.ligatures, "session ligatures from settings")
	testing.expect(t, !p.app.editor.show_fps, "session fps off")
	testing.expect(t, p.app.editor.golden_ratio_panes, "session golden on")

	play.run_command(&p, "ui.fps-toggle")
	testing.expect(t, p.app.editor.show_fps, "fps toggled on")
	// Ligatures on → shaped runs; kerning stays off so the cell grid holds.
	testing.expect(t, p.app.editor.ligatures, "ligatures preference on")
	testing.expect(t, shell.text_ligatures_active(&p.app.shell), "shaped liga/calt active")
	testing.expect(t, !shell.font_kerning_enabled(&p.app.shell), "kerning off with ligatures on")
	testing.expect(t, shell.cell_size(&p.app.shell) > 0, "cell_w for grid text")
	play.run_command(&p, "ui.ligatures-toggle")
	testing.expect(t, !p.app.editor.ligatures, "ligatures toggled off")
	testing.expect(t, !shell.text_ligatures_active(&p.app.shell), "shaped runs off")
	testing.expect(t, !shell.font_kerning_enabled(&p.app.shell), "kerning still off")

	full_cols := p.app.editor.viewport.wrap_cols
	play.run_command(&p, "pane.split-vertical")
	play.frames(&p, 2)
	// New pane is focused and gets the golden (~61.8%) share — wider than half.
	golden_cols := p.app.editor.viewport.wrap_cols
	testing.expectf(t, golden_cols < full_cols, "split narrows: %d of %d", golden_cols, full_cols)
	testing.expectf(
		t,
		golden_cols > full_cols * 55 / 100,
		"focused golden share: %d of %d",
		golden_cols,
		full_cols,
	)

	play.run_command(&p, "pane.golden-ratio-toggle")
	play.frames(&p, 2)
	testing.expect(t, !p.app.editor.golden_ratio_panes, "golden off")
	even_cols := p.app.editor.viewport.wrap_cols
	testing.expectf(t, even_cols < golden_cols, "even split narrower than golden: %d vs %d", even_cols, golden_cols)
}
