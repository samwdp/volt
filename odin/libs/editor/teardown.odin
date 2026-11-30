package editor

import "libs:model"
import "libs:process"
import "libs:pty"

// Process Launch of an Owned Process under a Share Key, tagged to the active Workspace.
// A live Owned Process with the same Share Key is joined instead of started again; it dies
// when the last Workspace tag is removed. No Popup opens.
launch_shared_process :: proc(
	e: ^Editor,
	share_key, program: string,
	args: []string,
) -> (
	id: Owned_Process_Id,
	ok: bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(share_key) == 0 {
		return 0, false
	}
	return process.launch(
		&e.processes,
		{program = program, args = args, workspace = process.Workspace_Tag(int(workspace.id)), share_key = share_key},
	)
}

// Number of Owned Processes in the Process Registry.
process_count :: proc(e: ^Editor) -> int {
	return process.count(&e.processes)
}

// Workspace Close: tears down the Project Workspace at `index`. Owned Processes tagged only to it
// die; Share Key processes die when this was their last tag. Editor state bound to those
// processes (Language Server Session, ACP sessions, terminal, Command Stream) goes with them.
// False for the Default Workspace or an unknown index.
close_workspace :: proc(e: ^Editor, index: int) -> bool {
	if index < 0 || index >= len(e.model.window.workspaces) || e.model.window.workspaces[index].is_default {
		return false
	}
	id := e.model.window.workspaces[index].id
	tag := process.Workspace_Tag(int(id))
	was_active := index == e.model.window.active_workspace

	terminal_tagged := e.terminal.open && process.tagged(&e.processes, e.terminal.process, tag)
	stream_tagged := e.stream.open && process.tagged(&e.processes, e.stream.process, tag)

	process.close_workspace(&e.processes, tag)

	lsp_stop_workspace(e, id)
	if terminal_tagged {
		pty.destroy_terminal(&e.terminal)
	}
	if stream_tagged {
		e.stream = {}
	}
	if e.picker.open {
		clear(&e.picker.items)
		clear(&e.picker.rows)
		delete(e.picker.query)
		e.picker.query = ""
		e.picker.open = false
	}
	delete(e.picker.restore_title)
	e.picker.restore_title = ""
	e.picker.restore_active = false
	for i := len(e.acp_sessions) - 1; i >= 0; i -= 1 {
		if e.acp_sessions[i].workspace != id {
			continue
		}
		acp_session_release(e, &e.acp_sessions[i])
		ordered_remove(&e.acp_sessions, i)
		if i < e.acp_dock.active {
			e.acp_dock.active -= 1
		}
	}
	e.acp_dock.active = clamp(e.acp_dock.active, 0, max(len(e.acp_sessions) - 1, 0))
	if len(e.acp_sessions) == 0 {
		e.acp_dock = {}
	}

	if was_active {
		e.vim.mode = .Normal
		e.vim.replace_mode = false
		e.vim.visual_linewise = false
		e.vim.visual_block = false
		reset_vim_pending(e)
	}
	return model.close_workspace(&e.model, index)
}

// Application Quit: one global teardown of the Process Registry (not a loop of Workspace Closes),
// then drops every session that referenced those processes. Safe to run more than once.
quit :: proc(e: ^Editor) {
	lsp_stop_workspace(e, 0, all = true)
	process.quit(&e.processes)
	for &session in e.acp_sessions {
		acp_session_release(e, &session)
	}
	clear(&e.acp_sessions)
	e.acp_dock = {}
	pty.destroy_terminal(&e.terminal)
	e.stream = {}
}
