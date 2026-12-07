// Package settings loads Odin-tree config that lives next to the runnable build.
// Paths resolve under the Odin root (the directory that contains `config/`, `themes/`, `assets/`).
// `[options]` mirrors Rust `user/themes/global.toml`; `[langs.*]` gives per-language indentation.
package settings

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "libs:toml"

// Windows compositor backdrop from `window.transparency`.
Transparency :: enum {
	None,
	Blur,
	Acrylic,
	Mica,
	Mica_Tabbed,
}

// Subset of `global.toml` [options] the Odin shell can apply.
// `[langs.<id>]`: indentation and save behaviour per language id (the syntax language id).
Lang_Options :: struct {
	// Owned.
	id:             string,
	indent:         int,
	use_tabs:       bool,
	format_on_save: bool,
}

// One ACP agent from `[[acp.clients]]` (owned). `command` in the file maps to `program`.
// `protocol_version`: 0 = auto (prefer 2, fall back to 1), 1 = pin v1, 2 = pin v2.
Acp_Client_Config :: struct {
	id:               string,
	label:            string,
	program:          string,
	args:             [dynamic]string,
	logo:             string,
	protocol_version: int,
}

Options :: struct {
	langs:                 [dynamic]Lang_Options,
	scrolloff:             int,
	font:                  string,
	font_size:             int,
	emoji_font:            string,
	emoji_font_size:       int,
	line_height:           f32,
	cursor_roundness:      int,
	corner_radius:         int,
	acp_chat_rounded:      bool,
	relative_line_numbers: bool,
	window_transparency:   Transparency,
	window_opacity:        f32,
	window_blur:           f32,
	theme_id:              string,
	// ConPTY shell for the terminal plugin (Windows: nu, matching Rust user/terminal).
	terminal_program:      string,
	terminal_args:         [dynamic]string,
	// `[[acp.clients]]` catalog for acp.pick-client (owned; empty = editor built-in defaults).
	acp_clients:           [dynamic]Acp_Client_Config,
	// `[workspace] roots` (owned; empty: P:\, W:\ and the home directory) and `depth`.
	project_roots:         [dynamic]string,
	project_depth:         int,
	// `[oil]`: listings show dot entries, start sorted by `oil_sort` ("name", "name-desc",
	// "recent"), and deletes go to the Recycle Bin (default on).
	oil_show_hidden:       bool,
	oil_sort:              string,
	oil_trash:             bool,
	// `[ui]`: shell polish. Ligatures prefer OpenType liga when the font embeds them;
	// show_fps draws a corner overlay; golden_ratio_panes sizes the focused of two panes.
	ligatures:             bool,
	show_fps:              bool,
	golden_ratio_panes:    bool,
	loaded_from:           string,
	// Problems found in the config file, one line each (owned); shown at startup.
	warnings:              [dynamic]string,
}

DEFAULT_OPTIONS :: Options {
	scrolloff = 5,
	oil_sort = "name",
	oil_trash = true,
	font = "Liga Berkeley Mono",
	font_size = 20,
	emoji_font = "Segoe UI Emoji",
	emoji_font_size = 18,
	line_height = 1.0,
	cursor_roundness = 3,
	corner_radius = 6,
	acp_chat_rounded = true,
	relative_line_numbers = true,
	window_transparency = .Mica_Tabbed,
	window_opacity = 0.1,
	window_blur = 1.0,
	theme_id = "gruvbox-dark",
	// Overridden at load when empty: Windows prefers nu; Unix uses $SHELL else /bin/sh.
	terminal_program = "",
	ligatures = true,
	show_fps = false,
	golden_ratio_panes = true,
}

// Finds the Odin root: the directory containing config/global.toml (or, from older trees,
// themes/global.toml, so the leftover can be reported).
odin_root :: proc(allocator := context.allocator) -> string {
	dir, err := os.get_executable_directory(allocator)
	if err != nil {
		return ""
	}
	cur, clean_err := filepath.clean(dir, allocator)
	delete(dir, allocator)
	if clean_err != nil {
		return ""
	}
	for _ in 0 ..< 6 {
		config_parts := [?]string{cur, "config", "global.toml"}
		themes_parts := [?]string{cur, "themes", "global.toml"}
		for parts in ([][]string{config_parts[:], themes_parts[:]}) {
			candidate, join_err := filepath.join(parts, allocator)
			if join_err != nil {
				continue
			}
			exists := os.exists(candidate)
			delete(candidate, allocator)
			if exists {
				return cur
			}
		}
		parent := parent_dir(cur, allocator)
		delete(cur, allocator)
		if parent == "" {
			return ""
		}
		cur = parent
	}
	delete(cur, allocator)
	return ""
}

