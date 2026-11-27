package plays

import "core:testing"
import "libs:editor"
import "libs:play"

// A command that outlives every Play unless the Process Registry kills it.
@(private = "file")
SLEEP_ARGS :: []string{"-NoProfile", "-Command", "Start-Sleep -Seconds 120"}

// Boots a fresh Play, or reports why it could not.
@(private = "file")
open_play :: proc(t: ^testing.T) -> (p: play.Play, ok: bool) {
	p, ok = play.open()
	testing.expect(t, ok, "Play should open the editor")
	return
}

// Starts a Language Server Session, an ACP session and a terminal in the active Workspace.
@(private = "file")
Started :: struct {
	lsp:      editor.Owned_Process_Id,
	acp:      editor.Owned_Process_Id,
	terminal: editor.Owned_Process_Id,
}

@(private = "file")
start_owned_processes :: proc(t: ^testing.T, p: ^play.Play, source: string, label: string) -> (started: Started, ok: bool) {
	lsp_ok, acp_ok, terminal_ok: bool
	started.lsp, lsp_ok = play.start_fixture_language_server(p, source)
	testing.expect(t, lsp_ok, "Language Server Session should start through Process Launch")
	started.acp, acp_ok = play.start_fixture_acp_agent(p, label)
	testing.expect(t, acp_ok, "ACP session should start through Process Launch")
	terminal_ok = play.run_command(p, "terminal.popup")
	testing.expect(t, terminal_ok, "terminal.popup should run")
	started.terminal, terminal_ok = play.terminal_process(p)
	testing.expect(t, terminal_ok, "terminal should be backed by an Owned Process")
	ok = lsp_ok && acp_ok && terminal_ok
	if ok {
		play.assert_owned_process_running(t, p, started.lsp)
		play.assert_owned_process_running(t, p, started.acp)
		play.assert_owned_process_running(t, p, started.terminal)
	}
	return
}

@(test)
play_workspace_close_kills_only_its_owned_processes :: proc(t: ^testing.T) {
	root_a, wrote_a := play.fixture_tree("teardown_a", {"a.txt"})
	testing.expect(t, wrote_a, "fixture tree should be written")
	defer delete(root_a)
	defer play.remove_fixture_tree(root_a)
	root_b, wrote_b := play.fixture_tree("teardown_b", {"b.txt"})
	testing.expect(t, wrote_b, "fixture tree should be written")
	defer delete(root_b)
	defer play.remove_fixture_tree(root_b)
	source, source_ok := play.write_fixture("teardown_lsp.odin", "pri")
	testing.expect(t, source_ok, "source fixture should be written")
	defer delete(source)
	defer play.remove_fixture(source)

	p, ok := open_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	// Workspace b owns a survivor ACP session and External Command.
	testing.expect(t, play.open_project_workspace(&p, root_b), "Workspace b should open")
	survivor_acp, survivor_acp_ok := play.start_fixture_acp_agent(&p, "Survivor")
	testing.expect(t, survivor_acp_ok, "survivor ACP session should start")
	survivor_command, survivor_command_ok := play.launch_external_command(&p, "powershell.exe", SLEEP_ARGS)
	testing.expect(t, survivor_command_ok, "survivor External Command should start")
	if !survivor_acp_ok || !survivor_command_ok {
		return
	}

	// Workspace a owns LSP, terminal and ACP Owned Processes.
	testing.expect(t, play.open_project_workspace(&p, root_a), "Workspace a should open")
	play.assert_project_workspace(t, &p, root_a)
	started, started_ok := start_owned_processes(t, &p, source, "Doomed")
	if !started_ok {
		return
	}
	play.assert_process_count(t, &p, 5)

	// Workspace Close on a (a Popup holds focus, so run the command directly).
	testing.expect(t, play.run_command(&p, "workspace.close"), "workspace.close should run")
	play.assert_workspace_count(t, &p, 2)
	play.assert_project_workspace(t, &p, root_b)
	play.assert_owned_process_gone(t, &p, started.lsp)
	play.assert_owned_process_gone(t, &p, started.acp)
	play.assert_owned_process_gone(t, &p, started.terminal)
	play.assert_owned_process_running(t, &p, survivor_acp)
	play.assert_owned_process_running(t, &p, survivor_command)
}

