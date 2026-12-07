package plays

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"
import "libs:settings"
import "libs:theme"

// The shipped config parses with no warnings; problems name their line and key.
@(test)
play_config_toml_warnings :: proc(t: ^testing.T) {
	shipped := settings.load()
	defer settings.destroy_options(&shipped)
	testing.expectf(t, len(shipped.loaded_from) > 0, "config file found")
	testing.expectf(t, len(shipped.warnings) == 0, "shipped config warnings: %v", shipped.warnings)
	testing.expect(t, len(shipped.langs) > 10, "langs parsed")
	testing.expect(t, len(shipped.acp_clients) >= 4, "acp.clients parsed")
	grok_idx := -1
	for c, i in shipped.acp_clients {
		if c.id == "grok" {
			grok_idx = i
			break
		}
	}
	testing.expect(t, grok_idx >= 0, "grok client in shipped catalog")
	if grok_idx >= 0 {
		testing.expect_value(t, shipped.acp_clients[grok_idx].program, "grok")
		testing.expect_value(t, shipped.acp_clients[grok_idx].protocol_version, 0)
	}
	testing.expect_value(t, shipped.acp_clients[0].id, "grok")

	opts := settings.DEFAULT_OPTIONS
	opts.font = strings.clone("x")
	opts.emoji_font = strings.clone("x")
	opts.theme_id = strings.clone("x")
	opts.terminal_program = strings.clone("x")
	defer settings.destroy_options(&opts)
	settings.apply_toml(&opts, `[options]
font_size = "big"
fontsize = 3
"window.opacity" = 2.5
"window.transparency" = "glass"
font = "Mono"
[terminal]
program = "nu"
args = ["-l", 1]
[langs.odin]
indent = 2
tabs = true
[colours]
`)
	want := [?]string {
		"line 2: font_size should be an integer, not a string",
		"line 3: unknown option \"fontsize\" in [options]",
		"line 4: window.opacity = 2.5 is outside 0..1",
		"line 5: window.transparency \"glass\" is not one of",
		"line 9: terminal.args holds a integer",
		"line 12: unknown option \"tabs\" in [langs.odin]",
		"line 13: unknown section \"colours\"",
	}
	testing.expect_value(t, len(opts.warnings), len(want))
	for w, i in want {
		if i < len(opts.warnings) {
			testing.expectf(t, strings.has_prefix(opts.warnings[i], w), "warning %d: %q, want %q", i, opts.warnings[i], w)
		}
	}
	testing.expect_value(t, opts.font, "Mono")
	testing.expect_value(t, opts.window_opacity, f32(1))
	testing.expect_value(t, opts.terminal_program, "nu")
	testing.expect_value(t, len(opts.terminal_args), 1)
	testing.expect_value(t, opts.langs[0].indent, 2)

	acp: settings.Options
	acp.acp_clients.allocator = context.allocator
	acp.warnings.allocator = context.allocator
	defer settings.destroy_options(&acp)
	settings.apply_toml(&acp, `[[acp.clients]]
id = "demo"
command = "demo-acp"
args = ["--stdio"]
logo = "acp/demo.svg"
protocol_version = 2
[[acp.clients]]
id = "auto-agent"
command = "auto-acp"
protocol_version = "auto"
[[acp.clients]]
id = "skip-me"
`)
	testing.expect_value(t, len(acp.acp_clients), 2)
	testing.expect_value(t, acp.acp_clients[0].id, "demo")
	testing.expect_value(t, acp.acp_clients[0].program, "demo-acp")
	testing.expect_value(t, len(acp.acp_clients[0].args), 1)
	testing.expect_value(t, acp.acp_clients[0].args[0], "--stdio")
	testing.expect_value(t, acp.acp_clients[0].protocol_version, 2)
	testing.expect_value(t, acp.acp_clients[1].protocol_version, 0)
	testing.expect(t, len(acp.warnings) == 1, "skip incomplete client")
	testing.expectf(t, strings.contains(acp.warnings[0], "needs id and command"), "skip warning: %v", acp.warnings)

	broken: settings.Options
	defer settings.destroy_options(&broken)
	settings.apply_toml(&broken, "[options]\nfont = Mono\n")
	testing.expect_value(t, len(broken.warnings), 1)
	testing.expectf(t, strings.has_prefix(broken.warnings[0], "line 2, column"), "syntax error: %v", broken.warnings)
}

// Editing config/global.toml reloads Options without a restart.
@(test)
play_config_global_toml_hot_reloads :: proc(t: ^testing.T) {
	path := settings.config_path()
	defer delete(path)
	testing.expect(t, len(path) > 0 && os.exists(path), "config file found")
	original, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil, "read config")
	if read_err != nil {
		return
	}
	defer delete(original)
	defer {
		_ = os.write_entire_file(path, original)
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	before := p.app.settings.scrolloff
	want := before + 3
	needle := fmt.tprintf("scrolloff = %d", before)
	testing.expect(t, strings.contains(string(original), needle), "scrolloff line found for rewrite")
	edited, _ := strings.replace(string(original), needle, fmt.tprintf("scrolloff = %d", want), 1, context.temp_allocator)
	time.sleep(20 * time.Millisecond)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)edited) == nil, "rewrite config")

	start := time.now()
	for time.since(start) < 3 * time.Second && p.app.settings.scrolloff == before {
		play.frames(&p, 1)
		time.sleep(50 * time.Millisecond)
	}
	testing.expect_value(t, p.app.settings.scrolloff, want)
	testing.expect(t, editor.notification_has_key(&p.app.editor, "config"), "reload toast")
	testing.expect(t, len(editor.acp_catalog(&p.app.editor)) >= 1, "acp catalog still from settings")
}

// A theme edit with a syntax error keeps the current colours (and says why).
@(test)
play_theme_broken_edit_keeps_colours :: proc(t: ^testing.T) {
	file := settings.theme_path("play-broken")
	defer delete(file)
	testing.expect(t, os.write_entire_file(file, "id = \"play-broken\"\n[tokens]\n\"ui.background\" = \"#112233\"\n") == nil, "write")
	defer os.remove(file)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	editor.request_theme(&p.app.editor, "play-broken", false)
	play.frames(&p, 1)
	testing.expect_value(t, p.app.theme.id, "play-broken")

	time.sleep(20 * time.Millisecond)
	testing.expect(t, os.write_entire_file(file, "id = \"play-broken\"\n[tokens\n") == nil, "rewrite")
	start := time.now()
	for time.since(start) < 3 * time.Second && !editor.notification_has_key(&p.app.editor, "theme") {
		play.frames(&p, 1)
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, editor.notification_has_key(&p.app.editor, "theme"), "the broken file is reported")
	bg, has_bg := theme.color(&p.app.theme, "ui.background")
	testing.expect(t, has_bg && bg.b == 0x33, "the current colours stay")

	bad := theme.load("play-broken")
	defer theme.destroy(&bad)
	testing.expect_value(t, len(bad.tokens), 0)
	testing.expectf(t, strings.has_prefix(bad.problem, "line 2"), "problem: %q", bad.problem)
}
