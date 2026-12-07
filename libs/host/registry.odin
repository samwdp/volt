package host

import "libs:input"
import "user:sdk"

// Activated Plugin metadata. Strings and action lists view User Library memory, so a Registry
// built from a User_Library must be destroyed before that library is unloaded.
Registry :: struct {
	packages:      [dynamic]string,
	commands:      [dynamic]Registered_Command,
	hooks:         [dynamic]Registered_Hook,
	key_bindings:  [dynamic]Registered_Key_Binding,
	hook_bindings: [dynamic]Registered_Hook_Binding,
	completion_sources: [dynamic]Registered_Completion_Source,
}

Registered_Completion_Source :: struct {
	buffer:       string,
	label:        string,
	icon:         string,
	items:        []sdk.Completion_Item,
	package_name: string,
}

Registered_Command :: struct {
	name:         string,
	description:  string,
	package_name: string,
	actions:      []sdk.Action,
}

Registered_Hook :: struct {
	name:         string,
	description:  string,
	package_name: string,
}

Registered_Key_Binding :: struct {
	chords:       [sdk.KEY_BINDING_MAX_CHORDS]sdk.Key_Chord,
	chord_count:  u32,
	command:      string,
	scope:        sdk.Keymap_Scope,
	vim_mode:     sdk.Vim_Mode,
	package_name: string,
}

Registered_Hook_Binding :: struct {
	hook_name:     string,
	subscriber:    string,
	command_name:  string,
	// Empty when the binding matches every event detail.
	detail_filter: string,
	package_name:  string,
}

Duplicate_Command :: struct {
	name:         string,
	package_name: string,
}

Duplicate_Hook :: struct {
	name:         string,
	package_name: string,
}

// A keybinding or hook binding names a command no activated package registers.
Unknown_Command :: struct {
	name:         string,
	package_name: string,
}

Unknown_Package :: struct {
	name: string,
}

Register_Error :: union {
	Duplicate_Command,
	Duplicate_Hook,
	Unknown_Command,
	Unknown_Package,
}

// Activates every `auto_load` package: commands first (so bindings may reference any package's
// commands), then hook declarations, keybindings and hook bindings. Stops at the first error.
register_packages :: proc(registry: ^Registry, packages: []sdk.Package) -> Register_Error {
	for p in packages {
		if !p.auto_load {
			continue
		}
		register_package_commands(registry, p) or_return
	}

	for p in packages {
		if !p.auto_load {
			continue
		}
		register_package_bindings(registry, p) or_return
	}
	return nil
}

// Activates one package by name, including opt-in (`auto_load = false`) packages. No-op when
// the package is already active.
activate_package :: proc(registry: ^Registry, packages: []sdk.Package, name: string) -> Register_Error {
	for active in registry.packages {
		if active == name {
			return nil
		}
	}
	for p in packages {
		if string(p.name) != name {
			continue
		}
		register_package_commands(registry, p) or_return
		return register_package_bindings(registry, p)
	}
	return Unknown_Package{name}
}

@(private)
register_package_commands :: proc(registry: ^Registry, p: sdk.Package) -> Register_Error {
	package_name := string(p.name)
	append(&registry.packages, package_name)
	for cmd in sdk.package_commands(p) {
		name := string(cmd.name)
		if _, exists := find_command(registry, name); exists {
			return Duplicate_Command{name, package_name}
		}
		append(
			&registry.commands,
			Registered_Command {
				name = name,
				description = string(cmd.description),
				package_name = package_name,
				actions = sdk.command_actions(cmd),
			},
		)
	}
	for source in sdk.package_completion_sources(p) {
		append(
			&registry.completion_sources,
			Registered_Completion_Source {
				buffer = string(source.buffer),
				label = string(source.label),
				icon = string(source.icon),
				items = sdk.completion_source_items(source),
				package_name = package_name,
			},
		)
	}
	return nil
}

@(private)
register_package_bindings :: proc(registry: ^Registry, p: sdk.Package) -> Register_Error {
	package_name := string(p.name)
	for hook in sdk.package_hook_declarations(p) {
		name := string(hook.name)
		if has_hook(registry, name) {
			return Duplicate_Hook{name, package_name}
		}
		append(&registry.hooks, Registered_Hook{name, string(hook.description), package_name})
	}
	for binding in sdk.package_key_bindings(p) {
		command := string(binding.command)
		if _, exists := find_command(registry, command); !exists {
			return Unknown_Command{command, package_name}
		}
		registered := Registered_Key_Binding {
			chord_count = binding.chord_count,
			command = command,
			scope = binding.scope,
			vim_mode = binding.vim_mode,
			package_name = package_name,
		}
		n := min(int(binding.chord_count), sdk.KEY_BINDING_MAX_CHORDS)
		for i in 0 ..< n {
			registered.chords[i] = binding.chords[i]
		}
		append(&registry.key_bindings, registered)
	}
	for binding in sdk.package_hook_bindings(p) {
		command := string(binding.command_name)
		if _, exists := find_command(registry, command); !exists {
			return Unknown_Command{command, package_name}
		}
		append(
			&registry.hook_bindings,
			Registered_Hook_Binding {
				hook_name = string(binding.hook_name),
				subscriber = string(binding.subscriber),
				command_name = command,
				detail_filter = string(binding.detail_filter),
				package_name = package_name,
			},
		)
	}
	return nil
}

registry_destroy :: proc(registry: ^Registry) {
	delete(registry.packages)
	delete(registry.commands)
	delete(registry.hooks)
	delete(registry.key_bindings)
	delete(registry.hook_bindings)
	delete(registry.completion_sources)
	registry^ = {}
}

// Friendly chord sequence for a registered binding (`ctrl+n`, `space g s`).
registered_chord_spec :: proc(binding: Registered_Key_Binding, allocator := context.temp_allocator) -> string {
	n := int(binding.chord_count)
	if n <= 0 {
		return ""
	}
	chords := make([]input.Chord, n, allocator)
	for i in 0 ..< n {
		mods: input.Modifiers
		if binding.chords[i].mods & 1 != 0 {
			mods += {.Ctrl}
		}
		if binding.chords[i].mods & 2 != 0 {
			mods += {.Shift}
		}
		if binding.chords[i].mods & 4 != 0 {
			mods += {.Alt}
		}
		chords[i] = {key = rune(binding.chords[i].key), mods = mods}
	}
	return input.format_chord_sequence(chords, allocator)
}

find_command :: proc(registry: ^Registry, name: string) -> (Registered_Command, bool) {
	for cmd in registry.commands {
		if cmd.name == name {
			return cmd, true
		}
	}
	return {}, false
}

has_hook :: proc(registry: ^Registry, name: string) -> bool {
	for hook in registry.hooks {
		if hook.name == name {
			return true
		}
	}
	return false
}
