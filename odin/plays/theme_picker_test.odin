package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"
import "libs:settings"
import "libs:theme"

// F6 opens the theme picker on the current theme; moving previews, Esc restores.
@(test)
play_theme_picker_previews_and_cancels :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	defer play.close(&p)
	testing.expect_value(t, p.app.theme.id, "gruvbox-dark")

	play.chord(&p, "f6")
	play.frames(&p, 2)
	testing.expect(t, editor.picker_open(&p.app.editor), "F6 opens the theme picker")
	testing.expect(t, p.app.editor.picker.source == .Themes, "picker lists themes")
	row, row_ok := editor.picker_selected_row(&p.app.editor)
	testing.expect(t, row_ok && row.label == "gruvbox-dark  (current)", "current theme is selected")

	play.chord(&p, "down")
	play.frames(&p, 2)
	testing.expect_value(t, p.app.theme.id, "gruvbox-light")

	play.chord(&p, "escape")
	play.frames(&p, 2)
	testing.expect(t, !editor.picker_open(&p.app.editor), "Esc closes the picker")
	testing.expect_value(t, p.app.theme.id, "gruvbox-dark")
}

// Selecting a theme keeps it, saves it, and the next start restores it.
@(test)
play_theme_picker_selection_persists :: proc(t: ^testing.T) {
	path := play.user_library_path("user.dll")
	defer delete(path)
	{
		p, err := play.open_with_user_library(path)
		testing.expect(t, err == nil, "Play should open")
		play.chord(&p, "f6")
		play.frames(&p, 2)
		play.type_text(&p, "volt-dark")
		play.frames(&p, 1)
		play.chord(&p, "enter")
		play.frames(&p, 2)
		testing.expect_value(t, p.app.theme.id, "volt-dark")
		testing.expect_value(t, editor.active_theme(&p.app.editor), "volt-dark")
		play.close(&p)
	}
	p, err := play.open_with_user_library(path, keep_state = true)
	testing.expect(t, err == nil, "Play should reopen")
	defer play.close(&p)
	if p.app.theme.id != "volt-dark" {
		state := strings.concatenate({os.get_env("VOLT_STATE_DIR", context.temp_allocator), "/active-theme.txt"}, context.temp_allocator)
		data, read_err := os.read_entire_file(state, context.temp_allocator)
		testing.expectf(t, false, "restored %q; state file %q (%v): %q; log %v", p.app.theme.id, state, read_err, string(data), editor.messages(&p.app.editor))
	}
}

// Editing the current theme's file reloads it without a restart.
@(test)
play_theme_hot_reload :: proc(t: ^testing.T) {
	file := settings.theme_path("play-hot")
	defer delete(file)
	write :: proc(file, background: string) -> bool {
		text := strings.concatenate({"id = \"play-hot\"\n[tokens]\n\"ui.background\" = \"", background, "\"\n"}, context.temp_allocator)
		return os.write_entire_file(file, transmute([]u8)text) == nil
	}
	testing.expect(t, write(file, "#112233"), "write theme file")
	defer os.remove(file)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	defer play.close(&p)
	editor.request_theme(&p.app.editor, "play-hot", false)
	play.frames(&p, 1)
	bg, _ := theme.color(&p.app.theme, "ui.background")
	testing.expect_value(t, bg.b, u8(0x33))

	time.sleep(20 * time.Millisecond)
	testing.expect(t, write(file, "#445566"), "rewrite theme file")
	start := time.now()
	for time.since(start) < 3 * time.Second {
		play.frames(&p, 1)
		if c, _ := theme.color(&p.app.theme, "ui.background"); c.b == 0x66 {
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	bg, _ = theme.color(&p.app.theme, "ui.background")
	testing.expect_value(t, bg.b, u8(0x66))
}
