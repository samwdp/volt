// Package git runs git porcelain and turns status/fringe into editor observables.
package git

import "core:os"
import "core:strconv"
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

// Like `command`, but returns git's exit code instead of judging it (`diff --no-index` exits 1
// when files differ). `ran` is false when git could not be started.
command_code :: proc(root: string, args: []string, allocator := context.allocator) -> (text: string, code: int, ran: bool) {
	argv := make([dynamic]string, 0, 3 + len(args), context.temp_allocator)
	if len(root) > 0 {
		append(&argv, "-C", root)
	}
	append(&argv, "--no-pager")
	append(&argv, ..args)
	return process.capture("git", argv[:], allocator = allocator)
}

run :: proc(root: string, args: []string) -> bool {
	_, ok := command(root, args, context.temp_allocator)
	return ok
}

// One changed path from `git status`: its index (staged) and worktree (unstaged) codes.
Status_Entry :: struct {
	path:     string,
	index:    u8,
	worktree: u8,
}

// Parsed `git status --porcelain=v1 --branch -z`.
Repo_Status :: struct {
	// Current branch; empty when HEAD is detached.
	branch:    string,
	// Tracking branch from the `## a...b` header; empty when none.
	upstream:  string,
	ahead:     int,
	behind:    int,
	staged:    [dynamic]Status_Entry,
	unstaged:  [dynamic]Status_Entry,
	untracked: [dynamic]string,
}

// Parses NUL-separated porcelain v1 output. Strings view `text`.
parse_status :: proc(text: string, allocator := context.allocator) -> Repo_Status {
	status: Repo_Status
	status.staged.allocator = allocator
	status.unstaged.allocator = allocator
	status.untracked.allocator = allocator
	records := strings.split(text, "\x00", context.temp_allocator)
	for i := 0; i < len(records); i += 1 {
		record := strings.trim_right(records[i], "\r\n")
		if strings.has_prefix(record, "## ") {
			parse_branch_header(&status, record[3:])
			continue
		}
		if len(record) < 4 {
			continue
		}
		x, y, path := record[0], record[1], record[3:]
		if x == 'R' || x == 'C' {
			// The rename source follows as its own record.
			i += 1
		}
		if x == '?' {
			append(&status.untracked, path)
			continue
		}
		if x == '!' {
			continue
		}
		if x != ' ' {
			append(&status.staged, Status_Entry{path, x, y})
		}
		if y != ' ' {
			append(&status.unstaged, Status_Entry{path, x, y})
		}
	}
	return status
}

// `main...origin/main [ahead 1, behind 2]`, `No commits yet on main`, `HEAD (no branch)`.
@(private)
parse_branch_header :: proc(status: ^Repo_Status, header: string) {
	h := header
	for prefix in ([]string{"No commits yet on ", "Initial commit on "}) {
		if strings.has_prefix(h, prefix) {
			status.branch = strings.trim_space(h[len(prefix):])
			return
		}
	}
	if strings.has_prefix(h, "HEAD (no branch)") {
		return
	}
	tracking := ""
	if open := strings.index(h, " ["); open >= 0 {
		tracking = strings.trim_right(h[open + 2:], "]")
		h = h[:open]
	}
	if dots := strings.index(h, "..."); dots >= 0 {
		status.upstream = strings.trim_space(h[dots + 3:])
		h = h[:dots]
	}
	status.branch = strings.trim_space(h)
	for part in strings.split(tracking, ",", context.temp_allocator) {
		word, _, number := strings.partition(strings.trim_space(part), " ")
		n, _ := strconv.parse_int(number)
		switch word {
		case "ahead":
			status.ahead = n
		case "behind":
			status.behind = n
		}
	}
}

// A commit as `git log --oneline` prints it.
Log_Entry :: struct {
	hash:    string,
	summary: string,
}

