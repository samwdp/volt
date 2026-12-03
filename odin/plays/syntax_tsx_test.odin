package plays

import "core:strings"
import "core:testing"
import "libs:play"

TSX_SOURCE :: "import { type PropsWithChildren } from 'react';\n\nexport default function Root({ children }: PropsWithChildren) {\n  return (\n    <html lang=\"en\">\n      <body>{children}</body>\n    </html>\n  );\n}\n"

// Long JSX prop lists used to flip between tag.attribute and property colors mid-list when
// equal-width spans from ecma `@variable.member` and jsx `@tag.attribute` were ordered by an
// unstable sort (see highlight span pattern_index tie-break).
TSX_MANY_ATTRS :: "export function List(props: any) {\n  return (\n    <DeviceListSection\n      devices={selectedDevices}\n      customerId={selectedCustomer?.id}\n      pinned={true}\n      label=\"Pinned\"\n      actionLabel=\"Clear all\"\n      onAction={onClearAllPinned}\n      showHistoryDeviceIdsSet={showHistoryDeviceIdsSet}\n      latestStatusMap={latestStatusMap}\n      latestAddressMap={latestAddressMap}\n      deviceTypeHardwareMap={deviceTypeHardwareMap}\n      deviceLevelMap={deviceLevelMap}\n    />\n  );\n}\n"

@(test)
play_highlight_tsx_file :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight.tsx", TSX_SOURCE)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the tsx fixture")
	play.assert_language(t, &p, "tsx")
	play.assert_highlight_active(t, &p)
	play.assert_token_at(t, &p, strings.index(TSX_SOURCE, "import"), "syntax.keyword")
	play.assert_token_at(t, &p, strings.index(TSX_SOURCE, "html"), "syntax.tag")
	play.assert_token_at(t, &p, strings.index(TSX_SOURCE, "lang"), "syntax.tag.attribute")
	play.assert_token_at(t, &p, strings.index(TSX_SOURCE, "\"en\""), "syntax.string")
	play.assert_theme_resolves(t, &p)
}

@(test)
play_highlight_tsx_many_attributes :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("highlight_many_attrs.tsx", TSX_MANY_ATTRS)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, path), "Play should open the tsx many-attrs fixture")
	play.assert_language(t, &p, "tsx")
	play.assert_highlight_active(t, &p)
	attrs := [?]string {
		"devices",
		"customerId",
		"pinned",
		"label",
		"actionLabel",
		"onAction",
		"showHistoryDeviceIdsSet",
		"latestStatusMap",
		"latestAddressMap",
		"deviceTypeHardwareMap",
		"deviceLevelMap",
	}
	for name in attrs {
		play.assert_token_at(t, &p, strings.index(TSX_MANY_ATTRS, name), "syntax.tag.attribute")
	}
}
