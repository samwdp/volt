package plays

import "core:testing"
import "core:time"
import "libs:editor"
import "libs:model"
import "libs:play"

// Plays for the autocomplete overlay, the hover panel, the calculator and the ACP commands.

@(test)
play_autocomplete_overlay_navigates_accepts_and_cancels :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("autocomplete_fixture.odin", "pri")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should publish diagnostics")

	// Outside Insert the trigger does nothing.
	play.run_command(&p, "autocomplete.trigger")
	play.assert_autocomplete_closed(t, &p)

	play.chord(&p, "A")
	play.assert_mode(t, &p, .Insert)
	play.chord(&p, "ctrl+space")
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "autocomplete should open after the answer")
	// Prefix matches first (print, println), then the subsequence match (sprint).
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 0)

	play.chord(&p, "ctrl+n")
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 1)
	play.chord(&p, "ctrl+p")
	play.chord(&p, "ctrl+p")
	// Previous wraps to the last row.
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 2)
	play.chord(&p, "ctrl+n")
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 0)

	// Typing keeps the overlay open and refilters.
	play.type_text(&p, "n")
	play.assert_buffer_text(t, &p, "prin")
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 0)
	play.type_text(&p, "l")
	play.assert_autocomplete(t, &p, {"println"}, 0)
	play.chord(&p, "ctrl+y")
	play.assert_buffer_text(t, &p, "println")
	play.assert_autocomplete_closed(t, &p)
	play.assert_mode(t, &p, .Insert)
	play.assert_cursor(t, &p, 0, 7)

	// Cancel closes without editing.
	play.chord(&p, "backspace")
	play.chord(&p, "backspace")
	play.chord(&p, "backspace")
	play.assert_buffer_text(t, &p, "prin")
	play.chord(&p, "ctrl+space")
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "autocomplete should reopen")
	play.chord(&p, "ctrl+e")
	play.assert_autocomplete_closed(t, &p)
	play.assert_buffer_text(t, &p, "prin")

	// Leaving Insert closes the overlay.
	play.chord(&p, "ctrl+space")
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "autocomplete should reopen again")
	play.chord(&p, "escape")
	play.assert_autocomplete_closed(t, &p)
	play.assert_mode(t, &p, .Normal)

	// Moving the cursor away from the word closes it as well.
	play.chord(&p, "A")
	play.chord(&p, "ctrl+space")
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "autocomplete should open once more")
	play.type_text(&p, " ")
	play.assert_autocomplete_closed(t, &p)
}

@(test)
play_hover_panel_shows_until_cursor_moves :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("hover_panel_fixture.odin", "print\nsecond")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should publish diagnostics")

	play.assert_hover_visible(t, &p, false)
	// Files open with the cursor at the top-left.
	play.assert_cursor(t, &p, 0, 0)
	play.chord(&p, "K")
	testing.expect(t, play.wait_for_hover(&p, "fixture hover", 8 * time.Second), "hover text should arrive")
	play.assert_hover_visible(t, &p, true)
	// The panel renders (draw_hover runs inside the frame) and stays while the cursor rests.
	play.run_command(&p, "user.hello")
	play.assert_hover_visible(t, &p, true)
	// K toggles it off; moving the cursor dismisses it.
	play.chord(&p, "K")
	play.assert_hover_visible(t, &p, false)
	play.chord(&p, "K")
	testing.expect(t, play.wait_for_hover(&p, "fixture hover", 8 * time.Second), "hover text should arrive again")
	play.assert_hover_visible(t, &p, true)
	play.assert_cursor(t, &p, 0, 0)
	testing.expect(t, play.chord(&p, "l"), "l should inject")
	play.assert_cursor(t, &p, 0, 1)
	play.assert_hover_visible(t, &p, false)
}

