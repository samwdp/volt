package markdown

import "core:strings"
import "core:testing"
import "user:sdk"

@(test)
config_from_sdk_clones_icons :: proc(t: ^testing.T) {
	icons := [?]sdk.Markdown_Pretty_Icon {
		{"list_marker_dot", sdk.MD_FORMAT_LIST_NUMBERED},
		{"list_marker_minus", sdk.MD_FORMAT_LIST_BULLETED},
	}
	cfg := config_from_sdk(sdk.make_markdown_pretty_config(true, icons[:]))
	defer destroy_config(&cfg)

	testing.expect(t, cfg.enabled)
	testing.expect_value(t, cfg.icons["list_marker_dot"], sdk.MD_FORMAT_LIST_NUMBERED)
	testing.expect_value(t, cfg.icons["list_marker_minus"], sdk.MD_FORMAT_LIST_BULLETED)

	plan := plan_text("1. first\n- bullet\n", cfg)
	defer destroy_plan(&plan)
	out := display_line(plan, 0, "1. first", false)
	testing.expect(t, strings.contains(out, "1"))
	testing.expect(t, strings.contains(out, sdk.MD_FORMAT_LIST_NUMBERED))
	testing.expect(t, !strings.contains(out, "1."))
}

@(test)
default_config_has_no_script_style :: proc(t: ^testing.T) {
	cfg := default_config()
	defer destroy_config(&cfg)
	testing.expect(t, cfg.enabled)
	testing.expect_value(t, len(cfg.icons), 0)
}
