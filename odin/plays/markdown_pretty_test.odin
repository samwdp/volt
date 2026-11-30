package plays

import "core:strings"
import "core:testing"
import "libs:markdown"
import "libs:play"
import nfs "libs:editor/nerd_font_symbols"

PRETTY_SOURCE :: "# Title\n\n- bullet\n1. first\n2. second\n1) paren\n- [ ] task\n- [x] done\n\n---\n\n[link](https://example.com)\n"

@(test)
play_markdown_pretty_ordered_keeps_digits :: proc(t: ^testing.T) {
	cfg := markdown.default_config(context.temp_allocator)
	defer markdown.destroy_config(&cfg)
	plan := markdown.plan_text(PRETTY_SOURCE, cfg, context.temp_allocator)
	defer markdown.destroy_plan(&plan)

	testing.expect(t, plan.enabled, "pretty plan should be enabled")

	// Line 3: "1. first" — numbered icon, digits stay, terminator concealed.
	line3 := "1. first"
	out3 := markdown.display_line(plan, 3, line3, false, context.temp_allocator)
	testing.expect(t, strings.contains(out3, "1"), "ordered display should keep the digit")
	testing.expect(t, strings.contains(out3, "first"), "ordered display should keep the text")
	testing.expect(t, !strings.contains(out3, "1."), "ordered display should conceal the dot")
	testing.expect(
		t,
		strings.contains(out3, nfs.MD_FORMAT_LIST_NUMBERED),
		"ordered list should use the numbered icon, not a bullet",
	)
	testing.expect(
		t,
		!strings.contains(out3, nfs.MD_FORMAT_LIST_BULLETED) || strings.contains(out3, nfs.MD_FORMAT_LIST_NUMBERED),
		"ordered line must carry the numbered glyph",
	)

	// Line 2: "- bullet" — bulleted icon, marker concealed.
	line2 := "- bullet"
	out2 := markdown.display_line(plan, 2, line2, false, context.temp_allocator)
	testing.expect(t, strings.contains(out2, nfs.MD_FORMAT_LIST_BULLETED), "unordered should use bullet icon")
	testing.expect(t, strings.contains(out2, "bullet"), "unordered should keep the text")
	testing.expect(t, !strings.has_prefix(strings.trim_left_space(out2), "- "), "unordered should conceal '- '")

	// Line 5: "1) paren" — also numbered.
	line5 := "1) paren"
	out5 := markdown.display_line(plan, 5, line5, false, context.temp_allocator)
	testing.expect(t, strings.contains(out5, "1"), "paren ordered should keep the digit")
	testing.expect(t, strings.contains(out5, nfs.MD_FORMAT_LIST_NUMBERED), "paren ordered should use numbered icon")

	// Anti-conceal returns raw source.
	raw := markdown.display_line(plan, 3, line3, true, context.temp_allocator)
	testing.expect(t, raw == line3, "anti-conceal should return the raw source line")
}

@(test)
play_markdown_pretty_toggle_and_package :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_package_active(t, &p, "markdown_pretty")
	play.assert_command_registered(t, &p, "markdown.pretty.toggle")
	play.assert_markdown_pretty(t, &p, true)

	testing.expect(t, play.run_command(&p, "markdown.pretty.toggle"), "toggle should run")
	play.assert_markdown_pretty(t, &p, false)
	play.run_command(&p, "markdown.pretty.toggle")
	play.assert_markdown_pretty(t, &p, true)
}
