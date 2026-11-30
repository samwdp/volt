package plays

import "core:strings"
import "core:testing"
import "libs:play"

MARKDOWN_FENCE_SOURCE :: "# Title\n\n```rust\nfn main() {}\n```\n\nHello **bold**.\n"

HTML_SCRIPT_SOURCE :: "<html><head></head><body><script>const x = 1;</script></body></html>\n"

@(test)
play_highlight_markdown_fenced_rust :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("inject.md", MARKDOWN_FENCE_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the markdown fixture")
	play.assert_language(t, &p, "markdown")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(MARKDOWN_FENCE_SOURCE, "Title"), "syntax.markup.heading.1")
	play.assert_token_at(t, &p, strings.index(MARKDOWN_FENCE_SOURCE, "fn"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(MARKDOWN_FENCE_SOURCE, "main"), "syntax.function")
}

@(test)
play_highlight_html_script_javascript :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("inject.html", HTML_SCRIPT_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the html fixture")
	play.assert_language(t, &p, "html")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(HTML_SCRIPT_SOURCE, "const"), "syntax.keyword")
}