// Absolute path under the Odin root. Caller owns the result.
path_under_root :: proc(parts: []string, allocator := context.allocator) -> string {
	root := odin_root(context.temp_allocator)
	if root == "" {
		joined, _ := filepath.join(parts, allocator)
		return joined
	}
	pieces := make([]string, 1 + len(parts), context.temp_allocator)
	pieces[0] = root
	for i in 0 ..< len(parts) {
		pieces[1 + i] = parts[i]
	}
	joined, _ := filepath.join(pieces, allocator)
	return joined
}

// The one settings file: config/global.toml. (Earlier trees also had themes/global.toml and read
// it first, so edits to config/global.toml were silently ignored; load warns if it is still there.)
config_path :: proc(allocator := context.allocator) -> string {
	return path_under_root({"config", "global.toml"}, allocator)
}

// A leftover themes/global.toml, which is no longer read. Empty when there is none.
@(private)
stale_config_path :: proc(allocator := context.allocator) -> string {
	themes := path_under_root({"themes", "global.toml"}, allocator)
	if len(themes) > 0 && os.exists(themes) {
		return themes
	}
	delete(themes, allocator)
	return ""
}

theme_path :: proc(id: string, allocator := context.allocator) -> string {
	return path_under_root({"themes", strings.concatenate({id, ".toml"}, context.temp_allocator)}, allocator)
}

assets_dir :: proc(allocator := context.allocator) -> string {
	return path_under_root({"assets"}, allocator)
}

fonts_dir :: proc(allocator := context.allocator) -> string {
	return path_under_root({"assets", "font"}, allocator)
}

grammars_dir :: proc(allocator := context.allocator) -> string {
	if override, found := os.lookup_env("VOLT_GRAMMAR_DIR", allocator); found && override != "" {
		return override
	}
	return path_under_volt({"grammars"}, allocator)
}

// Per-user Volt data root (Rust editor_path::volt_data_dir).
// Windows: %LOCALAPPDATA%\volt. Unix: $XDG_STATE_HOME/volt or ~/.local/state/volt.
volt_data_dir :: proc(allocator := context.allocator) -> string {
	when ODIN_OS == .Windows {
		appdata, found := os.lookup_env("LOCALAPPDATA", context.temp_allocator)
		if !found || appdata == "" {
			return strings.clone("", allocator)
		}
		joined, _ := filepath.join({appdata, "volt"}, allocator)
		return joined
	} else {
		if xdg, found := os.lookup_env("XDG_STATE_HOME", context.temp_allocator); found && xdg != "" {
			joined, _ := filepath.join({xdg, "volt"}, allocator)
			return joined
		}
		home, found := os.lookup_env("HOME", context.temp_allocator)
		if !found || home == "" {
			return strings.clone("", allocator)
		}
		joined, _ := filepath.join({home, ".local", "state", "volt"}, allocator)
		return joined
	}
}

// Per-user state (saved theme, project cache): `VOLT_STATE_DIR` when set (Plays isolate their
// state with it), else %LOCALAPPDATA%\volt. Empty when neither is known.
volt_state_dir :: proc(allocator := context.allocator) -> string {
	if dir, found := os.lookup_env("VOLT_STATE_DIR", context.temp_allocator); found && dir != "" {
		return strings.clone(dir, allocator)
	}
	return volt_data_dir(allocator)
}

// Ids of the themes in `themes/` (every `*.toml` except `global.toml`), sorted.
theme_ids :: proc(allocator := context.allocator) -> []string {
	ids := make([dynamic]string, allocator)
	dir := path_under_root({"themes"}, context.temp_allocator)
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {
		return ids[:]
	}
	for info in infos {
		if info.type != .Regular || !strings.has_suffix(info.name, ".toml") || info.name == "global.toml" {
			continue
		}
		append(&ids, strings.clone(strings.trim_suffix(info.name, ".toml"), allocator))
	}
	slice.sort(ids[:])
	return ids[:]
}

