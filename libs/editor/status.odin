package editor

import "core:os"
import "core:path/filepath"
import "core:strings"
import "clients:lsp_client"
import "libs:model"

// Statusline data: the Workspace's git branch, the focused Buffer's diagnostics and its
// Language Server.

BRANCH_REFRESH_MS :: u64(2_000)

Branch_Cache :: struct {
	workspace: model.Workspace_Id,
	root:      string, // owned
	branch:    string, // owned; empty outside a git repository
	next_ms:   u64,
}

// Branch checked out in the active Workspace (a short commit id when detached); "" when none.
// Read from `.git/HEAD` at most every 2s.
workspace_branch :: proc(e: ^Editor) -> string {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		return ""
	}
	c := &e.branch_cache
	if c.workspace == workspace.id && c.root == workspace.root && e.vim.clock_ms < c.next_ms {
		return c.branch
	}
	c.workspace = workspace.id
	delete(c.root, e.model.allocator)
	c.root = strings.clone(workspace.root, e.model.allocator)
	delete(c.branch, e.model.allocator)
	c.branch = strings.clone(read_git_branch(workspace.root), e.model.allocator)
	c.next_ms = e.vim.clock_ms + BRANCH_REFRESH_MS
	return c.branch
}

// `.git` is a directory, or (worktrees, submodules) a file naming the git dir.
@(private)
read_git_branch :: proc(root: string) -> string {
	git_dir := filepath.join({root, ".git"}, context.temp_allocator) or_else ""
	if !os.is_dir(git_dir) {
		data, err := os.read_entire_file(git_dir, context.temp_allocator)
		if err != nil {
			return ""
		}
		target := strings.trim_space(strings.trim_prefix(strings.trim_space(string(data)), "gitdir:"))
		git_dir = target if filepath.is_abs(target) else filepath.join({root, target}, context.temp_allocator) or_else ""
	}
	head, err := os.read_entire_file(filepath.join({git_dir, "HEAD"}, context.temp_allocator) or_else "", context.temp_allocator)
	if err != nil {
		return ""
	}
	text := strings.trim_space(string(head))
	if strings.has_prefix(text, "ref: ") {
		return strings.trim_prefix(text[len("ref: "):], "refs/heads/")
	}
	return text[:min(len(text), 7)]
}

// Error and warning counts of the focused Buffer's diagnostics.
diagnostic_counts :: proc(e: ^Editor) -> (errors, warnings: int) {
	b := model.focused_buffer(&e.model)
	diagnostics := make([dynamic]Buffer_Diagnostic, context.temp_allocator)
	buffer_diagnostics(e, b, &diagnostics)
	for d in diagnostics {
		#partial switch d.severity {
		case .Error, .None:
			errors += 1
		case .Warning:
			warnings += 1
		}
	}
	return
}

// The focused Buffer's Language Server: its catalog id and whether it finished starting.
focused_language_server :: proc(e: ^Editor) -> (name: string, ready: bool, ok: bool) {
	server, _ := lsp_for_buffer(e, model.focused_buffer(&e.model))
	if server == nil {
		return "", false, false
	}
	name = server.server_id if len(server.server_id) > 0 else "lsp"
	return name, lsp_client.ready(&server.session), true
}

@(private)
branch_cache_destroy :: proc(e: ^Editor) {
	delete(e.branch_cache.root, e.model.allocator)
	delete(e.branch_cache.branch, e.model.allocator)
	e.branch_cache = {}
}
