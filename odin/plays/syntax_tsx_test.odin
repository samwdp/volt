package plays

import "core:strings"
import "core:testing"
import "libs:play"

TSX_SOURCE :: "import { type PropsWithChildren } from 'react';\n\nexport default function Root({ children }: PropsWithChildren) {\n  return (\n    <html lang=\"en\">\n      <body>{children}</body>\n    </html>\n  );\n}\n"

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