@(private)
path_under_volt :: proc(parts: []string, allocator := context.allocator) -> string {
	root := volt_data_dir(context.temp_allocator)
	if root == "" {
		return strings.clone("", allocator)
	}
	pieces := make([]string, 1 + len(parts), context.temp_allocator)
	pieces[0] = root
	for i in 0 ..< len(parts) {
		pieces[1 + i] = parts[i]
	}
	joined, _ := filepath.join(pieces, allocator)
	return joined
}

// Extra shim dir some installs use (%LOCALAPPDATA%\volt\bin).
volt_bin_dir :: proc(allocator := context.allocator) -> string {
	return path_under_volt({"bin"}, allocator)
}

// Rust tool-install Language Server shims: %LOCALAPPDATA%\volt\lsp\bin.
volt_lsp_bin_dir :: proc(allocator := context.allocator) -> string {
	return path_under_volt({"lsp", "bin"}, allocator)
}

// Rust tool-install package root: %LOCALAPPDATA%\volt\lsp\packages\<id>.
volt_lsp_package_dir :: proc(server_id: string, allocator := context.allocator) -> string {
	return path_under_volt({"lsp", "packages", server_id}, allocator)
}

// Rust tool-install Debug Adapter shims: %LOCALAPPDATA%\volt\dap\bin.
volt_dap_bin_dir :: proc(allocator := context.allocator) -> string {
	return path_under_volt({"dap", "bin"}, allocator)
}

// Rust tool-install Debug Adapter package root: %LOCALAPPDATA%\volt\dap\packages\<id>.
volt_dap_package_dir :: proc(adapter_id: string, allocator := context.allocator) -> string {
	return path_under_volt({"dap", "packages", adapter_id}, allocator)
}

parse_transparency :: proc(value: string) -> (Transparency, bool) {
	switch strings.to_lower(strings.trim_space(value), context.temp_allocator) {
	case "none", "off", "opaque":
		return .None, true
	case "blur":
		return .Blur, true
	case "acrylic":
		return .Acrylic, true
	case "mica":
		return .Mica, true
	case "mica-tabbed", "tabbed", "mica_tabbed":
		return .Mica_Tabbed, true
	}
	return .None, false
}

transparency_name :: proc(t: Transparency) -> string {
	switch t {
	case .None:
		return "none"
	case .Blur:
		return "blur"
	case .Acrylic:
		return "acrylic"
	case .Mica:
		return "mica"
	case .Mica_Tabbed:
		return "mica-tabbed"
	}
	return "none"
}

// Reads global.toml when present. Missing file returns defaults. The file is real TOML; every
// problem (a syntax error, an unknown key, a value of the wrong type or out of range) becomes one
// line in `warnings` naming the line and key, instead of being ignored. The rest still applies;
// after a syntax error nothing from the file does.
load :: proc(allocator := context.allocator) -> Options {
	opts := DEFAULT_OPTIONS
	opts.font = strings.clone(DEFAULT_OPTIONS.font, allocator)
	opts.emoji_font = strings.clone(DEFAULT_OPTIONS.emoji_font, allocator)
	opts.theme_id = strings.clone(DEFAULT_OPTIONS.theme_id, allocator)
	opts.terminal_program = strings.clone(DEFAULT_OPTIONS.terminal_program, allocator)
	opts.langs.allocator = allocator
	opts.terminal_args.allocator = allocator
	opts.acp_clients.allocator = allocator
	opts.project_roots.allocator = allocator
	opts.warnings.allocator = allocator
	if stale := stale_config_path(context.temp_allocator); len(stale) > 0 {
		warn(&opts, "%s is no longer read; settings come from config/global.toml (delete it after moving any changes)", stale)
	}
	path := config_path(allocator)
	defer delete(path)
	if len(path) == 0 || !os.exists(path) {
		apply_platform_terminal_default(&opts, allocator)
		return opts
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		warn(&opts, "%s: cannot read the file", path)
		apply_platform_terminal_default(&opts, allocator)
		return opts
	}
	opts.loaded_from = strings.clone(path, allocator)
	apply_toml(&opts, string(data), allocator)
	apply_platform_terminal_default(&opts, allocator)
	return opts
}

