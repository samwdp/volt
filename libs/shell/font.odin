package shell

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:settings"

// Resolves a font request (family name or path) to a filesystem path.
// Mirrors Rust `editor_render::find_font_by_name` for the common Windows paths.
resolve_font_path :: proc(request: string, allocator := context.allocator) -> string {
	if override, ok := os.lookup_env("VOLT_FONT_FILE", allocator); ok && override != "" {
		if os.exists(override) {
			return override
		}
		delete(override, allocator)
	}
	trimmed := strings.trim_space(request)
	if trimmed == "" {
		return find_fallback_font(allocator)
	}
	if os.exists(trimmed) {
		return strings.clone(trimmed, allocator)
	}
	// Absolute/relative file path request.
	if strings.contains_rune(trimmed, '/') || strings.contains_rune(trimmed, '\\') || has_font_extension(trimmed) {
		if exe_dir, err := os.get_executable_directory(allocator); err == nil {
			defer delete(exe_dir, allocator)
			cand, _ := filepath.join({exe_dir, trimmed}, allocator)
			if os.exists(cand) {
				return cand
			}
			delete(cand, allocator)
		}
		assets := settings.fonts_dir(allocator)
		defer delete(assets, allocator)
		cand, _ := filepath.join({assets, trimmed}, allocator)
		if os.exists(cand) {
			return cand
		}
		delete(cand, allocator)
	}

	norm := normalize_font_name(trimmed, allocator)
	defer delete(norm, allocator)
	if strings.contains(norm, "berkeleymono") {
		if path := preferred_berkeley_mono(allocator); path != "" {
			return path
		}
	}
	roots := font_search_roots(allocator)
	defer free_font_roots(roots, allocator)
	for root in roots {
		filename := strings.concatenate({norm, ".ttf"}, allocator)
		cand, _ := filepath.join({root, filename}, allocator)
		delete(filename, allocator)
		if os.exists(cand) {
			return cand
		}
		delete(cand, allocator)
	}
	return find_fallback_font(allocator)
}

// Like `resolve_font_path` for the emoji fallback, but returns "" instead of a monospace
// fallback when the font is missing (the caller then skips the emoji chain).
resolve_emoji_font_path :: proc(request: string, allocator := context.allocator) -> string {
	trimmed := strings.trim_space(request)
	if trimmed == "" {
		return ""
	}
	if os.exists(trimmed) {
		return strings.clone(trimmed, allocator)
	}
	norm := normalize_font_name(trimmed, allocator)
	defer delete(norm, allocator)
	// Windows ships "Segoe UI Emoji" as seguiemj.ttf.
	file := "seguiemj" if norm == "segoeuiemoji" else norm
	roots := font_search_roots(allocator)
	defer free_font_roots(roots, allocator)
	for root in roots {
		filename := strings.concatenate({file, ".ttf"}, allocator)
		cand, _ := filepath.join({root, filename}, allocator)
		delete(filename, allocator)
		if os.exists(cand) {
			return cand
		}
		delete(cand, allocator)
	}
	return ""
}

@(private)
has_font_extension :: proc(path: string) -> bool {
	lower := strings.to_lower(path, context.temp_allocator)
	return strings.has_suffix(lower, ".ttf") ||
		strings.has_suffix(lower, ".otf") ||
		strings.has_suffix(lower, ".ttc")
}

@(private)
BERKELEY_CANDIDATES :: [?]string {
	"LigaBerkeleyMono-Regular.ttf",
	"LigaBerkeleyMono-Regular.otf",
	"BerkeleyMono-Regular.ttf",
	"Berkeley Mono Regular.ttf",
	"Berkeley Mono Variable.ttf",
}

@(private)
FALLBACK_FONTS :: [?]string {
	"CascadiaMono.ttf",
	"CascadiaCode.ttf",
	"consola.ttf",
	"Consolas.ttf",
	"Menlo.ttc",
	"SFNSMono.ttf",
	"DejaVuSansMono.ttf",
	"LiberationMono-Regular.ttf",
	"NotoSansMono-Regular.ttf",
}

@(private)
preferred_berkeley_mono :: proc(allocator := context.allocator) -> string {
	roots := font_search_roots(allocator)
	defer free_font_roots(roots, allocator)
	for root in roots {
		for name in BERKELEY_CANDIDATES {
			cand, _ := filepath.join({root, name}, allocator)
			if os.exists(cand) {
				return cand
			}
			delete(cand, allocator)
		}
	}
	return ""
}

