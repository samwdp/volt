package plays

import "core:testing"
import "libs:editor"

// Oil listing theme tokens follow Rust `oil_entry_theme_token` kinds.
@(test)
play_oil_theme_tokens_follow_entry_kind :: proc(t: ^testing.T) {
	testing.expect_value(t, editor.oil_entry_theme_token(".git", true), "oil.directory.git")
	testing.expect_value(t, editor.oil_entry_theme_token(".github", true), "oil.directory.github")
	testing.expect_value(t, editor.oil_entry_theme_token("node_modules", true), "oil.directory.node")
	testing.expect_value(t, editor.oil_entry_theme_token(".config", true), "oil.directory.config")
	testing.expect_value(t, editor.oil_entry_theme_token("src", true), "oil.directory")
	testing.expect_value(t, editor.oil_entry_theme_token("Cargo.toml", false), "oil.file.config")
	testing.expect_value(t, editor.oil_entry_theme_token("Program.cs", false), "oil.file.code")
	testing.expect_value(t, editor.oil_entry_theme_token("main.odin", false), "oil.file.code")
	testing.expect_value(t, editor.oil_entry_theme_token("logo.png", false), "oil.file.image")
	testing.expect_value(t, editor.oil_entry_theme_token("archive.zip", false), "oil.file.archive")
	testing.expect_value(t, editor.oil_entry_theme_token("readme.md", false), "oil.file.document")
	testing.expect_value(t, editor.oil_entry_theme_token("song.mp3", false), "oil.file.media")
	testing.expect_value(t, editor.oil_entry_theme_token("Cargo.lock", false), "oil.file.lock")
	testing.expect_value(t, editor.oil_entry_theme_token("notes.txt", false), "oil.file.document")
}