// Windows keeps config `nu`. Elsewhere, empty or Windows-only `nu` falls back to $SHELL /bin/sh.
@(private)
apply_platform_terminal_default :: proc(opts: ^Options, allocator := context.allocator) {
	when ODIN_OS == .Windows {
		if opts.terminal_program == "" {
			delete(opts.terminal_program)
			opts.terminal_program = strings.clone("nu", allocator)
		}
	} else {
		if opts.terminal_program == "" || opts.terminal_program == "nu" {
			delete(opts.terminal_program)
			if shell, ok := os.lookup_env("SHELL", context.temp_allocator); ok && shell != "" {
				opts.terminal_program = strings.clone(shell, allocator)
			} else {
				opts.terminal_program = strings.clone("/bin/sh", allocator)
			}
		}
	}
}

// Applies config text to `opts` (exposed for tests).
apply_toml :: proc(opts: ^Options, text: string, allocator := context.allocator) {
	root, parse_err := toml.parse(text, context.temp_allocator)
	if e, failed := parse_err.?; failed {
		warn(opts, "line %d, column %d: %s", e.line, e.column, e.message)
		return
	}
	for key, i in root.keys {
		value := root.values[key]
		line := root.key_lines[i]
		table, is_table := value.(^toml.Table)
		switch key {
		case "options":
			if !is_table {
				warn(opts, "line %d: [options] should be a table", line)
				continue
			}
			apply_options(opts, table, allocator)
		case "terminal":
			if !is_table {
				warn(opts, "line %d: [terminal] should be a table", line)
				continue
			}
			apply_terminal(opts, table, allocator)
		case "workspace":
			if !is_table {
				warn(opts, "line %d: [workspace] should be a table", line)
				continue
			}
			apply_workspace(opts, table, allocator)
		case "oil":
			if !is_table {
				warn(opts, "line %d: [oil] should be a table", line)
				continue
			}
			apply_oil(opts, table)
		case "ui":
			if !is_table {
				warn(opts, "line %d: [ui] should be a table", line)
				continue
			}
			apply_ui(opts, table)
		case "acp":
			if !is_table {
				warn(opts, "line %d: [acp] should be a table", line)
				continue
			}
			apply_acp(opts, table, allocator)
		case "langs":
			if !is_table {
				warn(opts, "line %d: [langs] should be a table of languages", line)
				continue
			}
			for id, j in table.keys {
				lang, ok := table.values[id].(^toml.Table)
				if !ok {
					warn(opts, "line %d: langs.%s should be a table", table.key_lines[j], id)
					continue
				}
				apply_lang(opts, id, lang, allocator)
			}
		case:
			warn(opts, "line %d: unknown section %q (known: options, terminal, workspace, oil, ui, acp, langs)", line, key)
		}
	}
}

