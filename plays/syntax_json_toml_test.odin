package plays

import "core:strings"
import "core:testing"
import "libs:play"

JSON_SOURCE :: "{\"name\": \"volt\", \"count\": 3, \"on\": true}\n"
TOML_SOURCE :: "# note\nname = \"volt\"\ncount = 3\n"

@(test)
play_highlight_json_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.json", JSON_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the json fixture")
	play.assert_language(t, &p, "json")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(JSON_SOURCE, "name"), "syntax.property")
	play.assert_token_at(t, &p, strings.index(JSON_SOURCE, "volt"), "syntax.string")
	play.assert_token_at(t, &p, strings.index(JSON_SOURCE, "3"), "syntax.number")
	play.assert_token_at(t, &p, strings.index(JSON_SOURCE, "true"), "syntax.constant.builtin")
	play.assert_theme_resolves(t, &p)
}

@(test)
play_highlight_toml_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.toml", TOML_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the toml fixture")
	play.assert_language(t, &p, "toml")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(TOML_SOURCE, "# note"), "syntax.comment")
	play.assert_token_at(t, &p, strings.index(TOML_SOURCE, "name"), "syntax.property")
	play.assert_token_at(t, &p, strings.index(TOML_SOURCE, "\"volt\""), "syntax.string")
	play.assert_token_at(t, &p, strings.index(TOML_SOURCE, "="), "syntax.operator")
	play.assert_token_at(t, &p, strings.index(TOML_SOURCE, "3"), "syntax.number")
	play.assert_theme_resolves(t, &p)
}
