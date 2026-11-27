package editor

import "core:strings"
import "libs:host"
import "libs:model"
import "user:sdk"

// Hook bindings may emit hooks that run commands that emit hooks; this bounds the chain.
MAX_HOOK_DEPTH :: 8

// Runs the Plugin command `name`: each of its actions in order. False if no activated package
// registers it.
run_command :: proc(e: ^Editor, name: string) -> bool {
	cmd: host.Registered_Command
	found := false
	for candidate in e.commands {
		if candidate.name == name {
			cmd = candidate
			found = true
			break
		}
	}
	if !found {
		return false
	}
	for action in cmd.actions {
		run_action(e, action)
	}
	return true
}

// Fires the hook `name` with an optional `detail`: runs every bound command whose detail filter
// matches.
emit_hook :: proc(e: ^Editor, name: string, detail: string = "") {
	if e.hook_depth >= MAX_HOOK_DEPTH {
		log_message(e, "hook chain too deep, dropped")
		return
	}
	e.hook_depth += 1
	defer e.hook_depth -= 1
	for binding in e.hook_bindings {
		if binding.hook_name != name {
			continue
		}
		if binding.detail_filter != "" && binding.detail_filter != detail {
			continue
		}
		run_command(e, binding.command_name)
	}
}

// Diagnostic messages written by `Log_Message` actions, oldest first.
messages :: proc(e: ^Editor) -> []string {
	return e.messages[:]
}

@(private)
log_message :: proc(e: ^Editor, message: string) {
	append(&e.messages, strings.clone(message))
}

@(private)
run_action :: proc(e: ^Editor, action: sdk.Action) {
	switch action.kind {
	case .Log_Message:
		log_message(e, string(action.target))
	case .Open_Buffer:
		open_named_buffer(e, string(action.target), string(action.detail))
	case .Emit_Hook:
		emit_hook(e, string(action.target), string(action.detail))
	case .Editor_Action:
		editor_action, known := action_from_name(string(action.target))
		focused := model.focused_buffer(&e.model)
		if !known || focused == nil {
			return
		}
		apply(e, &focused.text, editor_action)
	}
}

// Surfaces the Buffer named `name`, creating it if needed: a `scratch` Buffer (the default) in
// the active Pane, or a `terminal` Buffer in the Popup.
@(private)
open_named_buffer :: proc(e: ^Editor, name, kind: string) {
	if kind == "terminal" {
		if !open_terminal(e, name) {
			log_message(e, "cannot start terminal")
		}
		return
	}
	if kind == "git-status" || name == GIT_STATUS_NAME {
		open_git_status(e)
		return
	}
	if kind != "" && kind != "scratch" {
		log_message(e, strings.concatenate({"cannot open buffer of kind ", kind}, context.temp_allocator))
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == name {
			model.focus_buffer(workspace, b.id)
			return
		}
	}
	id := model.create_buffer(&e.model, workspace, name, .Scratch)
	model.focus_buffer(workspace, id)
}
