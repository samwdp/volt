package plays

import "core:fmt"
import "core:math/rand"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:syntax"

// After each kind of edit, the incrementally kept highlight spans equal a full re-highlight:
// typing, opening and closing a block comment (changes far below the edit), deleting lines,
// and replacing the whole text.
@(test)
play_incremental_highlight_matches_full :: proc(t: ^testing.T) {
	source := "fn main() {\n    let s = \"hi\"; // note\n}\n\nfn other(x: i32) -> i32 {\n    x + 1\n}\n"
	path, fixture_ok := play.write_fixture("incremental.rs", source)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open the file")
	play.assert_highlight_active(t, &p)

	check :: proc(t: ^testing.T, p: ^play.Play, step: string, loc := #caller_location) {
		play.frames(p, 1)
		b := editor.focused_buffer(&p.app.editor)
		text := buffer.contents(&b.text, context.temp_allocator)
		full := make([dynamic]model.Highlight_Span, context.temp_allocator)
		testing.expect(t, syntax.highlight(&p.app.editor.syntax, b.language, text, &full), "full highlight", loc = loc)
		same := len(full) == len(b.highlights)
		for i in 0 ..< min(len(full), len(b.highlights)) {
			if full[i] != b.highlights[i] {
				same = false
				testing.expectf(t, false, "%s: span %d differs: %v vs full %v", step, i, b.highlights[i], full[i], loc = loc)
				break
			}
		}
		testing.expectf(t, same, "%s: %d spans, full has %d", step, len(b.highlights), len(full), loc = loc)
	}

	play.keys(&p, "jA")
	play.type_text(&p, " let y = 2;")
	play.chord(&p, "escape")
	check(t, &p, "typing")

	play.keys(&p, "ggO")
	play.type_text(&p, "/*")
	play.chord(&p, "escape")
	check(t, &p, "open block comment")

	play.keys(&p, "Go")
	play.type_text(&p, "*/")
	play.chord(&p, "escape")
	check(t, &p, "close block comment")

	play.keys(&p, "ggdd")
	play.keys(&p, "Gdd")
	check(t, &p, "delete lines")

	play.keys(&p, "jjdd")
	check(t, &p, "delete inner line")

	b := editor.focused_buffer(&p.app.editor)
	buffer.load(&b.text, fmt.tprintf("struct S {{ a: u8 }}\n%s", "fn f() {}\n"))
	check(t, &p, "replace all")

	// Random inserts and deletes of syntax-heavy snippets (fixed seed).
	b = editor.focused_buffer(&p.app.editor)
	snippets := [?]string{"\"", "/*", "*/", "{", "}", "\n", "// c\n", "let z = 'a';", "fn g() {\n}\n", "r#\"x\"#"}
	r := rand.create(7)
	for step in 0 ..< 60 {
		n := buffer.length(&b.text)
		at := int(rand.uint32(rand.default_random_generator(&r)) % u32(n + 1))
		if step % 3 == 2 && n > 0 {
			end := min(n, at + 1 + int(rand.uint32(rand.default_random_generator(&r)) % 6))
			buffer.delete_range(&b.text, min(at, n - 1), end)
		} else {
			buffer.insert(&b.text, at, snippets[rand.uint32(rand.default_random_generator(&r)) % len(snippets)])
		}
		check(t, &p, fmt.tprintf("random step %d", step))
	}
}
