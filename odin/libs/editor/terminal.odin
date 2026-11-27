package editor

import "libs:input"
import "libs:model"
import "libs:process"
import "libs:pty"

TERMINAL_SHELL :: "cmd.exe" when ODIN_OS == .Windows else "/bin/sh"

// Opens the terminal Buffer `name` in the Popup, starting its shell on a pseudo console as an
// Owned Process. A terminal whose shell is still running is refocused instead.
open_terminal :: proc(e: ^Editor, name: string) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if e.terminal.open && owned_process_running(e, e.terminal.process) {
		if existing := model.find_buffer(workspace, e.terminal.buffer); existing != nil {
			return model.open_popup(&e.model, workspace, name, existing.id, .Terminal)
		}
	}
	id := process.launch_terminal(&e.processes, {
		program = TERMINAL_SHELL,
		workspace = process.Workspace_Tag(int(workspace.id)),
	}) or_return
	buffer_id := model.create_buffer(&e.model, workspace, name, .Terminal)
	if !model.open_popup(&e.model, workspace, name, buffer_id, .Terminal) {
		process.terminate(&e.processes, id)
		return false
	}
	e.terminal = {
		open    = true,
		process = id,
		buffer  = buffer_id,
	}
	return true
}

// The Owned Process behind the terminal, if one was started.
terminal_process :: proc(e: ^Editor) -> (Owned_Process_Id, bool) {
	return e.terminal.process, e.terminal.open
}

// Feeds input aimed at the focused terminal Buffer to its shell. False for chords the terminal
// leaves to the keymap.
@(private)
terminal_input :: proc(e: ^Editor, event: input.Event) -> bool {
	switch ev in event {
	case input.Text:
		pty.send_text(&e.processes, &e.terminal, ev.text)
		return true
	case input.Chord:
		bytes, is_terminal_key := pty.chord_bytes(ev)
		if is_terminal_key {
			pty.send_text(&e.processes, &e.terminal, bytes)
			return true
		}
		// Printable keys arrive again as Text, so they must not reach Popup-scoped bindings.
		return .Ctrl not_in ev.mods && .Alt not_in ev.mods
	}
	return false
}

@(private)
poll_terminal :: proc(e: ^Editor) {
	if !e.terminal.open {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	if b := model.find_buffer(workspace, e.terminal.buffer); b != nil {
		pty.poll(&e.processes, &e.terminal, &b.text)
	}
}
