// Package sdk is the Plugin SDK: the C ABI shared by the host and the User Library (ADR 0011).
// Every type here crosses the shared-library boundary, so layouts are plain C structs:
// strings are `cstring`, lists are pointer + count. Changing any layout bumps ABI_VERSION.
package sdk

import "core:c"

// Bumped on any breaking change to the host/User Library boundary; the host hard-errors on mismatch.
ABI_VERSION :: u32(3)

// Longest chord sequence a key binding may declare (`space g s`, `g g`, …).
KEY_BINDING_MAX_CHORDS :: 8

// One key press in a binding. `key` is a printable rune or a KEY_* value from the input layer
// (Escape, arrows, F-keys, …). `mods` bits: 0 = Ctrl, 1 = Shift, 2 = Alt.
Key_Chord :: struct {
	key:  u32,
	mods: u32,
}

// Symbols every User Library exports.
ABI_VERSION_SYMBOL :: "volt_user_abi_version"
PACKAGES_SYMBOL :: "volt_user_packages"
CHROME_SYMBOL :: "volt_user_chrome"

Abi_Version_Proc :: #type proc "c" () -> u32
// Returns the package list and writes its length to `count`. The memory is owned by the
// User Library and stays valid until it is unloaded.
Packages_Proc :: #type proc "c" (count: ^c.size_t) -> [^]Package
// Returns the shell chrome exports (statusline and theme). Same ownership as the package list.
Chrome_Proc :: #type proc "c" () -> ^Chrome

Action_Kind :: enum u32 {
	// Writes `target` as a diagnostic message.
	Log_Message,
	// Creates or surfaces the Buffer named `target`; `detail` is the buffer kind.
	Open_Buffer,
	// Emits the hook named `target` with `detail` (nil for none).
	Emit_Hook,
	// Runs the editor action named `target` (snake_case, e.g. `move_left`) on the focused Buffer.
	Editor_Action,
}

Action :: struct {
	kind:   Action_Kind,
	target: cstring,
	detail: cstring,
}

Command :: struct {
	name:         cstring,
	description:  cstring,
	actions:      [^]Action,
	action_count: c.size_t,
}

Keymap_Scope :: enum u32 {
	Global,
	Workspace,
	Popup,
	// Active while the Workspace Dock is focused (its own Minor Mode, distinct from Popup).
	Workspace_Dock,
	// Active while the ACP Dock is focused.
	Acp_Dock,
	// Active while Snippet Mode is (Insert only); other chords fall through to Workspace bindings.
	Snippet,
	// Active while linked multicursors exist; other chords fall through to Workspace bindings.
	Multicursor,
	// Active while the autocomplete overlay is open (Insert only); other chords fall through.
	Autocomplete,
	// Active while the hover overlay is open; other chords fall through to Workspace bindings.
	Hover,
	// Active while an oil listing (Directory Buffer) is focused; other chords fall through.
	Oil,
}

Vim_Mode :: enum u32 {
	Any,
	Normal,
	Insert,
	Visual,
}

Key_Binding :: struct {
	chords:      [KEY_BINDING_MAX_CHORDS]Key_Chord,
	chord_count: u32,
	command:     cstring,
	scope:       Keymap_Scope,
	vim_mode:    Vim_Mode,
}

Hook_Declaration :: struct {
	name:        cstring,
	description: cstring,
}

// Runs `command_name` when `hook_name` fires; `detail_filter` (nil for none) must equal the event detail.
Hook_Binding :: struct {
	hook_name:     cstring,
	subscriber:    cstring,
	command_name:  cstring,
	detail_filter: cstring,
}

// A Plugin: named metadata the host turns into commands, hooks and keybindings.
// Only `auto_load` packages are activated at boot.
Package :: struct {
	name:                   cstring,
	description:            cstring,
	auto_load:              bool,
	commands:               [^]Command,
	command_count:          c.size_t,
	key_bindings:           [^]Key_Binding,
	key_binding_count:      c.size_t,
	hook_declarations:      [^]Hook_Declaration,
	hook_declaration_count: c.size_t,
	hook_bindings:          [^]Hook_Binding,
	hook_binding_count:     c.size_t,
}

Statusline_Kind :: enum u32 {
	// Fixed `text`.
	Text,
	// Vim mode name: NORMAL, INSERT or VISUAL.
	Mode,
	// Name of the focused Buffer.
	Buffer_Name,
	// One-based `line:column` of the cursor in the focused Buffer.
	Cursor_Position,
	// Git branch of the active Workspace (empty outside a repository).
	Git_Branch,
	// Error and warning counts of the focused Buffer (empty when clean).
	Diagnostics,
	// Language of the focused Buffer.
	Language,
	// The focused Buffer's Language Server, with "…" while it starts.
	Language_Server,
}

Statusline_Align :: enum u32 {
	Left,
	Right,
}

Statusline_Segment :: struct {
	id:    cstring,
	kind:  Statusline_Kind,
	align: Statusline_Align,
	// Only read for `.Text` segments.
	text:  cstring,
}

// A named theme colour, packed as 0xRRGGBBAA.
Theme_Token :: struct {
	name: cstring,
	rgba: u32,
}

// What the shell needs besides packages: statusline layout and theme colours.
// The keymap export is the `key_bindings` of the activated packages.
Chrome :: struct {
	statusline:       [^]Statusline_Segment,
	statusline_count: c.size_t,
	theme_tokens:     [^]Theme_Token,
	theme_token_count: c.size_t,
}

chrome_statusline :: proc "contextless" (chrome: Chrome) -> []Statusline_Segment {
	return chrome.statusline[:chrome.statusline_count]
}

chrome_theme_tokens :: proc "contextless" (chrome: Chrome) -> []Theme_Token {
	return chrome.theme_tokens[:chrome.theme_token_count]
}

// Authoring helpers: build ABI records from Odin slices. The slices must outlive the records.

command :: proc "contextless" (name, description: cstring, actions: []Action) -> Command {
	return {name, description, raw_data(actions), c.size_t(len(actions))}
}

make_package :: proc "contextless" (
	name, description: cstring,
	auto_load: bool,
	commands: []Command = nil,
	key_bindings: []Key_Binding = nil,
	hook_declarations: []Hook_Declaration = nil,
	hook_bindings: []Hook_Binding = nil,
) -> Package {
	return {
		name = name,
		description = description,
		auto_load = auto_load,
		commands = raw_data(commands),
		command_count = c.size_t(len(commands)),
		key_bindings = raw_data(key_bindings),
		key_binding_count = c.size_t(len(key_bindings)),
		hook_declarations = raw_data(hook_declarations),
		hook_declaration_count = c.size_t(len(hook_declarations)),
		hook_bindings = raw_data(hook_bindings),
		hook_binding_count = c.size_t(len(hook_bindings)),
	}
}

// Reading helpers: view ABI lists as Odin slices.

package_commands :: proc "contextless" (p: Package) -> []Command {
	return p.commands[:p.command_count]
}

package_key_bindings :: proc "contextless" (p: Package) -> []Key_Binding {
	return p.key_bindings[:p.key_binding_count]
}

package_hook_declarations :: proc "contextless" (p: Package) -> []Hook_Declaration {
	return p.hook_declarations[:p.hook_declaration_count]
}

package_hook_bindings :: proc "contextless" (p: Package) -> []Hook_Binding {
	return p.hook_bindings[:p.hook_binding_count]
}

command_actions :: proc "contextless" (cmd: Command) -> []Action {
	return cmd.actions[:cmd.action_count]
}
