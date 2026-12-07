package editor

import "core:strings"
import "libs:host"
import "libs:model"
import "user:sdk"

// Hook bindings may emit hooks that run commands that emit hooks; this bounds the chain.
MAX_HOOK_DEPTH :: 8

// Runs the Plugin command `name`: each of its actions in order. False if no activated package
// registers it. `workspace.reload-user-library` also invokes the host reload callback.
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
	e.last_command = cmd.name
	for action in cmd.actions {
		run_action(e, action, cmd.package_name)
	}
	if name == "workspace.reload-user-library" && e.reload_user_library != nil {
		_ = e.reload_user_library(e.reload_user_library_ctx)
	}
	return true
}

set_reload_user_library :: proc(e: ^Editor, cb: proc(data: rawptr) -> bool, ctx: rawptr) {
	e.reload_user_library = cb
	e.reload_user_library_ctx = ctx
}

set_hot_reload_after_compile :: proc(
	e: ^Editor,
	cb: proc(data: rawptr, workspace_root: string) -> bool,
	ctx: rawptr,
) {
	e.hot_reload_after_compile = cb
	e.hot_reload_after_compile_ctx = ctx
}

// Fires the hook `name` with an optional `detail`: runs every bound command whose detail filter
// matches. `plugin.reload-user-library` is host-owned and invokes the reload callback.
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
	if name == "plugin.reload-user-library" && e.reload_user_library != nil {
		// Avoid a double reload when run_command already handled workspace.reload-user-library.
		if e.last_command != "workspace.reload-user-library" {
			_ = e.reload_user_library(e.reload_user_library_ctx)
		}
	}
}

// Diagnostic messages written by `Log_Message` actions, oldest first.
messages :: proc(e: ^Editor) -> []string {
	return e.messages[:]
}

// Appends a diagnostic line (plugin Log_Message actions and host reload/compile status).
log_message :: proc(e: ^Editor, message: string) {
	append(&e.messages, strings.clone(message))
}

@(private)
run_action :: proc(e: ^Editor, action: sdk.Action, package_name: string) {
	switch action.kind {
	case .Native:
		if action.handler != nil {
			run_native(e, action.handler, package_name)
		}
	case .Log_Message:
		log_message(e, string(action.target))
	case .Open_Buffer:
		open_named_buffer(e, string(action.target), string(action.detail))
	case .Emit_Hook:
		emit_hook(e, string(action.target), string(action.detail))
	case .Editor_Action:
		if git_run_named(e, string(action.target)) {
			return
		}
		editor_action, known := action_from_name(string(action.target))
		if !known {
			log_message(e, strings.concatenate({"unknown editor action: ", string(action.target)}, context.temp_allocator))
			return
		}
		focused := model.focused_buffer(&e.model)
		if focused == nil {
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
