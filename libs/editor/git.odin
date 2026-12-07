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
	// One edit since the last fringe: patch in place. Full LCS vs HEAD is fine on open/save, but
	// a large uncommitted mid-region is millions of DP cells per keystroke on the UI thread
	// (scratch feels instant because it never takes this path).
	if try_patch_git_fringe(b, line_count) {
		b.fringe_gen = b.text.edit_gen
		return
	}
	text := buffer.contents(&b.text, context.temp_allocator)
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

// Patches fringe for exactly one Buffer mutation since `fringe_gen`. False → full rebuild.
@(private)
try_patch_git_fringe :: proc(b: ^model.Buffer, line_count: int) -> bool {
	if b.fringe_gen == max(u64) || b.text.edit_gen != b.fringe_gen + 1 {
		return false
	}
	if len(b.text.history) == 0 {
		return false
	}
	edit := b.text.history[len(b.text.history) - 1]
	nls := strings.count(edit.text, "\n")
	if !b.git_head_tracked {
		return patch_untracked_git_fringe(b, line_count, nls)
	}
	line, _ := buffer.line_col(&b.text, edit.offset)
	#partial switch edit.kind {
	case .Insert:
		if nls == 0 {
			if len(b.fringe) != line_count {
				return false
			}
			touch_git_fringe_line(b, line)
			return true
		}
		if len(b.fringe) + nls != line_count {
			return false
		}
		touch_git_fringe_line(b, line)
		for i in 0 ..< nls {
			inject_at(&b.fringe, min(line + 1 + i, len(b.fringe)), .Added)
		}
		return len(b.fringe) == line_count
	case .Delete:
		if nls == 0 {
			if len(b.fringe) != line_count {
				return false
			}
			touch_git_fringe_line(b, line)
			return true
		}
		if len(b.fringe) < nls || len(b.fringe) - nls != line_count {
			return false
		}
		for _ in 0 ..< nls {
			idx := min(line + 1, len(b.fringe) - 1)
			if idx < 0 || len(b.fringe) == 0 {
				return false
			}
			ordered_remove(&b.fringe, idx)
		}
		touch_git_fringe_line(b, line)
		return len(b.fringe) == line_count
	}
	return false
}

@(private)
patch_untracked_git_fringe :: proc(b: ^model.Buffer, line_count, nls: int) -> bool {
	_ = nls
	if line_count < 0 {
		return false
	}
	clear(&b.fringe)
	resize(&b.fringe, line_count)
	for i in 0 ..< line_count {
		b.fringe[i] = .Added
	}
	return true
}

@(private)
touch_git_fringe_line :: proc(b: ^model.Buffer, line: int) {
	if line < 0 || line >= len(b.fringe) {
		return
	}
	if b.fringe[line] == .None {
		b.fringe[line] = .Modified
	}
}
