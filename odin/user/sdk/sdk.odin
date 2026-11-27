// Package sdk is the Plugin SDK: the C ABI shared by the host and the User Library (ADR 0011).
// Every type here crosses the shared-library boundary, so layouts are plain C structs:
// strings are `cstring`, lists are pointer + count. Changing any layout bumps ABI_VERSION.
package sdk

import "core:c"

// Bumped on any breaking change to the host/User Library boundary; the host hard-errors on mismatch.
ABI_VERSION :: u32(1)

// Symbols every User Library exports.
ABI_VERSION_SYMBOL :: "volt_user_abi_version"
PACKAGES_SYMBOL :: "volt_user_packages"

Abi_Version_Proc :: #type proc "c" () -> u32
// Returns the package list and writes its length to `count`. The memory is owned by the
// User Library and stays valid until it is unloaded.
Packages_Proc :: #type proc "c" (count: ^c.size_t) -> [^]Package

Action_Kind :: enum u32 {
	// Writes `target` as a diagnostic message.
	Log_Message,
	// Creates or surfaces the Buffer named `target`; `detail` is the buffer kind.
	Open_Buffer,
	// Emits the hook named `target` with `detail` (nil for none).
	Emit_Hook,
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
}

Vim_Mode :: enum u32 {
	Any,
	Normal,
	Insert,
	Visual,
}

Key_Binding :: struct {
	chord:    cstring,
	command:  cstring,
	scope:    Keymap_Scope,
	vim_mode: Vim_Mode,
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
