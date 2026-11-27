package editor

import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:model"

GIT_STATUS_NAME :: "*git-status*"

active_workspace :: proc(e: ^Editor) -> ^model.Workspace {
	return model.active_workspace(&e.model)
}

git_fringe_kind :: proc(b: ^model.Buffer, line: int) -> model.Git_Fringe_Kind {
	if b == nil || line < 0 || line >= len(b.fringe) {
		return .None
	}
	return b.fringe[line]
}

// Opens `root` as a Project Workspace. An already-open root is focused.
open_project_workspace :: proc(e: ^Editor, root: string) -> bool {
	if len(root) == 0 || !os.exists(root) {
		return false
	}
	for &workspace, i in e.model.window.workspaces {
		if !workspace.is_default && workspace.root == root {
			e.model.window.active_workspace = i
			return true
		}
	}
	name := filepath.base(root)
	if len(name) == 0 {
		name = root
	}
	workspace := make_project_workspace(&e.model, name, root)
	append(&e.model.window.workspaces, workspace)
	e.model.window.active_workspace = len(e.model.window.workspaces) - 1
	opened := model.active_workspace(&e.model)
	id := model.create_buffer(&e.model, opened, SCRATCH_NAME, .Scratch)
	return model.focus_buffer(opened, id)
}

open_git_status :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	id: model.Buffer_Id
	existing := find_git_status_buffer(workspace)
	if existing != nil {
		id = existing.id
	} else {
		id = model.create_buffer(&e.model, workspace, GIT_STATUS_NAME, .Git_Status)
	}
	fill_git_status(e, workspace, id)
	return model.focus_buffer(workspace, id)
}

refresh_git_observables :: proc(e: ^Editor, b: ^model.Buffer) {
	refresh_git_fringe(e, b)
	refresh_open_git_status(e)
}

refresh_git_fringe :: proc(e: ^Editor, b: ^model.Buffer) {
	if b == nil || b.kind != .File || len(b.path) == 0 {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		clear(&b.fringe)
		return
	}
	text := buffer.contents(&b.text, context.temp_allocator)
	line_count := buffer.line_count(&b.text)
	rel := git.relative_path(workspace.root, b.path, context.temp_allocator)
	spec := strings.concatenate({"HEAD:", rel}, context.temp_allocator)
	head, ok := git.command(workspace.root, []string{"show", spec}, context.temp_allocator)
	snapshot: [dynamic]model.Git_Fringe_Kind
	if ok {
		snapshot = git.fringe_from_texts(head, text, line_count, e.model.allocator)
	} else {
		snapshot = make([dynamic]model.Git_Fringe_Kind, line_count, e.model.allocator)
		for i in 0 ..< line_count {
			snapshot[i] = .Added
		}
	}
	delete(b.fringe)
	b.fringe = snapshot
}

@(private)
make_project_workspace :: proc(m: ^model.EditorModel, name, root: string) -> model.Workspace {
	workspace := model.Workspace {
		id          = m.next_workspace,
		name        = strings.clone(name, m.allocator),
		is_default  = false,
		root        = strings.clone(root, m.allocator),
		next_buffer = model.NO_BUFFER,
	}
	m.next_workspace += 1
	workspace.buffers.allocator = m.allocator
	workspace.panes.allocator = m.allocator
	append(&workspace.panes, model.Pane{})
	return workspace
}

@(private)
find_git_status_buffer :: proc(w: ^model.Workspace) -> ^model.Buffer {
	for &b in w.buffers {
		if b.kind == .Git_Status {
			return &b
		}
	}
	return nil
}

@(private)
fill_git_status :: proc(e: ^Editor, workspace: ^model.Workspace, id: model.Buffer_Id) {
	b := model.find_buffer(workspace, id)
	if b == nil {
		return
	}
	if workspace.is_default || len(workspace.root) == 0 {
		buffer.load(&b.text, "Git status requires a Project Workspace.\n")
		return
	}
	output, ok := git.command(workspace.root, []string{"status", "--short", "--branch"}, context.temp_allocator)
	if !ok {
		buffer.load(&b.text, "Git status unavailable.\n")
		return
	}
	status := git.parse_status(output, context.temp_allocator)
	text := git.format_status(status, context.temp_allocator)
	buffer.load(&b.text, text)
}

@(private)
refresh_open_git_status :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	existing := find_git_status_buffer(workspace)
	if existing == nil {
		return
	}
	fill_git_status(e, workspace, existing.id)
}
