package plays

import "core:os"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:play"

// Editing an oil listing applies on Escape (create/rename) and on `dd` (delete). `yy`/`p` copies
// across directories. `:w` still applies and is how permanent deletes confirm when trash is off.
@(test)
play_oil_edit_applies_on_leave_insert :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("oil-edit")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)
	file :: proc(root, name: string) -> string {
		return strings.concatenate({root, "/", name}, context.temp_allocator)
	}
	_ = os.write_entire_file(file(root, "a.txt"), "a\n")
	_ = os.write_entire_file(file(root, "b.txt"), "b\n")
	_ = os.make_directory(file(root, "sub"))

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, editor.open_directory(&p.app.editor, root), "list the directory")
	play.frames(&p, 1)
	play.assert_buffer_text(t, &p, "sub/\na.txt\nb.txt")

	// Rename via `r` applies immediately (Normal-mode edit).
	play.keys(&p, "jrc")
	testing.expect(t, os.exists(file(root, "c.txt")) && !os.exists(file(root, "a.txt")), "a.txt renamed to c.txt")
	play.assert_buffer_text(t, &p, "sub/\nb.txt\nc.txt")

	// Create a file under a new directory and an empty directory: Insert then Escape.
	play.keys(&p, "G")
	play.keys(&p, "o")
	play.type_text(&p, "new/deep.txt")
	play.chord(&p, "enter")
	play.type_text(&p, "empty/")
	play.chord(&p, "escape")
	testing.expect(t, os.exists(file(root, "new/deep.txt")), "new/deep.txt created on Escape")
	testing.expect(t, os.is_dir(file(root, "empty")), "empty/ created on Escape")

	// `dd` deletes immediately (Recycle Bin when trash is on).
	play.keys(&p, "gg")
	play.flush_keys(&p)
	text := play.buffer_text(&p)
	at := strings.index(text, "b.txt")
	testing.expect(t, at >= 0, "b.txt listed")
	play.keys(&p, "gg")
	for line in strings.split_lines(text[:at], context.temp_allocator)[1:] {
		_ = line
		play.keys(&p, "j")
	}
	play.keys(&p, "dd")
	testing.expect(t, !os.exists(file(root, "b.txt")), "dd deletes b.txt")
	testing.expect(t, !editor.buffer_modified(editor.focused_buffer(&p.app.editor)), "listing matches disk")
}

// `yy` in one oil listing and `p` in another copies the entry by basename (Rust parity).
@(test)
play_oil_yy_p_copies_across_directories :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("oil-copy")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)
	file :: proc(root, name: string) -> string {
		return strings.concatenate({root, "/", name}, context.temp_allocator)
	}
	_ = os.make_directory(file(root, "source"))
	_ = os.make_directory(file(root, "dest"))
	_ = os.write_entire_file(file(root, "source/alpha.txt"), "alpha\n")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, editor.open_directory(&p.app.editor, file(root, "source")), "open source")
	play.frames(&p, 1)
	play.keys(&p, "yy")

	testing.expect(t, editor.open_directory(&p.app.editor, file(root, "dest")), "open dest")
	play.frames(&p, 1)
	play.keys(&p, "p")
	testing.expect(t, os.exists(file(root, "dest/alpha.txt")), "alpha.txt copied into dest")
	data, err := os.read_entire_file(file(root, "dest/alpha.txt"), context.temp_allocator)
	testing.expect(t, err == nil && string(data) == "alpha\n", "copied contents match")
	play.assert_buffer_text(t, &p, "alpha.txt")
}

// Listing options live on the listing: `g .` shows dot entries, `g s` cycles the sort, `g p`
// previews in the next Pane with focus kept. Oil keys never shadow core ones: `ctrl+p` in a
// listing still opens the command picker.
@(test)
play_oil_listing_options_and_preview :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("oil-options")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer delete(root)
	defer play.remove_tree(root)
	file :: proc(root, name: string) -> string {
		return strings.concatenate({root, "/", name}, context.temp_allocator)
	}
	_ = os.write_entire_file(file(root, "a.txt"), "alpha\n")
	_ = os.write_entire_file(file(root, "b.txt"), "beta\n")
	_ = os.write_entire_file(file(root, ".hidden"), "h\n")

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, editor.open_directory(&p.app.editor, root), "list the directory")
	play.frames(&p, 1)
	play.assert_buffer_text(t, &p, "a.txt\nb.txt")

	play.keys(&p, "g.")
	play.assert_buffer_text(t, &p, ".hidden\na.txt\nb.txt")
	play.keys(&p, "g.")
	play.assert_buffer_text(t, &p, "a.txt\nb.txt")

	play.keys(&p, "gs")
	play.assert_buffer_text(t, &p, "b.txt\na.txt")
	play.keys(&p, "gs")
	play.keys(&p, "gs")
	play.assert_buffer_text(t, &p, "a.txt\nb.txt")

	// Preview `b.txt`: a second Pane shows it; the listing keeps focus.
	play.keys(&p, "jgp")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)
	testing.expect(t, editor.focused_buffer(&p.app.editor).kind == .Directory, "focus stays on the listing")
	testing.expect_value(t, editor.pane_buffer_name(&p.app.editor, 1), "b.txt")
	// Previewing another entry reuses that Pane.
	play.keys(&p, "kgp")
	testing.expect_value(t, editor.pane_count(&p.app.editor), 2)
	testing.expect_value(t, editor.pane_buffer_name(&p.app.editor, 1), "a.txt")

	// `ctrl+p` in the listing is still the command picker.
	play.chord(&p, "ctrl+p")
	testing.expect(t, editor.picker_open(&p.app.editor) && p.app.editor.picker.source == .Commands, "ctrl+p opens the command picker in a listing")
}
