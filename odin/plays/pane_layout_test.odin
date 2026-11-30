package plays

import "core:testing"
import "libs:play"

// Split Panes and the Workspace Dock take real screen space: the focused Pane's page size and
// wrap width follow the layout, and every Pane renders without disturbing the others.

@(test)
play_panes_and_dock_layout :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	full_page := p.app.editor.viewport.page_lines
	full_cols := p.app.editor.viewport.wrap_cols
	testing.expect(t, full_page > 4, "a single Pane gets the whole height")

	// Stacked Panes: each gets about half the rows.
	play.run_command(&p, "pane.split-horizontal")
	play.frames(&p, 2)
	half_page := p.app.editor.viewport.page_lines
	testing.expectf(t, half_page < full_page && half_page >= full_page / 2 - 2, "half page: %d of %d", half_page, full_page)

	// Side by side: rows come back, columns halve.
	play.run_command(&p, "pane.close")
	play.run_command(&p, "pane.split-vertical")
	play.frames(&p, 2)
	testing.expect_value(t, p.app.editor.viewport.page_lines, full_page)
	testing.expectf(t, p.app.editor.viewport.wrap_cols < full_cols, "half width: %d of %d", p.app.editor.viewport.wrap_cols, full_cols)
	play.run_command(&p, "pane.close")
	play.frames(&p, 2)
	testing.expect_value(t, p.app.editor.viewport.wrap_cols, full_cols)

	// The Dock takes a column on the left.
	play.run_command(&p, "workspace.dock.toggle")
	play.frames(&p, 2)
	testing.expectf(t, p.app.editor.viewport.wrap_cols < full_cols, "dock narrows panes: %d of %d", p.app.editor.viewport.wrap_cols, full_cols)
	play.run_command(&p, "workspace.dock.toggle")
	play.frames(&p, 2)
	testing.expect_value(t, p.app.editor.viewport.wrap_cols, full_cols)
}
