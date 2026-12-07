package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:acp_client"
import "libs:editor"
import "libs:play"
import "libs:process"

// Bare `grok` must resolve to grok.cmd / agent-host (PATH, cursor-agent, or ~/.grok/bin) and spawn.
@(test)
play_resolve_and_launch_grok_cmd :: proc(t: ^testing.T) {
	resolved, ok := process.resolve_program("grok", context.temp_allocator)
	testing.expect(t, ok, "grok should resolve on PATH, LOCALAPPDATA\\cursor-agent, or USERPROFILE\\.grok\\bin")
	if !ok {
		return
	}
	lower := strings.to_lower(resolved, context.temp_allocator)
	testing.expectf(
		t,
		strings.has_suffix(lower, "grok.cmd") ||
		strings.has_suffix(lower, "grok.exe") ||
		strings.has_suffix(lower, "agent-host.exe"),
		"resolved grok path: %s",
		resolved,
	)

	reg: process.Process_Registry
	process.init(&reg)
	defer process.destroy(&reg)
	id, launched := process.launch(&reg, process.Process_Launch {
		program = "grok",
		args = {"--version"},
		workspace = 1,
	})
	testing.expect(t, launched, "CreateProcess should start grok via resolved shim + cmd.exe wrap")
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
	testing.expectf(t, exited, "grok --version should exit after spawn; out=%q", out)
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
	fold_closed := acp_client.subagent_fold_glyph(false)
	sub_closed := fmt.aprintf("## ACP Subagent: Investigator %s", fold_closed)
	defer delete(sub_closed)
	testing.expect(
		t,
		play.wait_for_acp_text(&p, sub_closed, 8 * time.Second),
		"ACP Subagent traffic should appear in its parent ACP Buffer",
	)
	play.assert_acp_buffer_text(
		t,
		&p,
		"First",
		strings.concatenate(
			{
				"Fixture root reply\n\n",
				sub_closed,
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
		play.wait_for_acp_text(&p, sub_closed, 8 * time.Second),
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
	fold_open := acp_client.subagent_fold_glyph(true)
	play.assert_acp_buffer_text(
		t,
		&p,
		"First",
		strings.concatenate(
			{
				"Fixture root reply\n\n## ACP Subagent: Investigator ",
				fold_open,
				"\nInvestigate the failure.\nNested fixture reply",
				fmt.tprintf(editor.ACP_INPUT_HEADER_FMT, "ready"),
			},
			context.temp_allocator,
		),
	)
}

// ACP Dock lists only sessions owned by the active Workspace — no cross-workspace leak.
@(test)
play_acp_dock_scoped_to_active_workspace :: proc(t: ^testing.T) {
	root_a, wrote_a := play.fixture_tree("acp_dock_ws_a", {"a.txt"})
	testing.expect(t, wrote_a, "fixture tree a")
	defer delete(root_a)
	defer play.remove_fixture_tree(root_a)
	root_b, wrote_b := play.fixture_tree("acp_dock_ws_b", {"b.txt"})
	testing.expect(t, wrote_b, "fixture tree b")
	defer delete(root_b)
	defer play.remove_fixture_tree(root_b)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root_a), "open workspace a")
	_, a_ok := play.start_fixture_acp_agent(&p, "Alpha")
	testing.expect(t, a_ok, "ACP session in a")
	if !a_ok {
		return
	}
	play.assert_acp_dock_entries(t, &p, {"Alpha"}, active = 0)

	testing.expect(t, play.open_project_workspace(&p, root_b), "open workspace b")
	play.assert_acp_dock_entries(t, &p, []string{}, active = 0)
	testing.expect(t, !editor.acp_dock_open(&p.app.editor), "dock stays closed with no local sessions")

	_, b_ok := play.start_fixture_acp_agent(&p, "Beta")
	testing.expect(t, b_ok, "ACP session in b")
	if !b_ok {
		return
	}
	play.assert_acp_dock_entries(t, &p, {"Beta"}, active = 0)
	testing.expect_value(t, len(p.app.editor.acp_sessions), 2)

	// Switch back: only Alpha is a Dock card; Beta stays bound to b.
	a_index := -1
	for workspace, i in p.app.editor.model.window.workspaces {
		if workspace.root == root_a {
			a_index = i
			break
		}
	}
	testing.expect(t, a_index >= 0, "workspace a still open")
	testing.expect(t, editor.switch_workspace(&p.app.editor, a_index), "switch back to a")
	play.frames(&p, 1)
	play.assert_project_workspace(t, &p, root_a)
	play.assert_acp_dock_entries(t, &p, {"Alpha"}, active = 0)
}

// Catalog protocol_version auto/1/2 against the fixture (negotiate; no agent-id hardcoding).
@(test)
play_acp_protocol_version_auto_v1_v2 :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	cases := [?]struct {
		label: string,
		pref:  editor.Acp_Protocol_Preference,
		want:  int,
	} {
		{"Auto", .Auto, 2},
		{"PinV1", .V1, 1},
		{"PinV2", .V2, 2},
	}
	for c in cases {
		id, started := play.start_fixture_acp_agent(&p, c.label, c.pref)
		testing.expectf(t, started, "%s should start", c.label)
		if !started {
			continue
		}
		testing.expectf(
			t,
			play.wait_for_acp_text(&p, "Fixture root reply", 8 * time.Second),
			"%s should connect",
			c.label,
		)
		session: ^editor.Acp_Session
		for &s in p.app.editor.acp_sessions {
			if s.client.process_id == id {
				session = &s
				break
			}
		}
		testing.expectf(t, session != nil, "%s session exists", c.label)
		if session == nil {
			continue
		}
		testing.expect_value(t, session.client.protocol_version, c.want)
		testing.expect_value(t, session.client.state, acp_client.State.Ready)
	}
}
