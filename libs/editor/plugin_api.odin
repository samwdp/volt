package editor

import "base:runtime"
import "core:strings"
import "libs:buffer"
import "libs:host"
import "libs:model"
import "user:sdk"

// Host side of the Plugin SDK `Host_Api`: what a User Library Native action may do to the editor.
// Buffers a package creates here are Scratch Buffers tagged with its name; only that package may
// rewrite them or set their panel, and its `.Plugin_Buffer` bindings apply while one is focused.

@(private)
Native_Call :: struct {
	editor:       ^Editor,
	package_name: string,
	ctx:          runtime.Context,
}

@(private)
run_native :: proc(e: ^Editor, handler: sdk.Native_Handler, package_name: string) {
	call := Native_Call{e, package_name, context}
	api := sdk.Host_Api {
		ctx              = &call,
		log              = api_log,
		focused_buffer   = api_focused_buffer,
		buffer_text      = api_buffer_text,
		set_buffer_text  = api_set_buffer_text,
		focus_buffer     = api_focus_buffer,
		set_buffer_panel = api_set_buffer_panel,
	}
	handler(&api)
}

// The completion source a package declared for the focused Buffer, or nil.
plugin_completion_source :: proc(e: ^Editor, focused: ^model.Buffer) -> ^host.Registered_Completion_Source {
	if focused == nil || focused.plugin == "" {
		return nil
	}
	for &source in e.completion_sources {
		if source.package_name == focused.plugin && source.buffer == focused.name {
			return &source
		}
	}
	return nil
}

// A Buffer named `name` in the active Workspace, preferring one the calling package owns.
@(private)
api_find_buffer :: proc(call: ^Native_Call, name: string) -> ^model.Buffer {
	workspace := model.active_workspace(&call.editor.model)
	if workspace == nil {
		return nil
	}
	found: ^model.Buffer
	for &b in workspace.buffers {
		if b.name != name {
			continue
		}
		if b.plugin == call.package_name {
			return &b
		}
		if found == nil {
			found = &b
		}
	}
	return found
}

@(private)
api_log :: proc "c" (ctx: rawptr, message: sdk.Text) {
	call := (^Native_Call)(ctx)
	context = call.ctx
	log_message(call.editor, sdk.text_string(message))
}

@(private)
api_focused_buffer :: proc "c" (ctx: rawptr) -> sdk.Text {
	call := (^Native_Call)(ctx)
	context = call.ctx
	focused := model.focused_buffer(&call.editor.model)
	return sdk.text_of(focused.name if focused != nil else "")
}

@(private)
api_buffer_text :: proc "c" (ctx: rawptr, name: sdk.Text, text: ^sdk.Text) -> bool {
	call := (^Native_Call)(ctx)
	context = call.ctx
	b := api_find_buffer(call, sdk.text_string(name))
	if b == nil {
		return false
	}
	text^ = sdk.text_of(buffer.contents(&b.text, context.temp_allocator))
	return true
}

@(private)
api_set_buffer_text :: proc "c" (ctx: rawptr, name, text: sdk.Text) -> bool {
	call := (^Native_Call)(ctx)
	context = call.ctx
	buffer_name := sdk.text_string(name)
	b := api_find_buffer(call, buffer_name)
	if b == nil {
		workspace := model.active_workspace(&call.editor.model)
		if workspace == nil {
			return false
		}
		id := model.create_buffer(&call.editor.model, workspace, buffer_name, .Scratch)
		b = model.find_buffer(workspace, id)
		b.plugin = strings.clone(call.package_name, call.editor.model.allocator)
	}
	if b.plugin != call.package_name {
		return false
	}
	buffer.load(&b.text, sdk.text_string(text))
	return true
}

@(private)
api_focus_buffer :: proc "c" (ctx: rawptr, name: sdk.Text) -> bool {
	call := (^Native_Call)(ctx)
	context = call.ctx
	e := call.editor
	b := api_find_buffer(call, sdk.text_string(name))
	workspace := model.active_workspace(&e.model)
	if b == nil || workspace == nil {
		return false
	}
	target := b.id
	if focused := model.focused_buffer(&e.model); focused != nil && e.vim.mode != .Normal {
		apply(e, &focused.text, .Normal_Enter)
	}
	reset_vim_pending(e)
	return model.focus_buffer(workspace, target)
}

@(private)
api_set_buffer_panel :: proc "c" (ctx: rawptr, name, title, text: sdk.Text) -> bool {
	call := (^Native_Call)(ctx)
	context = call.ctx
	b := api_find_buffer(call, sdk.text_string(name))
	if b == nil || b.plugin != call.package_name {
		return false
	}
	allocator := call.editor.model.allocator
	delete(b.panel_title, allocator)
	delete(b.panel_text, allocator)
	b.panel_title = strings.clone(sdk.text_string(title), allocator)
	b.panel_text = strings.clone(sdk.text_string(text), allocator)
	return true
}
