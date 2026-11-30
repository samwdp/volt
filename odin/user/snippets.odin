package user

import "core:c"
import "user:sdk"

// The `snippets` Builtin Plugin: Snippet Definitions plus Snippet Mode navigation. Accepting a
// Snippet from Insert enters Snippet Mode, where Tab / Shift+Tab walk the Insert Points and
// Escape leaves it.

@(export)
volt_user_snippets :: proc "c" (count: ^c.size_t) -> [^]sdk.Snippet {
	count^ = len(snippet_definitions)
	return raw_data(snippet_definitions[:])
}

// Snippet Definitions compiled into the User Library (none by default). The editor's `.vsnip`
// files live in `odin/snippets/<language>/` and your state dir's `snippets/`; they are read at
// run time and can read the syntax tree (libs/editor/snippet_files.odin).
@(private)
snippet_definitions: [0]sdk.Snippet

@(private)
snippet_specs := [?]Command_Spec {
	{"snippet.accept", "Accept the offered Snippet and enter Snippet Mode", "snippet_accept"},
	{"snippet.next", "Move to the next Insert Point in Snippet Mode", "snippet_next"},
	{"snippet.previous", "Move to the previous Insert Point in Snippet Mode", "snippet_previous"},
	{"snippet.cancel", "Leave Snippet Mode and return to Insert", "snippet_cancel"},
}

@(private)
snippet_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+y", command = "snippet.accept", scope = .Workspace, vim_mode = .Insert},
	{chord = "tab", command = "snippet.next", scope = .Snippet, vim_mode = .Insert},
	{chord = "shift+tab", command = "snippet.previous", scope = .Snippet, vim_mode = .Insert},
	{chord = "escape", command = "snippet.cancel", scope = .Snippet, vim_mode = .Insert},
}

@(private)
snippet_actions: [len(snippet_specs)]sdk.Action

@(private)
snippet_commands: [len(snippet_specs)]sdk.Command

@(private)
build_snippets_package :: proc "contextless" () -> sdk.Package {
	fill_commands(snippet_specs[:], snippet_commands[:], snippet_actions[:])
	return sdk.make_package(
		"snippets",
		"Builtin: Snippet Definitions and Snippet Mode navigation",
		true,
		snippet_commands[:],
		snippet_key_bindings[:],
	)
}
