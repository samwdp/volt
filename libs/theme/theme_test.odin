package theme

import "core:strings"
import "core:testing"

@(test)
parse_token_style_suffixes :: proc(t: ^testing.T) {
	palette := make(map[string]u32)
	defer delete(palette)
	palette["red"] = 0xcc241dff

	heading, ok, err := resolve_token_value("pallet.red;bold;italic", palette)
	testing.expect(t, ok, "bold;italic should parse")
	testing.expect_value(t, err, "")
	testing.expect_value(t, heading.rgba, u32(0xcc241dff))
	testing.expect(t, .Bold in heading.style)
	testing.expect(t, .Italic in heading.style)

	strong: Token
	strong, ok, err = resolve_token_value("pallet.red;bold", palette)
	testing.expect(t, ok)
	testing.expect_value(t, err, "")
	testing.expect(t, .Bold in strong.style)
	testing.expect(t, .Italic not_in strong.style)

	emphasis: Token
	emphasis, ok, err = resolve_token_value("#cc241d;italic", palette)
	testing.expect(t, ok)
	testing.expect_value(t, err, "")
	testing.expect(t, .Bold not_in emphasis.style)
	testing.expect(t, .Italic in emphasis.style)

	plain: Token
	plain, ok, err = resolve_token_value("pallet.red", palette)
	testing.expect(t, ok)
	testing.expect_value(t, err, "")
	testing.expect(t, plain.style == {})
}

@(test)
parse_token_rejects_unsupported_style :: proc(t: ^testing.T) {
	palette := make(map[string]u32)
	defer delete(palette)
	palette["red"] = 0xcc241dff

	_, ok, err := resolve_token_value("pallet.red;underline", palette)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(err, "underline"))
}
