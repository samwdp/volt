package plays

import "core:strings"
import "core:testing"
import "libs:host"
import "libs:play"
import "user:sdk"

@(test)
play_user_library_boots :: proc(t: ^testing.T) {
	path := play.user_library_path("user.dll")
	defer delete(path)

	p, err := play.open_with_user_library(path)
	testing.expect_value(t, err, nil)
	if err != nil {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.is_open(&p), "shell should boot after the User Library loads")
	testing.expect_value(t, p.app.user.abi_version, sdk.ABI_VERSION)
	testing.expect_value(t, len(p.app.user.packages), 25)
	testing.expect_value(t, len(p.app.plugins.packages), 25)
	play.assert_command_registered(t, &p, "user.hello")
	play.assert_command_registered(t, &p, "lsp.start")
	play.assert_command_real(t, &p, "lsp.start")
	play.assert_command_registered(t, &p, "autocomplete.trigger")
	play.assert_command_registered(t, &p, "hover.show")
	play.assert_command_registered(t, &p, "acp.dock.focus")
	play.assert_command_registered(t, &p, "snippet.accept")
	play.assert_command_registered(t, &p, "multicursor.add-next-match")
	play.assert_command_registered(t, &p, "undo-tree.open")
	play.assert_command_registered(t, &p, "markdown.pretty.toggle")
	play.assert_command_registered(t, &p, "git.status")
	play.assert_command_registered(t, &p, "workspace.list-files")
	// Snippets come from `.vsnip` files now (the User Library compiles in none); `todo` is one.
	testing.expect_value(t, len(p.app.user.snippets), 0)
	todo_found := false
	for snippet in p.app.editor.snippets {
		if string(snippet.name) == "todo" {
			todo_found = true
		}
	}
	testing.expect(t, todo_found, "the todo snippet loads from snippets/all/todo.vsnip")
	testing.expect(t, len(p.app.plugins.key_bindings) > 1, "buffer and vim packages should bind keys")
	testing.expect_value(t, len(p.app.plugins.hooks), 1)
	testing.expect_value(t, len(p.app.plugins.hook_bindings), 1)

	// The editor still runs normally on top of the loaded User Library.
	play.assert_focus_scratch(t, &p)
	testing.expect(t, play.chord(&p, "i"), "i should enter Insert mode")
	testing.expect(t, play.type_text(&p, "ok"), "typing should run a frame")
	play.assert_buffer_text(t, &p, "ok")
}

@(test)
play_user_library_wrong_abi_hard_fails :: proc(t: ^testing.T) {
	path := play.user_library_path("user_wrong_abi.dll")
	defer delete(path)

	p, err := play.open_with_user_library(path)
	load_err, is_load_err := err.(host.Load_Error)
	testing.expect(t, is_load_err, "wrong ABI should fail to load")
	testing.expect_value(
		t,
		load_err,
		host.Load_Error(host.Abi_Mismatch{expected = sdk.ABI_VERSION, found = sdk.ABI_VERSION + 1}),
	)
	testing.expect(t, !play.is_open(&p), "shell must not open after an ABI mismatch")
	// Nothing is left loaded: the failed open released the User Library and kept no App.
	testing.expect(t, p.app == nil, "a failed open leaves no App behind")
}

@(test)
play_user_library_missing_hard_fails :: proc(t: ^testing.T) {
	p, err := play.open_with_user_library("no-such-volt-user.dll")
	_, is_load_err := err.(host.Load_Error)
	testing.expect(t, is_load_err, "missing User Library should fail to load")
	testing.expect(t, !play.is_open(&p), "shell must not open without the User Library")
}

@(test)
play_user_library_reload_restages :: proc(t: ^testing.T) {
	path := play.user_library_path("user.dll")
	defer delete(path)

	p, err := play.open_with_user_library(path)
	testing.expect_value(t, err, nil)
	if err != nil {
		return
	}
	defer play.close(&p)

	before := strings.clone(p.app.last_staged_user_library)
	defer delete(before)
	testing.expect(t, len(before) > 0, "boot should stage a User Library copy")
	testing.expect(t, strings.contains(before, host.STAGE_DIR_NAME), "staged path under volt-user-hot")

	testing.expect(t, play.run_command(&p, "workspace.reload-user-library"), "reload command should run")
	after := p.app.last_staged_user_library
	testing.expect(t, len(after) > 0, "reload should leave a staged copy mapped")
	testing.expect(t, before != after, "reload should stage a fresh copy")
	play.assert_command_registered(t, &p, "user.hello")
	play.assert_command_registered(t, &p, "workspace.reload-user-library")
	testing.expect_value(t, p.app.user.abi_version, sdk.ABI_VERSION)
}
