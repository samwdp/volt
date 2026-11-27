package editor

import "core:strings"
import "clients:acp_client"
import "libs:buffer"
import "libs:model"
import "libs:process"

Acp_Session :: struct {
	client:    acp_client.Session,
	workspace: model.Workspace_Id,
	buffer:    model.Buffer_Id,
}

// The ACP Dock lists only root ACP Buffers. ACP Subagents remain regions in their parent Buffer.
Acp_Dock :: struct {
	open:    bool,
	focused: bool,
	active:  int,
}

start_acp_session :: proc(
	e: ^Editor,
	label: string,
	program: string,
	args: []string,
	cwd: string,
) -> (
	Owned_Process_Id,
	bool,
) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(label) == 0 {
		return 0, false
	}
	client, ok := acp_client.start(
		&e.processes,
		program,
		args,
		cwd,
		process.Workspace_Tag(int(workspace.id)),
		e.model.allocator,
	)
	if !ok {
		return 0, false
	}
	buffer_id := model.create_buffer(&e.model, workspace, label, .Acp)
	if !model.focus_buffer(workspace, buffer_id) {
		acp_client.destroy(&client)
		return 0, false
	}
	append(&e.acp_sessions, Acp_Session {
		client = client,
		workspace = workspace.id,
		buffer = buffer_id,
	})
	e.acp_dock.open = true
	e.acp_dock.active = len(e.acp_sessions) - 1
	return client.process_id, true
}

poll_acp :: proc(e: ^Editor) {
	for &session in e.acp_sessions {
		acp_client.poll(&session.client)
		if !session.client.changed {
			continue
		}
		workspace := acp_workspace(e, session.workspace)
		target := model.find_buffer(workspace, session.buffer)
		if target == nil {
			continue
		}
		text := acp_client.display_text(&session.client, context.temp_allocator)
		buffer.load(&target.text, text)
		session.client.changed = false
	}
}

acp_dock_focus :: proc(e: ^Editor) {
	if len(e.acp_sessions) == 0 {
		return
	}
	e.acp_dock.open = true
	e.acp_dock.focused = true
}

acp_dock_leave :: proc(e: ^Editor) {
	e.acp_dock.focused = false
}

acp_dock_cycle :: proc(e: ^Editor, forward: bool) -> bool {
	if len(e.acp_sessions) == 0 {
		return false
	}
	if forward {
		e.acp_dock.active = (e.acp_dock.active + 1) % len(e.acp_sessions)
	} else {
		e.acp_dock.active = (e.acp_dock.active - 1 + len(e.acp_sessions)) % len(e.acp_sessions)
	}
	session := &e.acp_sessions[e.acp_dock.active]
	workspace := acp_workspace(e, session.workspace)
	if workspace == nil {
		return false
	}
	for candidate, i in e.model.window.workspaces {
		if candidate.id == session.workspace {
			e.model.window.active_workspace = i
			break
		}
	}
	return model.focus_buffer(workspace, session.buffer)
}

acp_dock_focused :: proc(e: ^Editor) -> bool {
	return e.acp_dock.focused
}

acp_subagent_select :: proc(e: ^Editor, forward: bool) -> bool {
	session := focused_acp_session(e)
	if session == nil || !acp_client.select_subagent(&session.client, forward) {
		return false
	}
	workspace := acp_workspace(e, session.workspace)
	target := model.find_buffer(workspace, session.buffer)
	if target == nil {
		return false
	}
	buffer.set_cursor(&target.text, acp_client.selected_subagent_offset(&session.client))
	return true
}

acp_selected_subagent_title :: proc(e: ^Editor) -> string {
	session := focused_acp_session(e)
	if session == nil {
		return ""
	}
	return acp_client.selected_subagent_title(&session.client)
}

acp_session_connected :: proc(e: ^Editor, id: Owned_Process_Id) -> bool {
	for &session in e.acp_sessions {
		if session.client.process_id == id {
			return session.client.connected
		}
	}
	return false
}

@(private)
focused_acp_session :: proc(e: ^Editor) -> ^Acp_Session {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Acp {
		return nil
	}
	workspace := model.active_workspace(&e.model)
	for &session in e.acp_sessions {
		if session.workspace == workspace.id && session.buffer == focused.id {
			return &session
		}
	}
	return nil
}

@(private)
acp_workspace :: proc(e: ^Editor, id: model.Workspace_Id) -> ^model.Workspace {
	for &workspace in e.model.window.workspaces {
		if workspace.id == id {
			return &workspace
		}
	}
	return nil
}

acp_buffer_by_name :: proc(e: ^Editor, name: string) -> ^model.Buffer {
	for &session in e.acp_sessions {
		workspace := acp_workspace(e, session.workspace)
		target := model.find_buffer(workspace, session.buffer)
		if target != nil && target.name == name {
			return target
		}
	}
	return nil
}

acp_dock_labels :: proc(e: ^Editor, allocator := context.allocator) -> []string {
	labels := make([dynamic]string, 0, len(e.acp_sessions), allocator)
	for &session in e.acp_sessions {
		workspace := acp_workspace(e, session.workspace)
		target := model.find_buffer(workspace, session.buffer)
		if target != nil {
			append(&labels, strings.clone(target.name, allocator))
		}
	}
	return labels[:]
}