@(test)
play_hover_providers_follow_rust_order :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("hover_order_fixture.odin", "print\nsecond")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should publish diagnostics")
	play.chord(&p, "K")
	play.assert_hover_visible(t, &p, true)
	// Prefer LSP when the fixture answers; Token/Diagnostics alone still prove relative order.
	_ = play.wait_for_hover(&p, "fixture hover", 2 * time.Second) ||
		play.wait_for_hover(&p, "configuration request unanswered", 2 * time.Second)

	// Rust providers(): LSP, Signature, Diagnostics, Calculator, Token (empty tabs omitted).
	n := editor.hover_provider_count(&p.app.editor)
	testing.expect(t, n >= 2, "hover should expose multiple providers")
	prev_ok := false
	prev: editor.Hover_Provider_Id
	diag_i := -1
	token_i := -1
	for i in 0 ..< n {
		prov, prov_ok := editor.hover_provider_at(&p.app.editor, i)
		testing.expect(t, prov_ok, "provider slot should exist")
		if prov.id == .Lsp {
			testing.expect_value(t, i, 0)
		}
		if prov.id == .Diagnostics {
			diag_i = i
		}
		if prov.id == .Test {
			token_i = i
		}
		if prev_ok {
			testing.expectf(
				t,
				prov.id > prev,
				"provider order: %v should come after %v (Rust providers() order)",
				prov.id,
				prev,
			)
		}
		prev = prov.id
		prev_ok = true
	}
	testing.expect(t, diag_i >= 0, "Diagnostics tab should be present under the fixture squiggle")
	testing.expect(t, token_i >= 0, "Token tab should be present")
	testing.expect(t, diag_i < token_i, "Diagnostics should precede Token (Rust providers() order)")
}

// Calculator autocomplete must use the plugin's completion source (sqrt, …), not LSP/OLS rows.
@(test)
play_calculator_autocomplete_uses_builtin_symbols :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.run_command(&p, "calculator.open")
	play.assert_focus_buffer_named(t, &p, play.CALCULATOR_INPUT)
	play.set_calculator_input(&p, "")
	play.chord(&p, "i")
	play.assert_mode(t, &p, .Insert)
	play.type_text(&p, "sq")
	// Builtin SYMBOLS only; must survive lsp poll with no language server attached.
	play.assert_autocomplete(t, &p, {"sqrt(x)"}, 0)
	play.chord(&p, "ctrl+y")
	play.assert_buffer_text(t, &p, "sqrt")
	play.assert_autocomplete_closed(t, &p)
}

@(test)
play_calculator_open_evaluate_and_switch_pane :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	for name in ([?]string{"calculator.open", "calculator.evaluate", "calculator.switch-pane"}) {
		play.assert_command_real(t, &p, name)
	}
	play.assert_package_active(t, &p, "calculator")

	// Outside a calculator buffer both commands log and do nothing.
	play.run_command(&p, "calculator.evaluate")
	play.run_command(&p, "calculator.switch-pane")
	play.assert_message_count(t, &p, "calculator.evaluate: not in a calculator buffer", 1)
	play.assert_message_count(t, &p, "calculator.switch-pane: not in a calculator buffer", 1)

	play.run_command(&p, "calculator.open")
	play.assert_focus_buffer_named(t, &p, play.CALCULATOR_INPUT)
	play.assert_buffer_contains(t, &p, "sqrt(a + b)")
	play.assert_calculator_output(t, &p, "(press ctrl+c ctrl+c to evaluate)")

	// ctrl+c ctrl+c evaluates the Input.
	play.set_calculator_input(&p, "# note\nx = 4\nx * 2 + 1\n1 / 0\nsqrt(x)\n")
	play.chord(&p, "ctrl+c")
	play.chord(&p, "ctrl+c")
	play.assert_calculator_output(t, &p, "x = 4\n9\nerror: division by zero\n2")

	// ctrl+tab flips between the Output and Input Buffers; evaluate works from either.
	play.chord(&p, "ctrl+tab")
	play.assert_focus_buffer_named(t, &p, play.CALCULATOR_OUTPUT)
	play.run_command(&p, "calculator.evaluate")
	play.assert_calculator_output(t, &p, "x = 4\n9\nerror: division by zero\n2")
	play.chord(&p, "ctrl+tab")
	play.assert_focus_buffer_named(t, &p, play.CALCULATOR_INPUT)

	// Re-opening reuses the same Buffers.
	play.run_command(&p, "calculator.open")
	play.assert_focus_buffer_named(t, &p, play.CALCULATOR_INPUT)
	count := 0
	for &b in model.active_workspace(&p.app.editor.model).buffers {
		if b.plugin == "calculator" {
			count += 1
		}
	}
	testing.expect_value(t, count, 2)

	// ctrl+c ctrl+c outside the calculator's Buffers is not the calculator's: no evaluate attempt.
	play.run_command(&p, "workspace.scratch")
	play.chord(&p, "ctrl+c")
	play.chord(&p, "ctrl+c")
	play.assert_message_count(t, &p, "calculator.evaluate: not in a calculator buffer", 1)
}