@(private)
apply_options :: proc(opts: ^Options, t: ^toml.Table, allocator := context.allocator) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "scrolloff":
			opts.scrolloff = int_in(opts, line, key, v, opts.scrolloff, 0, 999)
		case "font":
			set_string(opts, line, key, v, &opts.font, allocator)
		case "font_size":
			opts.font_size = int_in(opts, line, key, v, opts.font_size, 4, 200)
		case "emoji_font":
			set_string(opts, line, key, v, &opts.emoji_font, allocator)
		case "emoji_font_size":
			opts.emoji_font_size = int_in(opts, line, key, v, opts.emoji_font_size, 4, 200)
		case "line_height":
			opts.line_height = f32(float_in(opts, line, key, v, f64(opts.line_height), 0.5, 3))
		case "cursor_roundness":
			opts.cursor_roundness = int_in(opts, line, key, v, opts.cursor_roundness, 0, 32)
		case "corner_radius":
			opts.corner_radius = int_in(opts, line, key, v, opts.corner_radius, 0, 64)
		case "acp.chat.rounded":
			opts.acp_chat_rounded = bool_of(opts, line, key, v, opts.acp_chat_rounded)
		case "ui.line-number.relative":
			opts.relative_line_numbers = bool_of(opts, line, key, v, opts.relative_line_numbers)
		case "window.transparency":
			name, ok := v.(string)
			if !ok {
				type_warning(opts, line, key, "a string", v)
				continue
			}
			if tr, known := parse_transparency(name); known {
				opts.window_transparency = tr
			} else {
				warn(opts, "line %d: window.transparency %q is not one of none, blur, acrylic, mica, mica-tabbed", line, name)
			}
		case "window.opacity":
			opts.window_opacity = f32(float_in(opts, line, key, v, f64(opts.window_opacity), 0, 1))
		case "window.blur":
			opts.window_blur = f32(float_in(opts, line, key, v, f64(opts.window_blur), 0, 1000))
		case "theme", "theme_id", "default_theme":
			set_string(opts, line, key, v, &opts.theme_id, allocator)
		case:
			if sub, is_table := v.(^toml.Table); is_table && !sub.inline {
				// `window.opacity = 1` written as a dotted key without quotes nests a table.
				warn(opts, "line %d: unknown option %q (quote dotted names: \"%s.…\")", line, key, key)
			} else {
				warn(opts, "line %d: unknown option %q in [options]", line, key)
			}
		}
	}
}

@(private)
apply_terminal :: proc(opts: ^Options, t: ^toml.Table, allocator := context.allocator) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "program":
			set_string(opts, line, key, v, &opts.terminal_program, allocator)
		case "args":
			arr, ok := v.(^toml.Array)
			if !ok {
				type_warning(opts, line, key, "an array of strings", v)
				continue
			}
			clear_terminal_args(opts)
			for item in arr.items {
				if arg, is_string := item.(string); is_string {
					append(&opts.terminal_args, strings.clone(arg, allocator))
				} else {
					warn(opts, "line %d: terminal.args holds a %s; only strings are passed", line, toml.type_name(item))
				}
			}
		case:
			warn(opts, "line %d: unknown option %q in [terminal] (known: program, args)", line, key)
		}
	}
}

@(private)
apply_oil :: proc(opts: ^Options, t: ^toml.Table) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "show_hidden":
			opts.oil_show_hidden = bool_of(opts, line, key, v, opts.oil_show_hidden)
		case "trash":
			opts.oil_trash = bool_of(opts, line, key, v, opts.oil_trash)
		case "sort":
			switch s, _ := v.(string); s {
			case "name", "name-desc", "recent":
				opts.oil_sort = s == "name" ? "name" : s == "recent" ? "recent" : "name-desc"
			case:
				warn(opts, "line %d: oil.sort should be \"name\", \"name-desc\" or \"recent\"", line)
			}
		case:
			warn(opts, "line %d: unknown option %q in [oil] (known: show_hidden, sort, trash)", line, key)
		}
	}
}

@(private)
apply_ui :: proc(opts: ^Options, t: ^toml.Table) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "ligatures":
			opts.ligatures = bool_of(opts, line, key, v, opts.ligatures)
		case "show_fps":
			opts.show_fps = bool_of(opts, line, key, v, opts.show_fps)
		case "golden_ratio_panes":
			opts.golden_ratio_panes = bool_of(opts, line, key, v, opts.golden_ratio_panes)
		case:
			warn(opts, "line %d: unknown option %q in [ui] (known: ligatures, show_fps, golden_ratio_panes)", line, key)
		}
	}
}

@(private)
apply_workspace :: proc(opts: ^Options, t: ^toml.Table, allocator := context.allocator) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "roots":
			arr, ok := v.(^toml.Array)
			if !ok {
				type_warning(opts, line, key, "an array of paths", v)
				continue
			}
			for item in arr.items {
				if path, is_string := item.(string); is_string {
					append(&opts.project_roots, strings.clone(path, allocator))
				} else {
					warn(opts, "line %d: workspace.roots holds a %s; only path strings are used", line, toml.type_name(item))
				}
			}
		case "depth":
			opts.project_depth = int_in(opts, line, key, v, 4, 0, 12)
		case:
			warn(opts, "line %d: unknown option %q in [workspace] (known: roots, depth)", line, key)
		}
	}
}

