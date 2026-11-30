package editor

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import win "core:sys/windows"
import "libs:buffer"
import "libs:model"

// Oil listing options and actions beyond open/parent (Rust `user/oil.rs`, `shell/directory.rs`),
// with these differences on purpose:
// - deletes go to the Recycle Bin by default (Rust: permanent unless trash was toggled on), so
//   a bad `dd` + `:w` can be undone from Explorer; `[oil] trash = false` deletes outright;
// - sort cycles name, name descending and most-recent-first (Rust: name and name descending);
// - preview shows the entry in the next Pane and keeps focus on the listing, so moving and
//   previewing again updates that one Pane (Rust: a popup that covered the listing);
// - keys live in the User Library like every other binding (Rust: a separate `[oil]` keymap).

Oil_Options :: struct {
	show_hidden: bool,
	sort:        model.Oil_Sort,
	// Deletes go to the Recycle Bin.
	trash:       bool,
}

OIL_DEFAULTS :: Oil_Options {
	trash = true,
}

OIL_HELP :: `oil: edit in Insert, Escape applies (trailing / = directory). dd deletes. yy/p copies.
enter      open entry               -          parent directory
g p        preview in next pane     g w        open as Project Workspace
ctrl+\     open in vertical split   ctrl+|     open in horizontal split
g .        toggle dot entries       g s        cycle sort (name, name desc, recent)
g \        toggle Recycle Bin       g o        open with the system
g R        refresh                  g ?        this help
:w         apply (permanent delete asks twice when trash is off)`

// Listing text for `infos`: directories first (ending in `/`), then files, in `sort` order; dot
// entries only with `hidden`. Temp memory.
oil_listing :: proc(infos: []os.File_Info, hidden: bool, sort: model.Oil_Sort) -> string {
	order :: proc(a, b: os.File_Info, sort: model.Oil_Sort) -> bool {
		if (a.type == .Directory) != (b.type == .Directory) {
			return a.type == .Directory
		}
		switch sort {
		case .Name_Desc:
			return strings.compare(a.name, b.name) > 0
		case .Recent:
			at, bt := a.modification_time._nsec, b.modification_time._nsec
			if at != bt {
				return at > bt
			}
		case .Name:
		}
		return strings.compare(a.name, b.name) < 0
	}
	switch sort {
	case .Name:
		slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return order(a, b, .Name)})
	case .Name_Desc:
		slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return order(a, b, .Name_Desc)})
	case .Recent:
		slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return order(a, b, .Recent)})
	}
	listing := strings.builder_make(context.temp_allocator)
	for info in infos {
		if !hidden && strings.has_prefix(info.name, ".") {
			continue
		}
		if strings.builder_len(listing) > 0 {
			strings.write_byte(&listing, '\n')
		}
		strings.write_string(&listing, info.name)
		if info.type == .Directory {
			strings.write_byte(&listing, '/')
		}
	}
	return strings.to_string(listing)
}

// The focused Directory Buffer, or nil.
@(private)
focused_listing :: proc(e: ^Editor) -> ^model.Buffer {
	focused := model.focused_buffer(&e.model)
	if focused == nil || focused.kind != .Directory {
		return nil
	}
	return focused
}

// Re-reads the focused listing, keeping the cursor on the same entry. Unapplied edits are kept
// (the listing is not reloaded) and reported.
oil_refresh :: proc(e: ^Editor) -> bool {
	b := focused_listing(e)
	if b == nil {
		return false
	}
	if model.buffer_dirty(b) {
		log_message(e, "oil: Escape/:w to apply, or undo, before refreshing")
		return false
	}
	_, entry, _ := oil_entry_under_cursor(e)
	entry = strings.clone(oil_strip_icon(entry), context.temp_allocator)
	path := strings.clone(b.path, context.temp_allocator)
	if !open_directory(e, path) {
		return false
	}
	oil_cursor_to_entry(e, entry)
	return true
}

@(private)
oil_cursor_to_entry :: proc(e: ^Editor, entry: string) {
	b := focused_listing(e)
	if b == nil || len(entry) == 0 {
		return
	}
	text := buffer.contents(&b.text, context.temp_allocator)
	at := 0
	for line in strings.split_lines(text, context.temp_allocator) {
		if oil_strip_icon(line) == entry {
			buffer.set_cursor(&b.text, at)
			return
		}
		at += len(line) + 1
	}
}