@(test)
play_application_quit_empties_process_registry :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("teardown_quit", {"q.txt"})
	testing.expect(t, wrote, "fixture tree should be written")
	defer delete(root)
	defer play.remove_fixture_tree(root)
	source, source_ok := play.write_fixture("teardown_quit_lsp.odin", "pri")
	testing.expect(t, source_ok, "source fixture should be written")
	defer delete(source)
	defer play.remove_fixture(source)

	p, ok := open_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "Workspace should open")
	started, started_ok := start_owned_processes(t, &p, source, "Quitting")
	if !started_ok {
		return
	}
	command, command_ok := play.launch_external_command(&p, "powershell.exe", SLEEP_ARGS)
	testing.expect(t, command_ok, "External Command should start")
	play.assert_process_count(t, &p, 4)

	testing.expect(t, play.application_quit(&p), "Application Quit should run")
	play.assert_process_count(t, &p, 0)
	// Quit forgets entries: nothing is registered, so nothing can be running.
	play.assert_owned_process_gone(t, &p, started.lsp)
	play.assert_owned_process_gone(t, &p, started.acp)
	play.assert_owned_process_gone(t, &p, started.terminal)
	play.assert_owned_process_gone(t, &p, command)
}

@(test)
play_share_key_process_dies_with_last_workspace_tag :: proc(t: ^testing.T) {
	root_a, wrote_a := play.fixture_tree("teardown_share_a", {"a.txt"})
	testing.expect(t, wrote_a, "fixture tree should be written")
	defer delete(root_a)
	defer play.remove_fixture_tree(root_a)
	root_b, wrote_b := play.fixture_tree("teardown_share_b", {"b.txt"})
	testing.expect(t, wrote_b, "fixture tree should be written")
	defer delete(root_b)
	defer play.remove_fixture_tree(root_b)

	p, ok := open_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root_a), "Workspace a should open")
	first, first_ok := play.launch_shared_process(&p, "shared-server", "powershell.exe", SLEEP_ARGS)
	testing.expect(t, first_ok, "shared Owned Process should start in a")
	testing.expect(t, play.open_project_workspace(&p, root_b), "Workspace b should open")
	second, second_ok := play.launch_shared_process(&p, "shared-server", "powershell.exe", SLEEP_ARGS)
	testing.expect(t, second_ok, "same Share Key should join the Owned Process from b")
	if !first_ok || !second_ok {
		return
	}
	testing.expect(t, first == second, "one Share Key should map to one Owned Process")
	play.assert_process_count(t, &p, 1)
	play.assert_owned_process_running(t, &p, first)

	// Close a (cycle back to it first): b's tag keeps the process alive.
	testing.expect(t, play.keys(&p, "gt"), "g t should cycle to the other Project Workspace")
	play.assert_project_workspace(t, &p, root_a)
	testing.expect(t, play.keys(&p, "gx"), "g x should close a")
	play.assert_workspace_count(t, &p, 2)
	play.assert_owned_process_running(t, &p, first)

	// Closing the last tagged Workspace kills it.
	play.assert_project_workspace(t, &p, root_b)
	testing.expect(t, play.keys(&p, "gx"), "g x should close b")
	play.assert_workspace_count(t, &p, 1)
	play.assert_owned_process_gone(t, &p, first)
}

// Default Workspace is never closed, so its processes survive `workspace.close`.
@(test)
play_workspace_close_refuses_default_workspace :: proc(t: ^testing.T) {
	p, ok := open_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	id, started := play.launch_external_command(&p, "powershell.exe", SLEEP_ARGS)
	testing.expect(t, started, "External Command should start in the Default Workspace")
	if !started {
		return
	}
	testing.expect(t, play.run_command(&p, "workspace.close"), "workspace.close should run")
	play.assert_workspace_count(t, &p, 1)
	play.assert_owned_process_running(t, &p, id)
}
