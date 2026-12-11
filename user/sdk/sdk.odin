// Package sdk is the Plugin SDK: the C ABI shared by the host and the User Library (ADR 0011).
// Every type here crosses the shared-library boundary, so layouts are plain C structs:
// strings are `cstring`, lists are pointer + count. Changing any layout bumps ABI_VERSION.
package sdk

import "core:c"

// Bumped on any breaking change to the host/User Library boundary; the host hard-errors on mismatch.
ABI_VERSION :: u32(4)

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
	// Runs `handler`: User Library code that drives the editor through the Host_Api.
	Native,
}

Action :: struct {
	kind:    Action_Kind,
	target:  cstring,
	detail:  cstring,
	// Only read for `.Native` actions.
	handler: Native_Handler,
}

// Text that may hold any bytes (Buffer contents): pointer + length, not NUL-terminated.
Text :: struct {
	data: [^]u8,
	len:  c.size_t,
}

Native_Handler :: #type proc "c" (api: ^Host_Api)

// Editor services for Native actions. Buffers are looked up by name in the active Workspace.
// Text the host returns views host memory that stays valid until the handler returns; text
// passed to the host is copied. "Owned" Buffers are those the calling package created.
Host_Api :: struct {
	ctx:              rawptr,
	// Writes a diagnostic message.
	log:              proc "c" (ctx: rawptr, message: Text),
	// Name of the focused Buffer; empty when none.
	focused_buffer:   proc "c" (ctx: rawptr) -> Text,
	// Writes the contents of the Buffer named `name` to `text`. False when there is none.
	buffer_text:      proc "c" (ctx: rawptr, name: Text, text: ^Text) -> bool,
	// Replaces the contents of an owned Buffer, creating it (unfocused) when absent. False when
	// `name` belongs to a Buffer the package does not own.
	set_buffer_text:  proc "c" (ctx: rawptr, name, text: Text) -> bool,
	// Shows the Buffer named `name` in the active Pane, leaving Insert/Visual for Normal. False
	// when there is none.
	focus_buffer:     proc "c" (ctx: rawptr, name: Text) -> bool,
	// Sets the panel drawn under an owned Buffer while it is focused; empty `text` hides it.
	set_buffer_panel: proc "c" (ctx: rawptr, name, title, text: Text) -> bool,
}

// One autocomplete (and hover) entry a package offers inside one of its Buffers.
Completion_Item :: struct {
	label:         cstring,
	insert_text:   cstring,
	detail:        cstring,
	documentation: cstring,
	// Shown beside the label ("Function", "Constant"); nil for none.
	kind:          cstring,
}

// Autocomplete items for the Buffer named `buffer`. While it is focused they replace language
// server items, and hover shows the item whose `insert_text` is under the cursor.
Completion_Source :: struct {
	buffer:     cstring,
	// Provider label and glyph shown in the overlays.
	label:      cstring,
	icon:       cstring,
	items:      [^]Completion_Item,
	item_count: c.size_t,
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
	// Active while the Browser Dock is focused.
	Browser_Dock,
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
	// Active while a Buffer owned by the binding's package is focused; other chords fall through.
	Plugin_Buffer,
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
	completion_sources:      [^]Completion_Source,
	completion_source_count: c.size_t,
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
	completion_sources: []Completion_Source = nil,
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
		completion_sources = raw_data(completion_sources),
		completion_source_count = c.size_t(len(completion_sources)),
	}
}

completion_source :: proc "contextless" (buffer, label, icon: cstring, items: []Completion_Item) -> Completion_Source {
	return {buffer, label, icon, raw_data(items), c.size_t(len(items))}
}

text_of :: proc "contextless" (s: string) -> Text {
	return {raw_data(s), c.size_t(len(s))}
}

text_string :: proc "contextless" (t: Text) -> string {
	if t.len == 0 {
		return ""
	}
	return string(t.data[:t.len])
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

package_completion_sources :: proc "contextless" (p: Package) -> []Completion_Source {
	return p.completion_sources[:p.completion_source_count]
}

completion_source_items :: proc "contextless" (s: Completion_Source) -> []Completion_Item {
	return s.items[:s.item_count]
}