@(private)
apply_lang :: proc(opts: ^Options, id: string, t: ^toml.Table, allocator := context.allocator) {
	lang := Lang_Options{id = strings.clone(id, allocator), indent = 4}
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "indent":
			lang.indent = int_in(opts, line, key, v, lang.indent, 0, 16)
		case "use_tabs":
			lang.use_tabs = bool_of(opts, line, key, v, lang.use_tabs)
		case "format_on_save":
			lang.format_on_save = bool_of(opts, line, key, v, lang.format_on_save)
		case:
			warn(opts, "line %d: unknown option %q in [langs.%s] (known: indent, use_tabs, format_on_save)", line, key, id)
		}
	}
	append(&opts.langs, lang)
}

@(private)
apply_acp :: proc(opts: ^Options, t: ^toml.Table, allocator := context.allocator) {
	for key, i in t.keys {
		v := t.values[key]
		line := t.key_lines[i]
		switch key {
		case "clients":
			arr, ok := v.(^toml.Array)
			if !ok {
				type_warning(opts, line, key, "an array of client tables", v)
				continue
			}
			clear_acp_clients(opts)
			for item, j in arr.items {
				client, is_table := item.(^toml.Table)
				if !is_table {
					warn(opts, "line %d: acp.clients[%d] should be a table", line, j)
					continue
				}
				apply_acp_client(opts, client, allocator)
			}
		case:
			warn(opts, "line %d: unknown option %q in [acp] (known: clients)", line, key)
		}
	}
}

@(private)
apply_acp_client :: proc(opts: ^Options, t: ^toml.Table, allocator := context.allocator) {
	client: Acp_Client_Config
	client.args.allocator = allocator
	line := t.line
	for key, i in t.keys {
		v := t.values[key]
		line = t.key_lines[i]
		switch key {
		case "id":
			set_string(opts, line, key, v, &client.id, allocator)
		case "label":
			set_string(opts, line, key, v, &client.label, allocator)
		case "command", "program":
			set_string(opts, line, key, v, &client.program, allocator)
		case "logo":
			set_string(opts, line, key, v, &client.logo, allocator)
		case "args":
			arr, ok := v.(^toml.Array)
			if !ok {
				type_warning(opts, line, key, "an array of strings", v)
				continue
			}
			for arg in client.args {
				delete(arg, allocator)
			}
			clear(&client.args)
			for item in arr.items {
				if s, is_string := item.(string); is_string {
					append(&client.args, strings.clone(s, allocator))
				} else {
					warn(opts, "line %d: acp.clients.args holds a %s; only strings are passed", line, toml.type_name(item))
				}
			}
		case "protocol_version":
			if !apply_acp_protocol_version(opts, line, v, &client.protocol_version) {
				continue
			}
		case:
			warn(opts, "line %d: unknown option %q in [[acp.clients]] (known: id, label, command, program, args, logo, protocol_version)", line, key)
		}
	}
	if len(client.id) == 0 || len(client.program) == 0 {
		warn(opts, "line %d: [[acp.clients]] needs id and command (or program); entry skipped", line)
		delete(client.id, allocator)
		delete(client.label, allocator)
		delete(client.program, allocator)
		delete(client.logo, allocator)
		for arg in client.args {
			delete(arg, allocator)
		}
		delete(client.args)
		return
	}
	if len(client.label) == 0 {
		client.label = strings.clone(client.id, allocator)
	}
	append(&opts.acp_clients, client)
}

// Parses `protocol_version` as "auto"|0|1|2|"v1"|"v2". Returns false after warning on bad values.
@(private)
apply_acp_protocol_version :: proc(opts: ^Options, line: int, v: toml.Value, out: ^int) -> bool {
	#partial switch x in v {
	case string:
		s := strings.to_lower(strings.trim_space(x), context.temp_allocator)
		switch s {
		case "auto", "0":
			out^ = 0
			return true
		case "1", "v1":
			out^ = 1
			return true
		case "2", "v2":
			out^ = 2
			return true
		}
		warn(opts, "line %d: protocol_version %q is not auto, 1, or 2; using auto", line, x)
		out^ = 0
		return true
	case i64:
		n := int(x)
		if n == 0 || n == 1 || n == 2 {
			out^ = n
			return true
		}
		warn(opts, "line %d: protocol_version = %d is not auto/0, 1, or 2; using auto", line, n)
		out^ = 0
		return true
	}
	type_warning(opts, line, "protocol_version", `"auto", 1, or 2`, v)
	out^ = 0
	return true
}

