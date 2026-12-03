package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:model"
import "libs:play"

// Bare C/C++ files with no compile_commands: clangd must still hover through Volt.
@(test)
play_clangd_serves_cpp_and_c_without_compile_db :: proc(t: ^testing.T) {
	cpp_src := "#include <iostream>\nint main() {\n  std::cout << \"hi\\n\";\n  return 0;\n}\n"
	c_src := "#include <stdio.h>\nint main(void) {\n  printf(\"hi\\n\");\n  return 0;\n}\n"
	cpp_path, cpp_ok := play.write_fixture("clangd_main.cpp", cpp_src)
	testing.expect(t, cpp_ok, "write main.cpp fixture")
	if !cpp_ok {
		return
	}
	defer delete(cpp_path)
	defer play.remove_fixture(cpp_path)
	c_path, c_ok := play.write_fixture("clangd_main.c", c_src)
	testing.expect(t, c_ok, "write main.c fixture")
	if !c_ok {
		return
	}
	defer delete(c_path)
	defer play.remove_fixture(c_path)

	spec, has_spec := editor.language_server_for_path(cpp_path)
	testing.expect(t, has_spec && spec.id == "clangd", "clangd matches .cpp")
	testing.expect_value(t, editor.spec_language_id(spec, cpp_path), "cpp")
	testing.expect_value(t, editor.spec_language_id(spec, c_path), "c")

	resolved, resolved_ok := editor.resolve_language_server_program(spec.program, spec.id, context.temp_allocator)
	if !resolved_ok {
		testing.expect(t, false, "clangd must be on PATH for this play")
		return
	}
	testing.expect(t, strings.contains(strings.to_lower(resolved, context.temp_allocator), "clangd"), resolved)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, cpp_path), "open main.cpp")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == model.Buffer_Kind.File, "file buffer focused")
	ready := false
	for _ in 0 ..< 240 {
		app.frame(p.app)
		if editor.lsp_ready(&p.app.editor) {
			ready = true
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, ready, "clangd session ready")

	// Cursor on `cout` (line index 2).
	play.chord(&p, "2G")
	play.chord(&p, "0")
	play.chord(&p, "ww")
	testing.expect(t, play.request_hover(&p), "hover request")
	hover_ok := play.wait_for_hover(&p, "cout", 12 * time.Second) ||
		play.wait_for_hover(&p, "ostream", 2 * time.Second) ||
		play.wait_for_hover(&p, "basic_ostream", 2 * time.Second)
	testing.expectf(
		t,
		hover_ok,
		"clangd hover on cout should describe the symbol, got %q; diags=%d",
		editor.hover(&p.app.editor),
		len(editor.diagnostics(&p.app.editor)),
	)

	testing.expect(t, play.open_file(&p, c_path), "open main.c")
	for _ in 0 ..< 40 {
		app.frame(p.app)
		time.sleep(50 * time.Millisecond)
	}
	play.chord(&p, "2G")
	play.chord(&p, "0")
	play.chord(&p, "w")
	testing.expect(t, play.request_hover(&p), "hover request on printf")
	c_hover := play.wait_for_hover(&p, "printf", 12 * time.Second)
	testing.expectf(
		t,
		c_hover,
		"clangd hover on printf should work for .c, got %q; diags=%d",
		editor.hover(&p.app.editor),
		len(editor.diagnostics(&p.app.editor)),
	)
}

// Same as above, but the Project Workspace root is the folder (user: open P:/testc then the file).
@(test)
play_clangd_in_project_workspace_folder :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("clangd_ws", {"main.cpp", "main.c"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	cpp_path := play.fixture_path(root, "main.cpp")
	c_path := play.fixture_path(root, "main.c")
	defer delete(cpp_path)
	defer delete(c_path)
	cpp_src := "#include <iostream>\nint main() {\n  std::cout << \"hi\\n\";\n  return 0;\n}\n"
	c_src := "#include <stdio.h>\nint main(void) {\n  printf(\"hi\\n\");\n  return 0;\n}\n"
	testing.expect(t, os.write_entire_file(cpp_path, transmute([]u8)cpp_src) == nil)
	testing.expect(t, os.write_entire_file(c_path, transmute([]u8)c_src) == nil)

	resolved, resolved_ok := editor.resolve_language_server_program("clangd", "clangd", context.temp_allocator)
	if !resolved_ok {
		testing.expect(t, false, "clangd must be on PATH for this play")
		return
	}
	_ = resolved

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_project_workspace(&p, root), "open folder as Project Workspace")
	play.assert_project_workspace(t, &p, root)
	testing.expectf(t, os.exists(cpp_path), "cpp still on disk at %q", cpp_path)
	testing.expect(t, play.open_file(&p, cpp_path), "open main.cpp in project workspace")
	ready := false
	for _ in 0 ..< 240 {
		app.frame(p.app)
		if editor.lsp_ready(&p.app.editor) {
			ready = true
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, ready, "clangd ready in project workspace")
	play.chord(&p, "2G")
	play.chord(&p, "0")
	play.chord(&p, "ww")
	testing.expect(t, play.request_hover(&p), "hover request")
	testing.expectf(
		t,
		play.wait_for_hover(&p, "cout", 12 * time.Second) ||
			play.wait_for_hover(&p, "ostream", 2 * time.Second),
		"hover in project workspace, got %q; diags=%d",
		editor.hover(&p.app.editor),
		len(editor.diagnostics(&p.app.editor)),
	)
}
