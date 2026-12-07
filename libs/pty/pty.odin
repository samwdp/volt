// Package pty binds a pseudo-console Owned Process to a terminal Buffer via a VT cell grid.
// The grid is the source of truth; the Buffer is a plain-text mirror for existing draw/search.
package pty

import "core:math"
import "core:strings"
import "core:unicode/utf8"
import "libs:buffer"
import "libs:input"
import "libs:model"
import "libs:process"

Terminal :: struct {
	open:      bool,
	process:   process.Owned_Process_Id,
	// Owning Workspace: Buffer_Id is per-Workspace, so sync/paint must key both.
	workspace: model.Workspace_Id,
	buffer:    model.Buffer_Id,
	grid:      Grid,
	g_pending: bool, // Normal-mode `g` prefix for `gg`
}

// Boots the VT grid for a new or resized terminal surface.
init_terminal_grid :: proc(term: ^Terminal, cols, rows: int, allocator := context.allocator) {
	destroy_grid(&term.grid)
	init_grid(&term.grid, cols, rows, 2000, allocator)
}

destroy_terminal :: proc(term: ^Terminal) {
	destroy_grid(&term.grid)
	term^ = {}
}

// Appends drained PTY output into the grid. True when any viewport row was damaged.
poll :: proc(registry: ^process.Process_Registry, term: ^Terminal) -> bool {
	if !term.open {
		return false
	}
	chunk, drained := process.drain(registry, term.process, context.temp_allocator)
	if !drained || len(chunk) == 0 {
		return false
	}
	feed(&term.grid, transmute([]u8)string(chunk))
	if reply := take_reply(&term.grid, context.temp_allocator); len(reply) > 0 {
		process.write(registry, term.process, reply)
	}
	return damaged(&term.grid)
}

// Rewrites `text` from the grid. Normal/Visual: full scrollback+screen so Vim navigates
// like any Buffer. Insert: the live viewport only.
sync_buffer :: proc(term: ^Terminal, text: ^buffer.Buffer) {
	if text == nil || !term.open {
		return
	}
	sync_buffer_from_grid(&term.grid, text)
}

// Same as sync_buffer for a bare Grid (Rex terminal sessions).
sync_buffer_from_grid :: proc(g: ^Grid, text: ^buffer.Buffer) {
	if text == nil || g == nil {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	if g.normal {
		n := history_lines(g)
		for abs in 0 ..< n {
			strings.write_string(&b, line_plain_abs(g, abs, context.temp_allocator))
			if abs + 1 < n {
				strings.write_byte(&b, '\n')
			}
		}
	} else {
		for row in 0 ..< rows(g) {
			strings.write_string(&b, line_plain(g, row, context.temp_allocator))
			if row + 1 < rows(g) {
				strings.write_byte(&b, '\n')
			}
		}
	}
	buffer.load(text, strings.to_string(b))
	c := cursor(g)
	c_row := c.row
	c_col := c.col
	if g.normal {
		c_row = len(g.scrollback) + c.row
	}
	offset := 0
	for r in 0 ..< c_row {
		line := line_plain_abs(g, r, context.temp_allocator) if g.normal else line_plain(g, r, context.temp_allocator)
		offset += len(line) + 1
	}
	line := line_plain_abs(g, c_row, context.temp_allocator) if g.normal else line_plain(g, c_row, context.temp_allocator)
	col_bytes := 0
	cols_seen := 0
	for cols_seen < c_col && col_bytes < len(line) {
		_, size := utf8.decode_rune(line[col_bytes:])
		if size <= 0 {
			break
		}
		col_bytes += size
		cols_seen += 1
	}
	offset += col_bytes
	buffer.set_cursor(text, math.clamp(offset, 0, buffer.length(text)))
	clear_damage(g)
}

// Resizes the grid and the ConPTY. Prefer calling when the popup cell size changes.
resize_session :: proc(registry: ^process.Process_Registry, term: ^Terminal, cols, rows: int) -> bool {
	if !term.open {
		return false
	}
	resize_grid(&term.grid, cols, rows)
	return process.resize_terminal(registry, term.process, cols, rows)
}

// Sends committed text to the terminal.
send_text :: proc(registry: ^process.Process_Registry, term: ^Terminal, text: string) -> bool {
	return term.open && process.write(registry, term.process, text)
}

// Terminal input bytes for a key press. False for keys the terminal leaves to the keymap.
// Printable keys without ctrl/alt report false: their text arrives as a Text event.
chord_bytes :: proc(chord: input.Chord, app_cursor := false) -> (bytes: string, ok: bool) {
	if app_cursor {
		// DECCKM (vim, less, htop): cursor keys in application mode.
		switch chord.key {
		case input.KEY_UP:
			return "\x1bOA", true
		case input.KEY_DOWN:
			return "\x1bOB", true
		case input.KEY_RIGHT:
			return "\x1bOC", true
		case input.KEY_LEFT:
			return "\x1bOD", true
		}
	}
	switch chord.key {
	case input.KEY_ENTER:
		return "\r", true
	case input.KEY_BACKSPACE:
		return "\x7f", true
	case input.KEY_TAB:
		return "\t", true
	case input.KEY_ESCAPE:
		return "\x1b", true
	case input.KEY_DELETE:
		return "\x1b[3~", true
	case input.KEY_UP:
		return "\x1b[A", true
	case input.KEY_DOWN:
		return "\x1b[B", true
	case input.KEY_RIGHT:
		return "\x1b[C", true
	case input.KEY_LEFT:
		return "\x1b[D", true
	case input.KEY_PAGEUP:
		return "\x1b[5~", true
	case input.KEY_PAGEDOWN:
		return "\x1b[6~", true
	}
	if .Ctrl in chord.mods && .Alt not_in chord.mods && chord.key >= 'a' && chord.key <= 'z' {
		i := int(chord.key - 'a')
		return control_bytes[i:i + 1], true
	}
	return "", false
}

@(private)
control_bytes := "\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a"