@(private)
warn :: proc(opts: ^Options, format: string, args: ..any) {
	append(&opts.warnings, fmt.aprintf(format, ..args, allocator = opts.warnings.allocator))
}

@(private)
type_warning :: proc(opts: ^Options, line: int, key, want: string, got: toml.Value) {
	warn(opts, "line %d: %s should be %s, not a %s", line, key, want, toml.type_name(got))
}

@(private)
int_in :: proc(opts: ^Options, line: int, key: string, v: toml.Value, current, lo, hi: int) -> int {
	n, ok := v.(i64)
	if !ok {
		type_warning(opts, line, key, "an integer", v)
		return current
	}
	if int(n) < lo || int(n) > hi {
		warn(opts, "line %d: %s = %d is outside %d..%d; using %d", line, key, n, lo, hi, clamp(int(n), lo, hi))
	}
	return clamp(int(n), lo, hi)
}

@(private)
float_in :: proc(opts: ^Options, line: int, key: string, v: toml.Value, current, lo, hi: f64) -> f64 {
	f: f64
	switch x in v {
	case f64:
		f = x
	case i64:
		f = f64(x)
	case ^toml.Table, ^toml.Array, string, bool, toml.Datetime:
		type_warning(opts, line, key, "a number", v)
		return current
	case:
		return current
	}
	if f < lo || f > hi {
		warn(opts, "line %d: %s = %v is outside %v..%v", line, key, f, lo, hi)
	}
	return clamp(f, lo, hi)
}

@(private)
bool_of :: proc(opts: ^Options, line: int, key: string, v: toml.Value, current: bool) -> bool {
	b, ok := v.(bool)
	if !ok {
		type_warning(opts, line, key, "true or false", v)
		return current
	}
	return b
}

@(private)
set_string :: proc(opts: ^Options, line: int, key: string, v: toml.Value, field: ^string, allocator := context.allocator) {
	s, ok := v.(string)
	if !ok {
		type_warning(opts, line, key, "a string", v)
		return
	}
	delete(field^, allocator)
	field^ = strings.clone(s, allocator)
}

@(private)
clear_terminal_args :: proc(opts: ^Options) {
	for arg in opts.terminal_args {
		delete(arg, opts.terminal_args.allocator)
	}
	clear(&opts.terminal_args)
}

@(private)
clear_acp_clients :: proc(opts: ^Options) {
	for client in opts.acp_clients {
		delete(client.id, opts.acp_clients.allocator)
		delete(client.label, opts.acp_clients.allocator)
		delete(client.program, opts.acp_clients.allocator)
		delete(client.logo, opts.acp_clients.allocator)
		for arg in client.args {
			delete(arg, opts.acp_clients.allocator)
		}
		delete(client.args)
	}
	clear(&opts.acp_clients)
}

destroy_options :: proc(opts: ^Options) {
	for l in opts.langs {
		delete(l.id, opts.langs.allocator)
	}
	delete(opts.langs)
	clear_terminal_args(opts)
	delete(opts.terminal_args)
	clear_acp_clients(opts)
	delete(opts.acp_clients)
	for root in opts.project_roots {
		delete(root, opts.project_roots.allocator)
	}
	delete(opts.project_roots)
	for w in opts.warnings {
		delete(w, opts.warnings.allocator)
	}
	delete(opts.warnings)
	delete(opts.font)
	delete(opts.emoji_font)
	delete(opts.theme_id)
	delete(opts.terminal_program)
	delete(opts.loaded_from)
	opts^ = {}
}

@(private)
parent_dir :: proc(path: string, allocator := context.allocator) -> string {
	cleaned := strings.trim_right(path, "/\\")
	idx := strings.last_index_any(cleaned, "/\\")
	if idx <= 0 {
		return ""
	}
	return strings.clone(cleaned[:idx], allocator)
}
