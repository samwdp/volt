package shell

import "core:os"
import "core:testing"

@(test)
styled_font_path_finds_berkeley_bold :: proc(t: ^testing.T) {
	regular := `C:\Windows\Fonts\LigaBerkeleyMono-Regular.ttf`
	if !os.exists(regular) {
		testing.expect(t, true, "skip: LigaBerkeleyMono-Regular not installed")
		return
	}
	bold := styled_font_path(regular, {.Bold})
	defer if bold != "" {
		delete(bold)
	}
	testing.expect(t, bold != "", "expected Bold sibling beside Regular")
	testing.expect(t, os.exists(bold), "Bold path should exist")
	testing.expect(t, strings_has_suffix_fold(bold, "LigaBerkeleyMono-Bold.ttf") || strings_contains(bold, "Bold"))
}

@(private)
strings_has_suffix_fold :: proc(s, suffix: string) -> bool {
	if len(s) < len(suffix) {
		return false
	}
	return s[len(s) - len(suffix):] == suffix
}

@(private)
strings_contains :: proc(s, needle: string) -> bool {
	for i in 0 ..= len(s) - len(needle) {
		if s[i:i + len(needle)] == needle {
			return true
		}
	}
	return false
}
