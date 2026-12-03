package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:buffer"
import "libs:editor"
import "libs:markdown"
import "libs:model"
import "libs:play"
import "user:sdk"

PRETTY_SOURCE :: "# Title\n\n- bullet\n1. first\n2. second\n1) paren\n- [ ] task\n- [x] done\n\n---\n\n[link](https://example.com)\n"

@(private)
test_pretty_config :: proc(allocator := context.allocator) -> markdown.Config {
	icons := [?]sdk.Markdown_Pretty_Icon {
		{"atx_h1_marker", sdk.MD_FORMAT_HEADER_1},
		{"list_marker_minus", sdk.MD_FORMAT_LIST_BULLETED},
		{"list_marker_dot", sdk.MD_FORMAT_LIST_NUMBERED},
		{"list_marker_parenthesis", sdk.MD_FORMAT_LIST_NUMBERED},
		{"task_list_marker_unchecked", sdk.MD_CHECKBOX_BLANK_OUTLINE},
		{"task_list_marker_checked", sdk.MD_CHECKBOX_MARKED},
		{"thematic_break", sdk.COD_HORIZONTAL_RULE},
		{"inline_link", sdk.MD_LINK},
	}
	return markdown.config_from_sdk(sdk.make_markdown_pretty_config(true, icons[:]), allocator)
}

@(test)
play_markdown_pretty_ordered_keeps_digits :: proc(t: ^testing.T) {
	cfg := test_pretty_config(context.temp_allocator)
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
		strings.contains(out3, sdk.MD_FORMAT_LIST_NUMBERED),
		"ordered list should use the numbered icon, not a bullet",
	)
	testing.expect(
		t,
		!strings.contains(out3, sdk.MD_FORMAT_LIST_BULLETED) || strings.contains(out3, sdk.MD_FORMAT_LIST_NUMBERED),
		"ordered line must carry the numbered glyph",
	)

	// Line 2: "- bullet" — bulleted icon, marker concealed.
	line2 := "- bullet"
	out2 := markdown.display_line(plan, 2, line2, false, context.temp_allocator)
	testing.expect(t, strings.contains(out2, sdk.MD_FORMAT_LIST_BULLETED), "unordered should use bullet icon")
	testing.expect(t, strings.contains(out2, "bullet"), "unordered should keep the text")
	testing.expect(t, !strings.has_prefix(strings.trim_left_space(out2), "- "), "unordered should conceal '- '")

	// Line 5: "1) paren" — also numbered.
	line5 := "1) paren"
	out5 := markdown.display_line(plan, 5, line5, false, context.temp_allocator)
	testing.expect(t, strings.contains(out5, "1"), "paren ordered should keep the digit")
	testing.expect(t, strings.contains(out5, sdk.MD_FORMAT_LIST_NUMBERED), "paren ordered should use numbered icon")

	// Anti-conceal returns raw source.
	raw := markdown.display_line(plan, 3, line3, true, context.temp_allocator)
	testing.expect(t, raw == line3, "anti-conceal should return the raw source line")
}

@(test)
play_markdown_pretty_multi_link_icons_inline :: proc(t: ^testing.T) {
	cfg := test_pretty_config(context.temp_allocator)
	defer markdown.destroy_config(&cfg)
	source := "- [@vitejs/plugin-react](https://example.com/a) uses [Babel](https://babeljs.io/) for Fast Refresh\n"
	plan := markdown.plan_text(source, cfg, context.temp_allocator)
	defer markdown.destroy_plan(&plan)

	line := source[:len(source) - 1]
	out := markdown.display_line(plan, 0, line, false, context.temp_allocator)
	piled := strings.concatenate(
		{sdk.MD_FORMAT_LIST_BULLETED, " ", sdk.MD_LINK, " ", sdk.MD_LINK, " "},
		context.temp_allocator,
	)
	testing.expect(t, !strings.has_prefix(out, piled), "link icons must not pile at line start")
	testing.expect(
		t,
		strings.contains(out, strings.concatenate({sdk.MD_LINK, " @vitejs/plugin-react"}, context.temp_allocator)),
		"first link icon should sit before its label",
	)
	testing.expect(
		t,
		strings.contains(out, strings.concatenate({sdk.MD_LINK, " Babel"}, context.temp_allocator)),
		"second link icon should sit before its label",
	)
	testing.expect(t, !strings.contains(out, "https://"), "link destinations should stay concealed")
}