@(private)
find_fallback_font :: proc(allocator := context.allocator) -> string {
	if path := preferred_berkeley_mono(allocator); path != "" {
		return path
	}
	roots := font_search_roots(allocator)
	defer free_font_roots(roots, allocator)
	for root in roots {
		for name in FALLBACK_FONTS {
			cand, _ := filepath.join({root, name}, allocator)
			if os.exists(cand) {
				return cand
			}
			delete(cand, allocator)
		}
	}
	return ""
}

@(private)
font_search_roots :: proc(allocator := context.allocator) -> []string {
	roots := make([dynamic]string, allocator)
	when ODIN_OS == .Windows {
		append(&roots, strings.clone(`C:\Windows\Fonts`, allocator))
		if local, ok := os.lookup_env("LOCALAPPDATA", allocator); ok && local != "" {
			joined, _ := filepath.join({local, "Microsoft", "Windows", "Fonts"}, allocator)
			delete(local, allocator)
			append(&roots, joined)
		}
	} else when ODIN_OS == .Darwin {
		append(&roots, strings.clone("/System/Library/Fonts", allocator))
		append(&roots, strings.clone("/Library/Fonts", allocator))
		if home, ok := os.lookup_env("HOME", context.temp_allocator); ok && home != "" {
			joined, _ := filepath.join({home, "Library", "Fonts"}, allocator)
			append(&roots, joined)
		}
	} else {
		append(&roots, strings.clone("/usr/share/fonts", allocator))
		append(&roots, strings.clone("/usr/local/share/fonts", allocator))
		if home, ok := os.lookup_env("HOME", context.temp_allocator); ok && home != "" {
			joined, _ := filepath.join({home, ".local", "share", "fonts"}, allocator)
			append(&roots, joined)
		}
	}
	if assets := settings.fonts_dir(allocator); assets != "" {
		append(&roots, assets)
	}
	return roots[:]
}

@(private)
free_font_roots :: proc(roots: []string, allocator := context.allocator) {
	for root in roots {
		delete(root, allocator)
	}
	delete(roots, allocator)
}

// Sibling face path for Bold / Italic / BoldItalic (Rust `styled_font_candidates`).
// Empty when no candidate exists beside the Regular file.
styled_font_path :: proc(regular_path: string, style: Text_Style, allocator := context.allocator) -> string {
	if style == {} || regular_path == "" {
		return ""
	}
	dir := filepath.dir(regular_path)
	stem := filepath.stem(regular_path)
	ext := filepath.ext(regular_path)
	if strings.has_prefix(ext, ".") {
		ext = ext[1:]
	}
	suffix := ""
	switch {
	case .Bold in style && .Italic in style:
		suffix = "BoldItalic"
	case .Bold in style:
		suffix = "Bold"
	case .Italic in style:
		suffix = "Italic"
	case:
		return ""
	}
	stems := make([dynamic]string, context.temp_allocator)
	regular_suffixes := [?]string{"-Regular", " Regular", "_Regular"}
	matched_regular := false
	for reg in regular_suffixes {
		if strings.has_suffix(stem, reg) {
			base := stem[:len(stem) - len(reg)]
			append(&stems, fmt.tprintf("%s-%s", base, suffix))
			append(&stems, fmt.tprintf("%s %s", base, suffix))
			append(&stems, fmt.tprintf("%s_%s", base, suffix))
			matched_regular = true
		}
	}
	if .Bold in style && .Italic in style {
		italic_suffixes := [?]string{"-Italic", " Italic", "_Italic"}
		for it in italic_suffixes {
			if strings.has_suffix(stem, it) {
				base := stem[:len(stem) - len(it)]
				append(&stems, fmt.tprintf("%s-BoldItalic", base))
				append(&stems, fmt.tprintf("%s BoldItalic", base))
				append(&stems, fmt.tprintf("%s_BoldItalic", base))
			}
		}
	}
	// Stem-Bold next to Stem.ttf when the file has no Regular suffix.
	if !matched_regular {
		append(&stems, fmt.tprintf("%s-%s", stem, suffix))
		append(&stems, fmt.tprintf("%s %s", stem, suffix))
		append(&stems, fmt.tprintf("%s_%s", stem, suffix))
	}
	for cand_stem in stems {
		name := cand_stem if ext == "" else fmt.tprintf("%s.%s", cand_stem, ext)
		cand, _ := filepath.join({dir, name}, allocator)
		if os.exists(cand) {
			return cand
		}
		delete(cand, allocator)
	}
	return ""
}

@(private)
normalize_font_name :: proc(name: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for r in name {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			if r >= 'A' && r <= 'Z' {
				strings.write_rune(&b, r + 32)
			} else {
				strings.write_rune(&b, r)
			}
		}
	}
	return strings.to_string(b)
}
