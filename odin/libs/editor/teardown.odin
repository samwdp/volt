package editor

import "clients:acp_client"
import "clients:lsp_client"
import "libs:model"
import "libs:process"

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

	lsp_tagged := process.tagged(&e.processes, e.lsp.process_id, tag)
	terminal_tagged := e.terminal.open && process.tagged(&e.processes, e.terminal.process, tag)
	stream_tagged := e.stream.open && process.tagged(&e.processes, e.stream.process, tag)

	process.close_workspace(&e.processes, tag)

	if lsp_tagged {
		// A Share Key survivor keeps running for its other Workspaces: free the session only.
		if owned_process_running(e, e.lsp.process_id) {
			e.lsp.process_id = 0
		}
		lsp_client.destroy(&e.lsp)
	}
	if terminal_tagged {
		e.terminal = {}
	}
	if stream_tagged {
		e.stream = {}
	}
	if e.picker.open {
		clear(&e.picker.rows)
		e.picker.open = false
	}
	for i := len(e.acp_sessions) - 1; i >= 0; i -= 1 {
		if e.acp_sessions[i].workspace != id {
			continue
		}
		acp_client.destroy(&e.acp_sessions[i].client)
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
		e.vim.pending = {}
		e.vim.pending_count = 0
	}
	return model.close_workspace(&e.model, index)
}

// Application Quit: one global teardown of the Process Registry (not a loop of Workspace Closes),
// then drops every session that referenced those processes. Safe to run more than once.
quit :: proc(e: ^Editor) {
	process.quit(&e.processes)
	lsp_client.destroy(&e.lsp)
	for &session in e.acp_sessions {
		acp_client.destroy(&session.client)
	}
	clear(&e.acp_sessions)
	e.acp_dock = {}
	e.terminal = {}
	e.stream = {}
}
