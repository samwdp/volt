package editor

import "core:fmt"
import "core:strings"
import "clients:lsp_client"
import "libs:buffer"
import "libs:model"

// `lsp.stop`, `lsp.restart` and `lsp.log`. A stopped server stays stopped (focusing its files no
// longer autostarts it) until `lsp.start` or `lsp.restart`.

LSP_LOG_BUFFER :: "*lsp log*"

// lsp.stop: ends the focused Buffer's server.
lsp_stop_focused :: proc(e: ^Editor) -> bool {
	server, _ := lsp_for_buffer(e, model.focused_buffer(&e.model))
	if server == nil {
		log_message(e, "lsp: no language server for this buffer")
		return false
	}
	name := strings.clone(server.server_id if len(server.server_id) > 0 else "language server", context.temp_allocator)
	if len(server.server_id) > 0 && !lsp_is_stopped(e, server.server_id) {
		append(&e.lsp_stopped_ids, strings.clone(server.server_id, e.model.allocator))
	}
	lsp_stop_server(e, server.serial)
	log_message(e, fmt.tprintf("lsp: stopped %s; lsp.start starts it again", name))
	return true
}

// lsp.restart: stops the focused Buffer's server (if any) and starts it again.
lsp_restart_focused :: proc(e: ^Editor) {
	if server, _ := lsp_for_buffer(e, model.focused_buffer(&e.model)); server != nil {
		lsp_stop_server(e, server.serial)
	}
	lsp_start_focused(e)
}

@(private)
lsp_is_stopped :: proc(e: ^Editor, server_id: string) -> bool {
	for id in e.lsp_stopped_ids {
		if id == server_id {
			return true
		}
	}
	return false
}

@(private)
lsp_clear_stopped :: proc(e: ^Editor, server_id: string) {
	for id, i in e.lsp_stopped_ids {
		if id == server_id {
			delete(id, e.model.allocator)
			ordered_remove(&e.lsp_stopped_ids, i)
			return
		}
	}
}

// lsp.log: a Scratch Buffer with the log of every server in the Workspace (stderr and
// log/show messages), refreshed each time the command runs.
lsp_show_log :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	text := strings.builder_make(context.temp_allocator)
	for &server in e.lsp_servers {
		if server.workspace != workspace.id {
			continue
		}
		name := server.server_id if len(server.server_id) > 0 else "language server"
		state := "ready" if lsp_client.ready(&server.session) else "starting"
		fmt.sbprintf(&text, "──── %s (%s) · %s ────\n", name, state, server.root)
		strings.write_string(&text, lsp_client.log_text(&server.session))
		strings.write_byte(&text, '\n')
	}
	if strings.builder_len(text) == 0 {
		strings.write_string(&text, "(no language servers running in this workspace)\n")
	}
	id := model.NO_BUFFER
	for &b in workspace.buffers {
		if b.kind == .Scratch && b.name == LSP_LOG_BUFFER {
			id = b.id
			break
		}
	}
	if id == model.NO_BUFFER {
		id = model.create_buffer(&e.model, workspace, LSP_LOG_BUFFER, .Scratch)
	}
	b := model.find_buffer(workspace, id)
	buffer.load(&b.text, strings.to_string(text))
	buffer.set_cursor(&b.text, buffer.length(&b.text))
	return model.focus_buffer(workspace, id)
}
