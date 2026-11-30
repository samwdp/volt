package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:editor"
import "libs:play"
import "libs:process"

// Bare `agent` must resolve to agent.cmd (PATH or %LOCALAPPDATA%\cursor-agent) and spawn via cmd wrap.
@(test)
play_resolve_and_launch_agent_cmd :: proc(t: ^testing.T) {
	resolved, ok := process.resolve_program("agent", context.temp_allocator)
	testing.expect(t, ok, "agent should resolve on PATH or LOCALAPPDATA\\cursor-agent")
	if !ok {
		return
	}
	lower := strings.to_lower(resolved, context.temp_allocator)
	testing.expectf(
		t,
		strings.has_suffix(lower, "agent.cmd") || strings.has_suffix(lower, "agent.exe"),
		"resolved agent path: %s",
		resolved,
	)

	reg: process.Process_Registry
	process.init(&reg)
	defer process.destroy(&reg)
	id, launched := process.launch(&reg, process.Process_Launch {
		program = "agent",
		args = {"--version"},
		workspace = 1,
	})
	testing.expect(t, launched, "CreateProcess should start agent via resolved .cmd + cmd.exe wrap")
	if !launched {
		return
	}
	deadline := time.now()
	exited := false
	out := ""
	for time.since(deadline) < 8 * time.Second {
		chunk, _ := process.drain_stdout(&reg, id, context.temp_allocator)
		if len(chunk) > 0 {
			out = strings.concatenate({out, chunk}, context.temp_allocator)
		}
		_, done, _, _ := process.query(&reg, id)
		if done {
			exited = true
			break
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expectf(t, exited, "agent --version should exit after spawn; out=%q", out)
}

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
		play.wait_for_acp_text(&p, "## ACP Subagent: Investigator [+]", 8 * time.Second),
		"ACP Subagent traffic should appear in its parent ACP Buffer",
	)
	play.assert_acp_buffer_text(
		t,
		&p,
		"First",
		strings.concatenate(
			{
				"Fixture root reply\n\n## ACP Subagent: Investigator [+]",
				fmt.tprintf(editor.ACP_INPUT_HEADER_FMT, "ready"),
			},
			context.temp_allocator,
		),
	)

	second, second_started := play.start_fixture_acp_agent(&p, "Second")
	testing.expect(t, second_started, "second ACP session should start through Process Registry")
	if !second_started {
		return
	}
	play.assert_owned_process_running(t, &p, second)
	testing.expect(
		t,
		play.wait_for_acp_text(&p, "## ACP Subagent: Investigator [+]", 8 * time.Second),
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
	// `]` is also a prefix of `] q` (quickfix); fire the short binding after the ambiguous wait.
	play.flush_keys(&p)
	play.assert_acp_subagent_focus(t, &p, "Investigator")
	play.chord(&p, "z")
	play.chord(&p, "a")
	play.assert_acp_buffer_text(
		t,
		&p,
		"First",
		strings.concatenate(
			{
				"Fixture root reply\n\n## ACP Subagent: Investigator [-]\nNested fixture reply",
				fmt.tprintf(editor.ACP_INPUT_HEADER_FMT, "ready"),
			},
			context.temp_allocator,
		),
	)
}
