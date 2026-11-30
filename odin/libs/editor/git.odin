package editor

import "core:strings"
import "libs:buffer"
import "libs:git"
import "libs:model"

GIT_STATUS_NAME :: "*git-status*"

git_fringe_kind :: proc(b: ^model.Buffer, line: int) -> model.Git_Fringe_Kind {
	if b == nil || line < 0 || line >= len(b.fringe) {
		return .None
	}
	return b.fringe[line]
}

// Focused-buffer fringe tallies for the modeline git up/down arrows.
fringe_diff_counts :: proc(e: ^Editor) -> (added, removed: int) {
	b := focused_buffer(e)
	if b == nil {
		return 0, 0
	}
	for kind in b.fringe {
		#partial switch kind {
		case .Added:
			added += 1
		case .Removed:
			removed += 1
		case .Modified:
			added += 1
		}
	}
	return
}

refresh_git_observables :: proc(e: ^Editor, b: ^model.Buffer) {
	// HEAD may have moved (commit, checkout): fetch it again.
	if b != nil {
		b.git_head_known = false
		b.fringe_gen = max(u64)
	}
	refresh_git_fringe(e, b)
	refresh_open_git_status(e)
}

refresh_git_fringe :: proc(e: ^Editor, b: ^model.Buffer) {
	if b == nil || b.kind != .File || len(b.path) == 0 {
		return
	}
	if b.fringe_gen == b.text.edit_gen {
		return
	}
	workspace := model.active_workspace(&e.model)
	if workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		clear(&b.fringe)
		b.fringe_gen = b.text.edit_gen
		return
	}
	text := buffer.contents(&b.text, context.temp_allocator)
	line_count := buffer.line_count(&b.text)
	if !b.git_head_known {
		// One `git show` per file (and per save), not per keystroke.
		rel := git.relative_path(workspace.root, b.path, context.temp_allocator)
		// `./` makes git resolve `rel` from the Workspace root, which may sit below the repository top.
		spec := strings.concatenate({"HEAD:./", rel}, context.temp_allocator)
		head, ok := git.command(workspace.root, []string{"show", spec}, context.temp_allocator)
		delete(b.git_head, e.model.allocator)
		b.git_head = strings.clone(head, e.model.allocator) if ok else ""
		b.git_head_tracked = ok
		b.git_head_known = true
	}
	snapshot: [dynamic]model.Git_Fringe_Kind
	if b.git_head_tracked {
		snapshot = git.fringe_from_texts(b.git_head, text, line_count, e.model.allocator)
	} else {
		snapshot = make([dynamic]model.Git_Fringe_Kind, line_count, e.model.allocator)
		for i in 0 ..< line_count {
			snapshot[i] = .Added
		}
	}
	delete(b.fringe)
	b.fringe = snapshot
	b.fringe_gen = b.text.edit_gen
}
