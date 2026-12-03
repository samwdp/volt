package editor

import "core:fmt"
import "core:strings"
import "libs:buffer"
import "libs:model"

// The `undotree` Builtin Plugin: a picker over the focused Buffer's undo history, one row per
// edit group (oldest first). Selecting a row reverts the Buffer to the state after that group.

UNDO_TREE_EMPTY_LABEL :: "No undo history"

// Appends one picker row per edit group of `b`. Row labels are owned by the picker.
@(private)
fill_undo_tree_rows :: proc(e: ^Editor, b: ^buffer.Buffer) {
	groups := buffer.group_summaries(b, context.temp_allocator)
	if len(groups) == 0 {
		append(&e.picker.items, Picker_Row{label = UNDO_TREE_EMPTY_LABEL, undo_steps = -1})
		return
	}
	for group, i in groups {
		kind := "insert" if group.kind == .Insert else "delete"
		label := fmt.aprintf("undo:%d %s %q", i + 1, kind, preview(group.text), allocator = e.model.allocator)
		preview_text := fmt.aprintf("%s\n%s", label, group.text, allocator = e.model.allocator)
		append(&e.picker.owned, label)
		append(&e.picker.owned, preview_text)
		append(
			&e.picker.items,
			Picker_Row {
				label = label,
				preview = preview_text,
				undo_steps = len(groups) - 1 - i,
			},
		)
	}
}

// First line of `text`, shortened for a picker row.
@(private)
preview :: proc(text: string) -> string {
	line := text
	if newline := strings.index_byte(line, '\n'); newline >= 0 {
		line = line[:newline]
	}
	return line[:min(len(line), 24)]
}

// Reverts `target` by `steps` edit groups.
@(private)
undo_tree_revert :: proc(e: ^Editor, target: model.Buffer_Id, steps: int) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	b := model.find_buffer(workspace, target)
	if b == nil {
		return false
	}
	for _ in 0 ..< steps {
		buffer.undo(&b.text)
	}
	return true
}
