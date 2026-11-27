// Package git runs git porcelain and turns status/fringe into editor observables.
package git

import "core:fmt"
import "core:strings"
import "libs:model"
import "libs:process"

// Runs `git -C root --no-pager args...` and returns stdout. Caller owns the string.
command :: proc(root: string, args: []string, allocator := context.allocator) -> (text: string, ok: bool) {
	argv := make([dynamic]string, 0, 3 + len(args), context.temp_allocator)
	if len(root) > 0 {
		append(&argv, "-C", root)
	}
	append(&argv, "--no-pager")
	append(&argv, ..args)
	captured, exit_code := process.capture("git", argv[:], allocator = allocator) or_return
	return captured, exit_code == 0
}

run :: proc(root: string, args: []string) -> bool {
	_, ok := command(root, args, context.temp_allocator)
	return ok
}

Status :: struct {
	branch:    string,
	unstaged:  [dynamic]string,
	untracked: [dynamic]string,
}

parse_status :: proc(text: string, allocator := context.allocator) -> Status {
	status: Status
	status.unstaged.allocator = allocator
	status.untracked.allocator = allocator
	remaining := text
	for line in strings.split_lines_iterator(&remaining) {
		if len(line) == 0 {
			continue
		}
		if strings.has_prefix(line, "## ") {
			header := line[3:]
			branch, _, _ := strings.partition(header, "...")
			status.branch = strings.clone(strings.trim_space(branch), allocator)
			continue
		}
		if strings.has_prefix(line, "?? ") {
			append(&status.untracked, strings.clone(line[3:], allocator))
			continue
		}
		if len(line) < 3 {
			continue
		}
		worktree := line[1]
		if worktree != ' ' {
			path := line[3:]
			append(&status.unstaged, fmt.aprintf("%s %s", status_word(worktree), path, allocator = allocator))
		}
	}
	return status
}

format_status :: proc(status: Status, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	if len(status.branch) > 0 {
		fmt.sbprintf(&b, "Head: %s\n", status.branch)
	}
	if len(status.unstaged) > 0 {
		fmt.sbprintf(&b, "Unstaged changes (%d)\n", len(status.unstaged))
		for entry in status.unstaged {
			fmt.sbprintf(&b, "%s\n", entry)
		}
	}
	if len(status.untracked) > 0 {
		fmt.sbprintf(&b, "Untracked files (%d)\n", len(status.untracked))
		for entry in status.untracked {
			fmt.sbprintf(&b, "untracked %s\n", entry)
		}
	}
	if strings.builder_len(b) == 0 {
		strings.write_string(&b, "Git status clean.\n")
	}
	return strings.to_string(b)
}

relative_path :: proc(root, path: string, allocator := context.allocator) -> string {
	norm_root := normalize_path(root, context.temp_allocator)
	norm_path := normalize_path(path, context.temp_allocator)
	if strings.has_prefix(norm_path, norm_root) {
		rel := norm_path[len(norm_root):]
		for len(rel) > 0 && (rel[0] == '/' || rel[0] == '\\') {
			rel = rel[1:]
		}
		return strings.clone(rel, allocator)
	}
	return strings.clone(path, allocator)
}

fringe_from_texts :: proc(
	head_text, buffer_text: string,
	line_count: int,
	allocator := context.allocator,
) -> [dynamic]model.Git_Fringe_Kind {
	fringe := make([dynamic]model.Git_Fringe_Kind, line_count, allocator)
	if line_count == 0 {
		return fringe
	}
	head := normalize_text(head_text, context.temp_allocator)
	body := normalize_text(buffer_text, context.temp_allocator)
	if head == body {
		return fringe
	}
	old_lines := split_lines(head, context.temp_allocator)
	new_lines := split_lines(body, context.temp_allocator)
	for hunk in line_diff_hunks(old_lines, new_lines, context.temp_allocator) {
		apply_hunk(&fringe, line_count, hunk.old_count, hunk.new_start, hunk.new_count)
	}
	return fringe
}

@(private)
status_word :: proc(code: u8) -> string {
	switch code {
	case 'M':
		return "modified"
	case 'A':
		return "added"
	case 'D':
		return "deleted"
	case 'R':
		return "renamed"
	case 'C':
		return "copied"
	case 'U':
		return "updated"
	}
	return "changed"
}

@(private)
normalize_path :: proc(path: string, allocator := context.allocator) -> string {
	b := strings.builder_make_len_cap(0, len(path), allocator)
	for ch in path {
		if ch == '\\' {
			strings.write_byte(&b, '/')
		} else {
			strings.write_rune(&b, ch)
		}
	}
	return strings.to_string(b)
}

