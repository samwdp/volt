package plays

import "core:testing"
import "libs:editor"

// Picker ranking: substring and word-start matches beat scattered subsequences; every term must
// match; non-ASCII queries work.
@(test)
play_picker_score_ranks_matches :: proc(t: ^testing.T) {
	exact, ok1 := editor.picker_score("libs/editor/lsp.odin", "lsp")
	scattered, ok2 := editor.picker_score("libs/list_strings_parser.odin", "lsp")
	testing.expect(t, ok1 && ok2, "both match")
	testing.expectf(t, exact > scattered, "substring %d should beat subsequence %d", exact, scattered)

	start, _ := editor.picker_score("workspace.save", "save")
	middle, _ := editor.picker_score("unsaved", "save")
	testing.expectf(t, start > middle, "word start %d should beat mid-word %d", start, middle)

	_, both := editor.picker_score("libs/editor/lsp.odin", "editor lsp")
	_, missing := editor.picker_score("libs/editor/lsp.odin", "editor zzz")
	testing.expect(t, both && !missing, "all terms must match")

	_, unicode := editor.picker_score("Ärger.txt", "ärg")
	testing.expect(t, unicode, "non-ASCII query matches")
}