// Parses `git log --oneline`. Strings view `text`.
parse_log_oneline :: proc(text: string, allocator := context.allocator) -> [dynamic]Log_Entry {
	entries := make([dynamic]Log_Entry, allocator)
	for line in strings.split_lines(text, context.temp_allocator) {
		l := strings.trim_space(line)
		if len(l) == 0 {
			continue
		}
		hash, _, summary := strings.partition(l, " ")
		append(&entries, Log_Entry{hash, summary})
	}
	return entries
}

// A stash as `git stash list` prints it: `stash@{0}` and the rest of the line.
Stash_Entry :: struct {
	name:    string,
	summary: string,
}

// Parses `git stash list`. Strings view `text`.
parse_stash_list :: proc(text: string, allocator := context.allocator) -> [dynamic]Stash_Entry {
	entries := make([dynamic]Stash_Entry, allocator)
	for line in strings.split_lines(text, context.temp_allocator) {
		l := strings.trim_space(line)
		if len(l) == 0 {
			continue
		}
		name, _, summary := strings.partition(l, ": ")
		append(&entries, Stash_Entry{name, summary})
	}
	return entries
}

// Operations git has stopped in the middle of, judged from marker files in `git_dir`.
in_progress :: proc(git_dir: string, allocator := context.allocator) -> [dynamic]string {
	entries := make([dynamic]string, allocator)
	Marker :: struct {
		name:  string,
		dir:   bool,
		label: string,
	}
	markers := [?]Marker {
		{"MERGE_HEAD", false, "Merge in progress"},
		{"CHERRY_PICK_HEAD", false, "Cherry-pick in progress"},
		{"REVERT_HEAD", false, "Revert in progress"},
		{"rebase-apply", true, "Rebase in progress"},
		{"rebase-merge", true, "Rebase in progress"},
		{"BISECT_LOG", false, "Bisect in progress"},
		{"sequencer", true, "Sequencer in progress"},
	}
	for m in markers {
		path := strings.concatenate({git_dir, "/", m.name}, context.temp_allocator)
		if (os.is_dir(path) if m.dir else os.is_file(path)) {
			if len(entries) > 0 && entries[len(entries) - 1] == m.label {
				continue
			}
			append(&entries, m.label)
		}
	}
	return entries
}

// True for a 7..40 character hex string (an abbreviated or full commit id).
is_hash :: proc(text: string) -> bool {
	if len(text) < 7 || len(text) > 40 {
		return false
	}
	for c in text {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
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

// Middle sections bigger than this many LCS cells are reported as one replaced block instead of
// building the quadratic table (a 10k-line rewrite would otherwise need ~400 MB).
LCS_MAX_CELLS :: 4_000_000

// Line diff as Equal/Delete/Insert ops in order. Common leading and trailing lines are matched
// first, so a typical edit runs the LCS only over the few lines that changed.
@(private)
lcs_ops :: proc(old_lines, new_lines: []string, allocator := context.allocator) -> []Diff_Op {
	n := len(old_lines)
	m := len(new_lines)
	prefix := 0
	for prefix < min(n, m) && old_lines[prefix] == new_lines[prefix] {
		prefix += 1
	}
	suffix := 0
	for suffix < min(n, m) - prefix && old_lines[n - 1 - suffix] == new_lines[m - 1 - suffix] {
		suffix += 1
	}
	mid_old := old_lines[prefix:n - suffix]
	mid_new := new_lines[prefix:m - suffix]
	ops := make([dynamic]Diff_Op, 0, n + m, allocator)
	for _ in 0 ..< prefix {
		append(&ops, Diff_Op.Equal)
	}
	if len(mid_old) * len(mid_new) > LCS_MAX_CELLS {
		for _ in mid_old {
			append(&ops, Diff_Op.Delete)
		}
		for _ in mid_new {
			append(&ops, Diff_Op.Insert)
		}
	} else {
		append(&ops, ..lcs_table_ops(mid_old, mid_new, context.temp_allocator))
	}
	for _ in 0 ..< suffix {
		append(&ops, Diff_Op.Equal)
	}
	return ops[:]
}

@(private)
lcs_table_ops :: proc(old_lines, new_lines: []string, allocator := context.allocator) -> []Diff_Op {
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
