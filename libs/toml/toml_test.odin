package toml

import "core:strings"
import "core:testing"

@(test)
test_parse_config_shapes :: proc(t: ^testing.T) {
	text := `# comment
title = "volt" # trailing
[options]
"ui.line-number.relative" = true
font_size = 20
line_height = 1_000.5e-3
hex = 0xff
neg = -3
path = 'C:\tools\odin'
quote = "a \"b\" \u00e9\n"
multi = """
one \
   two"""
lit = '''
raw\n'''
list = [1, 2,
  3, # comment
]
nested = [[1], ["x"]]
point = { x = 1, y.z = "deep" }
day = 1979-05-27
[langs.rust]
indent = 4
[[servers]]
name = "a"
[[servers]]
name = "b"
[servers.env]
K = "v"
`
	root, err := parse(text)
	defer destroy(root)
	testing.expectf(t, err == nil, "parse error: %v", err)
	if root == nil {
		return
	}
	expect_string :: proc(t: ^testing.T, root: ^Table, path, want: string, loc := #caller_location) {
		v, ok := get(root, path)
		s, is_string := v.(string)
		testing.expectf(t, ok && is_string && s == want, "%s: %v", path, v, loc = loc)
	}
	expect_string(t, root, "title", "volt")
	options, _ := get_table(root, "options")
	relative, _ := get_key(options, "ui.line-number.relative")
	testing.expect_value(t, relative.(bool), true)
	testing.expect_value(t, options.values["font_size"].(i64), 20)
	testing.expect_value(t, options.values["line_height"].(f64), 1.0005)
	testing.expect_value(t, options.values["hex"].(i64), 255)
	testing.expect_value(t, options.values["neg"].(i64), -3)
	testing.expect_value(t, options.values["path"].(string), `C:\tools\odin`)
	testing.expect_value(t, options.values["quote"].(string), "a \"b\" é\n")
	testing.expect_value(t, options.values["multi"].(string), "one two")
	testing.expect_value(t, options.values["lit"].(string), "raw\\n")
	list := options.values["list"].(^Array)
	testing.expect_value(t, len(list.items), 3)
	testing.expect_value(t, list.items[2].(i64), 3)
	nested := options.values["nested"].(^Array)
	testing.expect_value(t, nested.items[1].(^Array).items[0].(string), "x")
	expect_string(t, root, "options.point.y.z", "deep")
	testing.expect_value(t, string(options.values["day"].(Datetime)), "1979-05-27")
	rust, _ := get_table(root, "langs.rust")
	testing.expect_value(t, rust.values["indent"].(i64), 4)
	servers := root.values["servers"].(^Array)
	testing.expect_value(t, len(servers.items), 2)
	second := servers.items[1].(^Table)
	testing.expect_value(t, second.values["name"].(string), "b")
	env, _ := get_table(second, "env")
	testing.expect_value(t, env.values["K"].(string), "v")
	// Document order is kept.
	testing.expect_value(t, options.keys[0], "ui.line-number.relative")
}

@(test)
test_parse_errors_have_positions :: proc(t: ^testing.T) {
	cases := [?]struct {
		text, message: string,
		line:          int,
	} {
		{"a = 1\na = 2\n", "defined twice", 2},
		{"[x]\n[x]\n", "defined twice", 2},
		{"font = Berkeley\n", "strings need quotes", 1},
		{"s = \"open\n", "unterminated", 1},
		{"a = 1 b = 2\n", "end of the line", 1},
		{"p = \"C:\\dir\"\n", "invalid escape", 1},
		{"list = [1 2]\n", "expected ','", 1},
		{"a = 1\na.b = 2\n", "not a table", 2},
	}
	for c in cases {
		root, err := parse(c.text)
		destroy(root)
		e, failed := err.?
		testing.expectf(t, failed, "%q should fail", c.text)
		if failed {
			testing.expectf(t, strings.contains(e.message, c.message), "%q: message %q", c.text, e.message)
			testing.expectf(t, e.line == c.line, "%q: line %d, want %d", c.text, e.line, c.line)
			delete(e.message)
		}
	}
}
