package plays

import "core:testing"
import "libs:play"

@(test)
play_builtin_plugins_load :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_package_active(t, &p, "buffer")
	play.assert_package_active(t, &p, "vim")
	play.assert_command_registered(t, &p, "buffer.save")
	play.assert_command_registered(t, &p, "buffer.undo")
	play.assert_command_registered(t, &p, "vim.move-left")
	play.assert_command_registered(t, &p, "vim.enter-insert")
	play.assert_command_registered(t, &p, "git.status")
}

@(test)
play_vim_keymap_comes_from_plugins :: proc(t: ^testing.T) {
	// Without a User Library there are no keybindings, so Normal mode keys do nothing.
	p, err := play.open_with_user_library("")
	testing.expect_value(t, err, nil)
	play.chord(&p, "i")
	play.assert_mode(t, &p, .Normal)
	play.close(&p)

	// With the User Library the vim package binds `i` to enter Insert mode.
	q, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&q)
	play.chord(&q, "i")
	play.assert_mode(t, &q, .Insert)
}

@(test)
play_command_dispatch_drives_vim :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	testing.expect(t, play.run_command(&p, "vim.enter-insert"), "known command should run")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "hi")
	play.assert_buffer_text(t, &p, "hi")
	testing.expect(t, play.run_command(&p, "vim.enter-normal"), "known command should run")
	play.assert_mode(t, &p, .Normal)
	testing.expect(t, !play.run_command(&p, "no.such-command"), "unknown command must not run")
}

@(test)
play_global_binding_and_boot_hook_dispatch :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	// `user.loaded` fires at boot and its hook binding runs `user.hello`.
	play.assert_message_count(t, &p, "Volt User Library loaded", 1)
	// The Global keybinding runs the same command from a chord.
	play.chord(&p, "ctrl+alt+h")
	play.assert_message_count(t, &p, "Volt User Library loaded", 2)
}

@(test)
play_statusline_export :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_statusline(t, &p, "NORMAL *scratch*", "1:1")
	play.keys(&p, "i")
	play.type_text(&p, "ab\ncd")
	play.assert_statusline(t, &p, "INSERT *scratch*", "2:3")
	play.chord(&p, "escape")
	play.assert_statusline(t, &p, "NORMAL *scratch*", "2:2")
}

@(test)
play_theme_export :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_theme_token(t, &p, "ui.background", 0x181b22ff)
	play.assert_theme_token(t, &p, "ui.foreground", 0xd7dde8ff)
	play.assert_theme_token(t, &p, "ui.statusline.background", 0x2a2d34ff)
	play.assert_theme_token(t, &p, "ui.statusline.foreground", 0xd7dde8ff)
	play.assert_theme_token(t, &p, "ui.cursor", 0x6eaaffff)
	play.assert_theme_token(t, &p, "ui.current-line", 0x22262eff)
}