@(test)
play_markdown_pretty_toggle_and_package :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	play.assert_package_active(t, &p, "markdown_pretty")
	play.assert_command_registered(t, &p, "markdown.pretty.toggle")
	play.assert_markdown_pretty(t, &p, true)
	testing.expect(t, p.app.user.has_markdown_pretty, "user.dll should export Pretty config")
	testing.expect(t, len(p.app.editor.markdown_pretty_cfg.icons) > 0, "editor should own script icon map")

	testing.expect(t, play.run_command(&p, "markdown.pretty.toggle"), "toggle should run")
	play.assert_markdown_pretty(t, &p, false)
	play.run_command(&p, "markdown.pretty.toggle")
	play.assert_markdown_pretty(t, &p, true)
}

@(test)
play_markdown_pretty_plans_inline_data_url_image :: proc(t: ^testing.T) {
	cfg := test_pretty_config(context.allocator)
	defer markdown.destroy_config(&cfg)
	// 1x1 PNG
	png := "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
	source := fmt.tprintf("![red](data:image/png;base64,%s)\n", png)
	plan := markdown.plan_text(source, cfg, context.allocator)
	defer markdown.destroy_plan(&plan)

	lp, ok := plan.lines[0]
	testing.expect(t, ok, "image line should be planned")
	testing.expect_value(t, lp.image.kind, markdown.Image_Kind.Data)
	testing.expect(t, lp.image.end_col > lp.image.start_col, "image should cover the markdown span")
	display := markdown.display_line(plan, 0, source[:len(source) - 1], false, context.temp_allocator)
	testing.expect(t, display == "", "pretty image lines use empty display text")

	rows := editor.markdown_pretty_image_rows(1, 64, 320, 16, 24)
	testing.expect(t, rows > 1, "scaled image should occupy multiple visual rows")
}

@(test)
play_markdown_pretty_buffer_exposes_inline_image :: proc(t: ^testing.T) {
	png := "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
	body := fmt.tprintf("![dot](data:image/png;base64,%s)\nmore\n", png)
	path, fixture_ok := play.write_fixture("pretty_image.md", body)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "open markdown with data URL image")
	play.assert_language(t, &p, "markdown")
	play.assert_markdown_pretty(t, &p, true)
	play.keys(&p, "j") // anti-conceal off the image line

	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil, "focused buffer")
	if focused == nil {
		return
	}
	paint := editor.markdown_pretty_paint_begin(&p.app.editor, focused, context.temp_allocator)
	defer editor.markdown_pretty_paint_end(&paint)
	image, img_ok := editor.markdown_pretty_line_image(paint, 0)
	testing.expect(t, img_ok, "pretty paint should expose the inline image")
	testing.expect_value(t, image.kind, markdown.Image_Kind.Data)
	testing.expect(t, play.run_command(&p, "user.hello"), "frame after image plan should still run")
}

@(test)
play_markdown_pretty_keeps_theme_colors_on_changed_tokens :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("pretty_theme.md", "# Title\n- bullet\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open markdown")
	play.assert_language(t, &p, "markdown")
	play.assert_highlight_active(t, &p)
	play.assert_markdown_pretty(t, &p, true)

	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil, "focused buffer")
	if focused == nil {
		return
	}

	// Park cursor off the heading so Pretty conceals markers (anti-conceal uses cursor line).
	play.keys(&p, "j")
	line0_start := buffer.offset_of_line(&focused.text, 0)
	testing.expect(t, line0_start >= 0, "line 0 should exist")
	line0, line_ok := buffer.text_slice(
		&focused.text,
		line0_start,
		buffer.line_end(&focused.text, line0_start),
		context.temp_allocator,
	)
	testing.expect(t, line_ok, "line 0 text should slice")
	testing.expect(t, strings.has_prefix(line0, "# "), "source heading should keep markers")

	paint := editor.markdown_pretty_paint_begin(&p.app.editor, focused, context.temp_allocator)
	defer editor.markdown_pretty_paint_end(&paint)
	display, spans, transformed := editor.markdown_pretty_paint_line_colored(
		paint,
		focused,
		0,
		line0,
		line0_start,
		context.temp_allocator,
	)
	testing.expect(t, transformed, "pretty should transform the heading line")
	testing.expect(t, !strings.has_prefix(display, "# "), "pretty should conceal heading markers")
	testing.expect(t, len(spans) > 0, "pretty display should keep theme spans")

	has_heading := false
	for span in spans {
		if span.token == "syntax.markup.heading.1" {
			has_heading = true
			testing.expect(t, span.start < span.end, "heading span should cover display bytes")
			break
		}
	}
	testing.expect(t, has_heading, "changed pretty tokens should use syntax.markup.heading.1")
}
