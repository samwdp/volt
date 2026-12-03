package editor

import "core:fmt"
import "core:strings"
import "libs:model"

// `/` and `?` (Rust `open_vim_search_prompt`): a "Search /" popup that lists every match of the
// query as it is typed (line:column and the line's text), the nearest match in the search
// direction selected. Enter jumps to the selected match and makes the query the one `n` / `N` repeat; Esc
// leaves the cursor where it was. Rust ran the search on a worker thread per keystroke; one pass
// over the Buffer's lines is fast enough here and keeps the rows in step with the query.
// With an operator pending (`d/foo`) the inline `/` prompt is used, so the motion still applies.

// Lines listed at most, so a one-letter query on a huge file stays responsive.
BUFFER_SEARCH_MAX_ROWS :: 2000

Buffer_Search :: struct {
	forward: bool,
}

// Opens the search popup for the focused Buffer.
buffer_search_open :: proc(e: ^Editor, forward: bool) -> bool {
	focused := model.focused_buffer(&e.model)
	if focused == nil {
		return false
	}
	target := focused.id
	e.buffer_search.forward = forward
	if !open_picker(e, .Buffer_Search) {
		return false
	}
	e.picker.target = target
	refilter_picker(e)
	return true
}

// Rows for the current query: every hit from `search_hits` (search_match.odin, the matcher `n`
// and `N` use too, so the rows are exactly the stops `n` makes), as "line:column text". Smartcase,
// exact matches first, fuzzy ones within a line when nothing matches exactly. The selected row
// is the first hit after the cursor (before it for `?`), wrapping like `n`.
@(private)
fill_buffer_search_rows :: proc(e: ^Editor) {
	clear(&e.picker.rows)
	e.picker.selected = 0
	e.picker.scroll = 0
	workspace := model.active_workspace(&e.model)
	b := model.find_buffer(workspace, e.picker.target) if workspace != nil else nil
	query := e.picker.query
	if b == nil || len(query) == 0 {
		return
	}
	text := &b.text
	cursor := text.cursor
	hits, _ := search_hits(text, query, BUFFER_SEARCH_MAX_ROWS)
	best := -1
	last_before := -1
	for hit, row in hits {
		content, _ := line_text_no_nl(text, hit.line)
		label := picker_own_printf(e, "%5d:%-4d %s", hit.line + 1, hit.col + 1, strings.trim_right_space(content))
		append(&e.picker.rows, Picker_Row{label = label, line = hit.line, index = hit.offset})
		if hit.offset > cursor && best < 0 {
			best = row
		}
		if hit.offset < cursor {
			last_before = row
		}
	}
	if len(e.picker.rows) == 0 {
		return
	}
	switch {
	case e.buffer_search.forward && best >= 0:
		e.picker.selected = best
	case e.buffer_search.forward:
		e.picker.selected = 0
	case last_before >= 0:
		e.picker.selected = last_before
	case:
		e.picker.selected = len(e.picker.rows) - 1
	}
	ensure_picker_scroll(e)
}

// Enter: jumps to the selected match and remembers the query for `n` / `N`.
@(private)
select_buffer_search_row :: proc(e: ^Editor, row: Picker_Row, query: string, target: model.Buffer_Id) -> bool {
	workspace := model.active_workspace(&e.model)
	b := model.find_buffer(workspace, target) if workspace != nil else nil
	if b == nil || len(query) == 0 {
		return false
	}
	delete(e.vim.search_query)
	e.vim.search_query = strings.clone(query)
	e.vim.search_forward = e.buffer_search.forward
	model.focus_buffer(workspace, target)
	move_to(e, &b.text, row.index)
	ensure_cursor_visible(e, b)
	log_message(e, fmt.tprintf("/%s", query) if e.buffer_search.forward else fmt.tprintf("?%s", query))
	return true
}
