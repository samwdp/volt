package sdk

import "core:c"

// Snippet Definitions exported by the User Library. An optional export: a library without it
// offers no Snippets. Adding it does not change any existing layout, so ABI_VERSION is unchanged.
SNIPPETS_SYMBOL :: "volt_user_snippets"

// Returns the Snippet Definition list and writes its length to `count`. Memory is owned by the
// User Library.
Snippets_Proc :: #type proc "c" (count: ^c.size_t) -> [^]Snippet

// One Snippet Definition: `body` is the expansion text with numbered Insert Points (`$0`, `$1`, …).
// `language` is a language id the focused Buffer must be bound to; empty offers it in any Buffer.
Snippet :: struct {
	name:     cstring,
	trigger:  cstring,
	language: cstring,
	body:     cstring,
}
