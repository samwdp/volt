package plays

import "core:testing"
import "core:time"
import "libs:play"

@(test)
play_acp_dock_and_subagent_in_parent_buffer :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	first, first_started := play.start_fixture_acp_agent(&p, "First")
	testing.expect(t, first_started, "first ACP session should start through Process Registry")
	if !first_started {
		return
	}
	play.assert_owned_process_running(t, &p, first)
	testing.expect(
		t,
		play.wait_for_acp_text(&p, "Nested fixture reply", 8 * time.Second),
		"ACP Subagent traffic should appear in its parent ACP Buffer",
	)
	play.assert_acp_buffer_text(
		t,
		&p,
		"First",
		"Fixture root reply\n\n## ACP Subagent: Investigator\nNested fixture reply",
	)

	second, second_started := play.start_fixture_acp_agent(&p, "Second")
	testing.expect(t, second_started, "second ACP session should start through Process Registry")
	if !second_started {
		return
	}
	play.assert_owned_process_running(t, &p, second)
	testing.expect(
		t,
		play.wait_for_acp_text(&p, "Nested fixture reply", 8 * time.Second),
		"second ACP session should receive fixture traffic",
	)

	// Only root ACP Buffers are Dock entries. The ACP Subagent stays inside its parent.
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 1)
	play.chord(&p, "ctrl+l")
	play.assert_acp_dock_focus(t, &p, true)
	play.chord(&p, "k")
	play.assert_acp_buffer_focus(t, &p, "First")
	play.assert_acp_dock_entries(t, &p, {"First", "Second"}, active = 0)

	play.chord(&p, "ctrl+h")
	play.assert_acp_dock_focus(t, &p, false)
	play.chord(&p, "]")
	play.assert_acp_subagent_focus(t, &p, "Investigator")
}
