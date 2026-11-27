package model

import "core:path/filepath"
import "core:strings"

// Normalizes a filesystem path for identity checks: forward slashes and no trailing slash
// (a bare root such as `C:/` or `/` keeps its slash). Caller owns the result.
normalize_path :: proc(path: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for i in 0 ..< len(path) {
		strings.write_byte(&b, path[i] == '\\' ? '/' : path[i])
	}
	normalized := strings.to_string(b)
	for len(normalized) > 1 && normalized[len(normalized) - 1] == '/' && !strings.has_suffix(normalized, ":/") {
		normalized = normalized[:len(normalized) - 1]
	}
	return normalized
}

// Index of the Workspace with project root `root` (already normalized), or -1.
find_project_workspace :: proc(m: ^EditorModel, root: string) -> int {
	for &w, i in m.window.workspaces {
		if !w.is_default && w.root == root {
			return i
		}
	}
	return -1
}

// Makes the Project Workspace rooted at `root` the active one, creating it when no open Workspace
// has that root. Returns its index and whether it was newly created. The Default Workspace is
// never a Project Workspace.
open_project_workspace :: proc(m: ^EditorModel, root: string) -> (index: int, created: bool) {
	normalized := normalize_path(root, m.allocator)
	if existing := find_project_workspace(m, normalized); existing >= 0 {
		delete(normalized, m.allocator)
		m.window.active_workspace = existing
		return existing, false
	}
	w := make_workspace(m, filepath.base(normalized), false)
	w.root = normalized
	append(&m.window.workspaces, w)
	m.window.active_workspace = len(m.window.workspaces) - 1
	return m.window.active_workspace, true
}

switch_workspace :: proc(m: ^EditorModel, index: int) -> bool {
	if index < 0 || index >= len(m.window.workspaces) {
		return false
	}
	m.window.active_workspace = index
	return true
}

workspace_count :: proc(m: ^EditorModel) -> int {
	return len(m.window.workspaces)
}

// Steps to the next/previous Workspace in Workspace Dock order (the Default Workspace first, then
// Project Workspaces in open order), wrapping at the ends. No-op with a single Workspace.
cycle_dock_workspace :: proc(m: ^EditorModel, forward: bool) -> bool {
	count := len(m.window.workspaces)
	if count <= 1 {
		return false
	}
	delta := forward ? 1 : count - 1
	m.window.active_workspace = (m.window.active_workspace + delta) % count
	return true
}

// Steps to the next/previous Project Workspace, wrapping. The Default Workspace is not part of the
// cycle: from it, next enters the first Project Workspace and previous the last. Fewer than two
// Project Workspaces make this a no-op.
cycle_project_workspace :: proc(m: ^EditorModel, forward: bool) -> bool {
	projects := make([dynamic]int, context.temp_allocator)
	for &w, i in m.window.workspaces {
		if !w.is_default {
			append(&projects, i)
		}
	}
	if len(projects) < 2 {
		return false
	}
	position := -1
	for index, i in projects {
		if index == m.window.active_workspace {
			position = i
			break
		}
	}
	target: int
	switch {
	case position < 0:
		target = forward ? projects[0] : projects[len(projects) - 1]
	case forward:
		target = projects[(position + 1) % len(projects)]
	case:
		target = projects[(position + len(projects) - 1) % len(projects)]
	}
	m.window.active_workspace = target
	return true
}
