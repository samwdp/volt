package plays

import "core:testing"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:play"

@(test)
play_leader_space_g_s_opens_git_status :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("main.txt", "hello\n")
	defer delete(fixture_path)
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")
	testing.expect(t, play.chord(&p, "space"), "leader Space starts a sequence")
	testing.expect(t, play.chord(&p, "g"), "leader g continues")
	testing.expect(t, play.chord(&p, "s"), "leader s runs git.status")
	play.assert_focus_git_status(t, &p)
}

@(test)
play_leader_space_a_a_opens_acp_client_picker :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.chord(&p, "space"), "leader Space starts a sequence")
	prompt, prompt_ok := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, prompt_ok, "pending Space should show on the statusline")
	testing.expect(t, prompt == "SPC", "pending prompt should be SPC")
	play.assert_statusline(t, &p, "SPC *scratch*", "1:1")
	testing.expect(t, play.chord(&p, "a"), "leader a continues")
	prompt, prompt_ok = editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, prompt_ok && prompt == "SPC a", "pending prompt should be SPC a")
	play.assert_statusline(t, &p, "SPC a *scratch*", "1:1")
	testing.expect(t, play.chord(&p, "a"), "leader a a runs acp.pick-client")
	play.assert_picker_focus(t, &p, editor.Picker_Source.Acp_Clients)
	play.assert_picker_row_count(t, &p, 6)
	play.assert_picker_row(t, &p, 0, "Grok (ACP)")
	play.assert_picker_row(t, &p, 1, "Claude (ACP)")
	play.assert_picker_row(t, &p, 3, "GitHub Copilot (ACP)")
	play.assert_picker_row(t, &p, 4, "OpenCode (ACP)")
	play.assert_picker_row(t, &p, 5, "Pi (ACP)")
}

// Real keyboards sometimes deliver Space/letters as TEXT_INPUT without a usable KEY_DOWN.
// Leader maps must still run from that path in Normal mode.
@(test)
play_leader_space_a_a_from_text_input_only :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_mode(t, &p, .Normal)
	testing.expect(t, play.type_text(&p, " "), "Space as TEXT_INPUT starts leader")
	prompt, prompt_ok := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, prompt_ok && prompt == "SPC", "TEXT Space should pending as SPC")
	testing.expect(t, play.type_text(&p, "a"), "a as TEXT_INPUT continues leader")
	prompt, prompt_ok = editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, prompt_ok && prompt == "SPC a", "TEXT a should pending as SPC a")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil, "scratch should be focused")
	before_len := buffer.length(&focused.text)
	testing.expect(t, play.type_text(&p, "a"), "second TEXT a runs acp.pick-client")
	play.assert_mode(t, &p, .Normal)
	play.assert_picker_focus(t, &p, editor.Picker_Source.Acp_Clients)
	// Must not have typed into the buffer (the old bug: bare `a` append + insert).
	testing.expect_value(t, buffer.length(&focused.text), before_len)
}

// Incomplete Space prefixes must use wall-clock idle, not per-frame fake time — otherwise
// high FPS clears the leader before the next key and bare `a`/`o` fire instead.
@(test)
play_leader_space_survives_many_frames_then_completes :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.type_text(&p, " "), "Space starts leader")
	// ~60 frames at ~8ms: well under the 1200ms idle window, but enough to trip the old
	// fixed-16ms-per-frame clock (60*16=960ms) on a fast machine.
	for _ in 0 ..< 60 {
		testing.expect(t, app.frame(p.app), "frame while leader pending")
	}
	prompt, prompt_ok := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, prompt_ok && prompt == "SPC", "leader Space must still be pending after frames")
	testing.expect(t, play.type_text(&p, "a"), "a continues")
	testing.expect(t, play.type_text(&p, "a"), "a a runs acp.pick-client")
	play.assert_picker_focus(t, &p, editor.Picker_Source.Acp_Clients)
}

@(test)
play_leader_space_idle_expires_then_bare_vim_runs :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.type_text(&p, " "), "Space starts leader")
	editor.tick_key_sequence(&p.app.editor, editor.SEQUENCE_IDLE_MS + 1)
	testing.expect(t, app.frame(p.app), "frame after idle expire")
	idle_prompt, idle_pending := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, !idle_pending, "idle Space prefix should clear")
	testing.expect(t, idle_prompt == "", "cleared leader has empty prompt")
	testing.expect(t, play.type_text(&p, "a"), "bare a after expired leader")
	play.assert_mode(t, &p, .Insert)
}

@(test)
play_ctrl_period_lists_workspace_files :: proc(t: ^testing.T) {
	root, fixture_path, fixture_ok := play.make_git_worktree("tracked.txt", "body\n")
	defer delete(fixture_path)
	testing.expect(t, fixture_ok, "fixture git Worktree should be created")
	if !fixture_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "should open Project Workspace")
	testing.expect(t, play.chord(&p, "ctrl+."), "Ctrl+. should open the files picker")
	play.assert_picker_focus(t, &p, editor.Picker_Source.Files)
	play.assert_picker_row(t, &p, 0, "tracked.txt")
}