@(test)
play_acp_focus_input_and_disconnect :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	for name in ([?]string{"acp.disconnect", "acp.focus-input"}) {
		play.assert_command_real(t, &p, name)
	}

	// Outside an ACP buffer both log and do nothing.
	play.run_command(&p, "acp.focus-input")
	play.run_command(&p, "acp.disconnect")
	play.assert_message_count(t, &p, "acp.focus-input: not in an ACP buffer", 1)
	play.assert_message_count(t, &p, "acp.disconnect: not in an ACP buffer", 1)
	play.assert_mode(t, &p, .Normal)

	first, first_started := play.start_fixture_acp_agent(&p, "First")
	testing.expect(t, first_started, "first ACP session should start")
	if !first_started {
		return
	}
	testing.expect(t, play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second), "ACP transcript should arrive")
	second, second_started := play.start_fixture_acp_agent(&p, "Second")
	testing.expect(t, second_started, "second ACP session should start")
	if !second_started {
		return
	}
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 1)

	// `I` in an ACP Buffer (Normal) focuses the input: Insert at the end of the transcript.
	play.assert_mode(t, &p, .Normal)
	play.chord(&p, "I")
	play.assert_mode(t, &p, .Insert)
	play.chord(&p, "escape")
	play.assert_mode(t, &p, .Normal)
	play.run_command(&p, "acp.focus-input")
	play.assert_mode(t, &p, .Insert)
	play.chord(&p, "escape")

	// Disconnect ends the focused session and leaves the transcript.
	play.run_command(&p, "acp.disconnect")
	testing.expect(t, play.wait_owned_process(&p, second, 8 * time.Second), "disconnect should end the agent process")
	play.assert_acp_dock_entries(t, &p, {"First"}, active = 0)
	testing.expect(t, play.focused_text_has_suffix(&p, "[disconnected]"), "transcript should note the disconnect")
	play.assert_owned_process_running(t, &p, first)
	// A second disconnect on the now session-less buffer logs instead of crashing.
	play.run_command(&p, "acp.disconnect")
	play.assert_message_count(t, &p, "acp.disconnect: ACP buffer has no live session", 1)
}

// Typing an identifier opens completion without ctrl+space, and a server trigger character
// (`.` in the fixture) starts a fresh list after it.
@(test)
play_autocomplete_opens_while_typing :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("autocomplete_typing.odin", "x")
	testing.expect(t, fixture_ok, "source fixture should be written")
	defer delete(path)
	defer play.remove_fixture(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the source fixture")
	_, started := play.start_fixture_language_server(&p, path)
	testing.expect(t, started, "Language Server Session should start")
	if !started {
		return
	}
	testing.expect(t, play.wait_for_diagnostics(&p, 1, 8 * time.Second), "server should be initialized")

	play.chord(&p, "A")
	play.type_text(&p, " pr")
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "typing should open autocomplete")
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 0)

	play.type_text(&p, ".")
	play.assert_autocomplete_closed(t, &p)
	testing.expect(t, play.wait_for_autocomplete(&p, 8 * time.Second), "a trigger character should reopen it")
	play.assert_autocomplete(t, &p, {"print", "println", "sprint"}, 0)
	play.chord(&p, "ctrl+y")
	play.assert_buffer_text(t, &p, "x pr.print")

	// Leaving Insert closes it and typing in Normal never opens it.
	play.chord(&p, "escape")
	play.assert_autocomplete_closed(t, &p)
}
