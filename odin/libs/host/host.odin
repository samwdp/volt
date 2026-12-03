// Package host loads the User Library over its versioned C ABI (ADR 0011) and turns its
// Plugin packages into a registry of commands, hooks and keybindings.
package host

import "core:c"
import "core:dynlib"
import "core:fmt"
import "user:sdk"

User_Library :: struct {
	handle:      dynlib.Library,
	abi_version: u32,
	// Owned by the User Library; valid until `unload`.
	packages:    []sdk.Package,
	// Statusline layout and theme colours; same lifetime as packages.
	chrome:      sdk.Chrome,
	// Optional exports: empty / zero when the library does not export them.
	languages:   []sdk.Language,
	themes:      []sdk.Theme,
	snippets:    []sdk.Snippet,
	markdown_pretty: sdk.Markdown_Pretty_Config,
	has_markdown_pretty: bool,
}

Library_Not_Found :: struct {
	path: string,
}

Missing_Symbol :: struct {
	symbol: string,
}

Abi_Mismatch :: struct {
	expected: u32,
	found:    u32,
}

Load_Error :: union {
	Library_Not_Found,
	Missing_Symbol,
	Abi_Mismatch,
}

// Loads the User Library at `path`. The ABI version is checked before anything else is read:
// on any error the library is unloaded and nothing from it is used.
load :: proc(path: string) -> (lib: User_Library, err: Load_Error) {
	handle, loaded := dynlib.load_library(path)
	if !loaded {
		return {}, Library_Not_Found{path}
	}

	version_ptr, has_version := dynlib.symbol_address(handle, sdk.ABI_VERSION_SYMBOL)
	if !has_version {
		dynlib.unload_library(handle)
		return {}, Missing_Symbol{sdk.ABI_VERSION_SYMBOL}
	}
	found := (sdk.Abi_Version_Proc)(version_ptr)()
	if found != sdk.ABI_VERSION {
		dynlib.unload_library(handle)
		return {}, Abi_Mismatch{expected = sdk.ABI_VERSION, found = found}
	}

	packages_ptr, has_packages := dynlib.symbol_address(handle, sdk.PACKAGES_SYMBOL)
	if !has_packages {
		dynlib.unload_library(handle)
		return {}, Missing_Symbol{sdk.PACKAGES_SYMBOL}
	}
	chrome_ptr, has_chrome := dynlib.symbol_address(handle, sdk.CHROME_SYMBOL)
	if !has_chrome {
		dynlib.unload_library(handle)
		return {}, Missing_Symbol{sdk.CHROME_SYMBOL}
	}

	count: c.size_t
	packages := (sdk.Packages_Proc)(packages_ptr)(&count)
	chrome := (sdk.Chrome_Proc)(chrome_ptr)()

	lib = {
		handle      = handle,
		abi_version = found,
		packages    = packages[:count],
		chrome      = chrome^,
	}
	if address, has := dynlib.symbol_address(handle, sdk.LANGUAGES_SYMBOL); has {
		languages := (sdk.Languages_Proc)(address)(&count)
		lib.languages = languages[:count]
	}
	if address, has := dynlib.symbol_address(handle, sdk.THEMES_SYMBOL); has {
		themes := (sdk.Themes_Proc)(address)(&count)
		lib.themes = themes[:count]
	}
	if address, has := dynlib.symbol_address(handle, sdk.SNIPPETS_SYMBOL); has {
		snippets := (sdk.Snippets_Proc)(address)(&count)
		lib.snippets = snippets[:count]
	}
	if address, has := dynlib.symbol_address(handle, sdk.MARKDOWN_PRETTY_SYMBOL); has {
		pretty := (sdk.Markdown_Pretty_Proc)(address)()
		if pretty != nil {
			lib.markdown_pretty = pretty^
			lib.has_markdown_pretty = true
		}
	}
	return lib, nil
}

unload :: proc(lib: ^User_Library) {
	if lib.handle != nil {
		dynlib.unload_library(lib.handle)
	}
	lib^ = {}
}

load_error_message :: proc(err: Load_Error, allocator := context.allocator) -> string {
	switch e in err {
	case Library_Not_Found:
		return fmt.aprintf("User Library not found or not loadable: %s", e.path, allocator = allocator)
	case Missing_Symbol:
		return fmt.aprintf("User Library is missing required export `%s`", e.symbol, allocator = allocator)
	case Abi_Mismatch:
		return fmt.aprintf(
			"User Library ABI version mismatch: host expects %d, library reports %d; rebuild the User Library",
			e.expected,
			e.found,
			allocator = allocator,
		)
	}
	return ""
}

// Looks up a theme colour (0xRRGGBBAA) exported by the User Library chrome.
theme_color :: proc(lib: ^User_Library, name: string) -> (rgba: u32, ok: bool) {
	for token in sdk.chrome_theme_tokens(lib.chrome) {
		if string(token.name) == name {
			return token.rgba, true
		}
	}
	return 0, false
}
