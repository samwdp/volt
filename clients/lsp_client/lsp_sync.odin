package lsp_client

import "core:fmt"
import "core:strings"
import "clients:jsonrpc"

// Disk create/change/delete for `workspace/didChangeWatchedFiles`. One notification fans out
// every change; callers do not learn server-specific quirks.
File_Change_Kind :: enum {
	Created = 1,
	Changed = 2,
	Deleted = 3,
}

File_Change :: struct {
	path: string,
	kind: File_Change_Kind,
}

// Sends `workspace/didChangeWatchedFiles` for `changes`. Empty input is a no-op.
notify_watched_files :: proc(session: ^Session, changes: []File_Change) -> bool {
	if !ready(session) || len(changes) == 0 {
		return false
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"changes":[`)
	for change, i in changes {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		strings.write_string(&b, `{"uri":`)
		jsonrpc.write_quoted(&b, path_to_uri(change.path, context.temp_allocator))
		fmt.sbprintf(&b, `,"type":%d}`, int(change.kind))
	}
	strings.write_string(&b, `]}`)
	return send_notification(session, "workspace/didChangeWatchedFiles", strings.to_string(b))
}

// One content change for `textDocument/didChange`.
// Always a bare full-text replace (`{"text":...}`). A ranged whole-document replace
// (Incremental shape with start/end covering the prior text) exits roslyn-language-server
// on real multi-project solutions shortly after insert — even though the server advertises
// Incremental. LSP still accepts full-text updates when the sync kind is Incremental.
@(private)
content_change_json :: proc(session: ^Session, old_text, new_text: string) -> string {
	_ = session
	_ = old_text
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `[{"text":`)
	jsonrpc.write_quoted(&b, new_text)
	strings.write_string(&b, `}]`)
	return strings.to_string(b)
}