@(private)
normalize_text :: proc(text: string, allocator := context.allocator) -> string {
	b := strings.builder_make_len_cap(0, len(text), allocator)
	i := 0
	bytes := transmute([]u8)text
	for i < len(bytes) {
		if bytes[i] == '\r' {
			strings.write_byte(&b, '\n')
			if i + 1 < len(bytes) && bytes[i + 1] == '\n' {
				i += 2
				continue
			}
			i += 1
			continue
		}
		strings.write_byte(&b, bytes[i])
		i += 1
	}
	return strings.to_string(b)
}

@(private)
split_lines :: proc(text: string, allocator := context.allocator) -> []string {
	if len(text) == 0 {
		return {}
	}
	return strings.split_lines(text, allocator)
}

@(private)
Diff_Op :: enum {
	Equal,
	Delete,
	Insert,
}

@(private)
Hunk :: struct {
	old_count: int,
	new_start: int,
	new_count: int,
}

@(private)
line_diff_hunks :: proc(old_lines, new_lines: []string, allocator := context.allocator) -> []Hunk {
	ops := lcs_ops(old_lines, new_lines, allocator)
	return hunks_from_ops(ops, allocator)
}

@(private)
lcs_ops :: proc(old_lines, new_lines: []string, allocator := context.allocator) -> []Diff_Op {
	n := len(old_lines)
	m := len(new_lines)
	dp := make([][]u32, n + 1, context.temp_allocator)
	for i in 0 ..= n {
		dp[i] = make([]u32, m + 1, context.temp_allocator)
	}
	for i in 1 ..= n {
		for j in 1 ..= m {
			if old_lines[i - 1] == new_lines[j - 1] {
				dp[i][j] = dp[i - 1][j - 1] + 1
			} else {
				dp[i][j] = max(dp[i - 1][j], dp[i][j - 1])
			}
		}
	}
	ops := make([dynamic]Diff_Op, 0, n + m, allocator)
	i := n
	j := m
	for i > 0 && j > 0 {
		if old_lines[i - 1] == new_lines[j - 1] {
			append(&ops, Diff_Op.Equal)
			i -= 1
			j -= 1
		} else if dp[i - 1][j] >= dp[i][j - 1] {
			append(&ops, Diff_Op.Delete)
			i -= 1
		} else {
			append(&ops, Diff_Op.Insert)
			j -= 1
		}
	}
	for i > 0 {
		append(&ops, Diff_Op.Delete)
		i -= 1
	}
	for j > 0 {
		append(&ops, Diff_Op.Insert)
		j -= 1
	}
	left := 0
	right := len(ops) - 1
	for left < right {
		ops[left], ops[right] = ops[right], ops[left]
		left += 1
		right -= 1
	}
	return ops[:]
}

@(private)
hunks_from_ops :: proc(ops: []Diff_Op, allocator := context.allocator) -> []Hunk {
	hunks := make([dynamic]Hunk, 0, 4, allocator)
	old_count := 0
	new_count := 0
	new_start := 0
	consumed_new := 0
	in_hunk := false
	flush :: proc(
		hunks: ^[dynamic]Hunk,
		in_hunk: ^bool,
		old_count, new_count: ^int,
		new_start: int,
	) {
		if in_hunk^ {
			append(hunks, Hunk{old_count^, new_start, new_count^})
			in_hunk^ = false
			old_count^ = 0
			new_count^ = 0
		}
	}
	for op in ops {
		switch op {
		case .Equal:
			flush(&hunks, &in_hunk, &old_count, &new_count, new_start)
			consumed_new += 1
		case .Delete:
			if !in_hunk {
				in_hunk = true
				new_start = consumed_new + 1
			}
			old_count += 1
		case .Insert:
			if !in_hunk {
				in_hunk = true
				new_start = consumed_new + 1
			} else if new_count == 0 {
				new_start = consumed_new + 1
			}
			new_count += 1
			consumed_new += 1
		}
	}
	flush(&hunks, &in_hunk, &old_count, &new_count, new_start)
	return hunks[:]
}

@(private)
apply_hunk :: proc(
	fringe: ^[dynamic]model.Git_Fringe_Kind,
	line_count, old_count, new_start, new_count: int,
) {
	if line_count == 0 {
		return
	}
	start_index := max(new_start - 1, 0)
	if old_count == 0 {
		end := min(start_index + new_count, line_count)
		for line_index in start_index ..< end {
			fringe[line_index] = .Added
		}
	} else if new_count == 0 {
		line_index := min(start_index, line_count - 1)
		fringe[line_index] = .Removed
	} else {
		end := min(start_index + new_count, line_count)
		for line_index in start_index ..< end {
			fringe[line_index] = .Modified
		}
	}
}