oil_toggle_hidden :: proc(e: ^Editor) -> bool {
	b := focused_listing(e)
	if b == nil {
		return false
	}
	b.oil_hidden = !b.oil_hidden
	if !oil_refresh(e) {
		b.oil_hidden = !b.oil_hidden
		return false
	}
	log_message(e, "oil: showing dot entries" if b.oil_hidden else "oil: hiding dot entries")
	return true
}

oil_cycle_sort :: proc(e: ^Editor) -> bool {
	b := focused_listing(e)
	if b == nil {
		return false
	}
	before := b.oil_sort
	b.oil_sort = model.Oil_Sort((int(b.oil_sort) + 1) % len(model.Oil_Sort))
	if !oil_refresh(e) {
		b.oil_sort = before
		return false
	}
	names := [model.Oil_Sort]string {
		.Name      = "name",
		.Name_Desc = "name, descending",
		.Recent    = "most recent first",
	}
	log_message(e, fmt.tprintf("oil: sorted by %s", names[b.oil_sort]))
	return true
}

oil_toggle_trash :: proc(e: ^Editor) -> bool {
	e.oil.trash = !e.oil.trash
	log_message(e, "oil: deletes go to the Recycle Bin" if e.oil.trash else "oil: deletes are permanent")
	return true
}

// Full path of the entry on the cursor row; false on an empty row or outside a listing.
@(private)
oil_entry_path :: proc(e: ^Editor) -> (path: string, is_dir: bool, ok: bool) {
	dir, entry, found := oil_entry_under_cursor(e)
	if !found {
		return
	}
	entry = oil_strip_icon(entry)
	if len(entry) == 0 {
		return
	}
	is_dir = strings.has_suffix(entry, "/")
	return join_path(dir, strings.trim_suffix(entry, "/")), is_dir, true
}

// Opens the entry with the program Windows associates with it (folders open in Explorer).
oil_open_external :: proc(e: ^Editor) -> bool {
	path, _, ok := oil_entry_path(e)
	if !ok {
		return false
	}
	native, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
	result := win.ShellExecuteW(nil, win.utf8_to_wstring("open"), win.utf8_to_wstring(native), nil, nil, win.SW_SHOWNORMAL)
	if uintptr(rawptr(result)) <= 32 {
		log_message(e, fmt.tprintf("oil: cannot open %s externally", native))
		return false
	}
	return true
}

// Shows the entry in the next Pane (splitting once if there is only one) and keeps focus on the
// listing.
oil_preview :: proc(e: ^Editor) -> bool {
	path, is_dir, ok := oil_entry_path(e)
	if !ok {
		return false
	}
	path = strings.clone(path, context.temp_allocator)
	workspace := model.active_workspace(&e.model)
	listing_pane := workspace.active_pane
	if len(workspace.panes) < 2 {
		pane_split(e, .Vertical)
	} else {
		workspace.active_pane = (listing_pane + 1) % len(workspace.panes)
	}
	opened := open_directory(e, path) if is_dir else open_file(e, path)
	workspace.active_pane = listing_pane
	return opened
}

// Opens the entry in a new Pane split from the listing's.
oil_open_split :: proc(e: ^Editor, orientation: model.Split_Orientation) -> bool {
	path, is_dir, ok := oil_entry_path(e)
	if !ok {
		return false
	}
	path = strings.clone(path, context.temp_allocator)
	// Two Panes at most: with both open, the entry opens in the other one.
	if !pane_split(e, orientation) {
		pane_focus_next(e)
	}
	return open_directory(e, path) if is_dir else open_file(e, path)
}

oil_show_help :: proc(e: ^Editor) -> bool {
	notify_simple(e, "oil.help", .Info, "oil", OIL_HELP)
	return true
}

// Moves `path` (a file or directory) to the Recycle Bin.
oil_trash :: proc(path: string) -> bool {
	native, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
	// pFrom is a list of paths, each NUL-terminated, ending with an extra NUL.
	from := win.utf8_to_utf16(native, context.temp_allocator)
	list := make([]u16, len(from) + 2, context.temp_allocator)
	copy(list, from)
	op := win.SHFILEOPSTRUCTW {
		wFunc  = win.FO_DELETE,
		pFrom  = cstring16(raw_data(list)),
		fFlags = win.FOF_ALLOWUNDO | win.FOF_NOCONFIRMATION | win.FOF_SILENT | win.FOF_NOERRORUI,
	}
	return win.SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted
}

