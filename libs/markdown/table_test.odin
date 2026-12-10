package markdown

import "core:testing"

@(test)
table_format_aligns_columns_and_keeps_alignment :: proc(t: ^testing.T) {
	lines := []string{"| name | v |", "|:--|--:|", "| longer cell | 1 |"}
	edit, ok := table_format(lines, 2, 3, context.temp_allocator)
	testing.expect(t, ok, "table should be detected")
	testing.expect_value(t, edit.text, "| name        | v   |\n| :---------- | --: |\n| longer cell | 1   |")
	testing.expect_value(t, edit.cursor_row, 2)
	testing.expect_value(t, edit.cursor_col, 3)
}

@(test)
table_detect_needs_delimiter_and_two_columns :: proc(t: ^testing.T) {
	_, ok := table_format([]string{"| a | b |", "| c | d |"}, 0, 2, context.temp_allocator)
	testing.expect(t, !ok, "no delimiter row: not a table")
	_, ok = table_format([]string{"| a |", "| --- |"}, 0, 2, context.temp_allocator)
	testing.expect(t, !ok, "one column: not a table")
	_, ok = table_format([]string{"| a | b |", "| - | - |"}, 0, 2, context.temp_allocator)
	testing.expect(t, !ok, "single-dash delimiter: not a table")
}

@(test)
table_insert_row_goes_below_delimiter_from_header :: proc(t: ^testing.T) {
	edit, ok := table_insert_row([]string{"| a | b |", "|---|---|"}, 0, 2, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, edit.text, "| a   | b   |\n| --- | --- |\n|     |     |")
	testing.expect_value(t, edit.cursor_row, 2)
	testing.expect_value(t, edit.cursor_col, 2)
}

@(test)
table_insert_tab_adds_column_past_last_cell :: proc(t: ^testing.T) {
	edit, ok := table_insert_tab([]string{"| a | b |", "|---|---|"}, 0, 6, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, edit.text, "| a   | b   |     |\n| --- | --- | --- |")
	testing.expect_value(t, edit.cursor_col, 14)
}

@(test)
table_normal_tab_skips_delimiter_and_wraps :: proc(t: ^testing.T) {
	lines := []string{"| a | b |", "| --- | --- |", "| c | d |"}
	edit, ok := table_normal_tab(lines, 0, 6, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, edit.cursor_row, 2)
	testing.expect_value(t, edit.cursor_col, 2)
	edit, ok = table_normal_tab(lines, 2, 6, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, edit.cursor_row, 0)
	testing.expect_value(t, edit.cursor_col, 2)
}

@(test)
table_defer_format_on_space_in_body_cell :: proc(t: ^testing.T) {
	lines := []string{"| a | b |", "|---|---|", "| c  | d |"}
	testing.expect(t, table_defer_format(lines, 2, 4, " "))
	testing.expect(t, !table_defer_format(lines, 2, 4, "x"))
	testing.expect(t, !table_defer_format(lines, 1, 2, " "))
}
