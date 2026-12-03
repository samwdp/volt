package host

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "user:sdk"

@(private = "file")
HELLO_ACTIONS := [?]sdk.Action{{kind = .Log_Message, target = "hello"}}

@(test)
registry_activates_only_auto_load_packages :: proc(t: ^testing.T) {
	commands := [?]sdk.Command{sdk.command("demo.hello", "Say hello", HELLO_ACTIONS[:])}
	manual := [?]sdk.Command{sdk.command("git.status", "Git status", nil)}
	demo_binding := sdk.Key_Binding {
		chord_count = 1,
		command = "demo.hello",
		vim_mode = .Normal,
	}
	demo_binding.chords[0] = {key = u32('h'), mods = 1}
	bindings := [?]sdk.Key_Binding{demo_binding}
	hooks := [?]sdk.Hook_Declaration{{name = "demo.greeted", description = "After hello"}}
	subs := [?]sdk.Hook_Binding {
		{hook_name = "demo.greeted", subscriber = "demo.echo", command_name = "demo.hello"},
	}
	packages := [?]sdk.Package {
		sdk.make_package("demo", "Demo", true, commands[:], bindings[:], hooks[:], subs[:]),
		sdk.make_package("git", "Git", false, manual[:]),
	}

	registry: Registry
	defer registry_destroy(&registry)
	err := register_packages(&registry, packages[:])
	testing.expect_value(t, err, nil)

	testing.expect_value(t, len(registry.packages), 1)
	cmd, found := find_command(&registry, "demo.hello")
	testing.expect(t, found, "auto-load command should register")
	testing.expect_value(t, cmd.package_name, "demo")
	testing.expect_value(t, len(cmd.actions), 1)
	_, manual_found := find_command(&registry, "git.status")
	testing.expect(t, !manual_found, "non-auto-load package should stay inactive")

	testing.expect_value(t, len(registry.key_bindings), 1)
	testing.expect_value(t, registered_chord_spec(registry.key_bindings[0]), "ctrl+h")
	testing.expect_value(t, len(registry.hooks), 1)
	testing.expect_value(t, len(registry.hook_bindings), 1)
	testing.expect_value(t, registry.hook_bindings[0].detail_filter, "")

	err = activate_package(&registry, packages[:], "git")
	testing.expect_value(t, err, nil)
	testing.expect_value(t, len(registry.packages), 2)
	_, manual_found = find_command(&registry, "git.status")
	testing.expect(t, manual_found, "opt-in package should register after activate_package")
	err = activate_package(&registry, packages[:], "git")
	testing.expect_value(t, err, nil)
	testing.expect_value(t, len(registry.packages), 2)
}

@(test)
registry_rejects_duplicate_commands :: proc(t: ^testing.T) {
	a := [?]sdk.Command{sdk.command("dup", "", nil)}
	b := [?]sdk.Command{sdk.command("dup", "", nil)}
	packages := [?]sdk.Package{sdk.make_package("a", "", true, a[:]), sdk.make_package("b", "", true, b[:])}

	registry: Registry
	defer registry_destroy(&registry)
	err := register_packages(&registry, packages[:])
	testing.expect_value(t, err, Register_Error(Duplicate_Command{name = "dup", package_name = "b"}))
}

@(test)
registry_rejects_bindings_to_unknown_commands :: proc(t: ^testing.T) {
	missing_binding := sdk.Key_Binding {
		chord_count = 1,
		command = "missing",
	}
	missing_binding.chords[0] = {key = u32('x')}
	bindings := [?]sdk.Key_Binding{missing_binding}
	packages := [?]sdk.Package{sdk.make_package("a", "", true, key_bindings = bindings[:])}

	registry: Registry
	defer registry_destroy(&registry)
	err := register_packages(&registry, packages[:])
	testing.expect_value(t, err, Register_Error(Unknown_Command{name = "missing", package_name = "a"}))
}

@(test)
load_missing_library_fails :: proc(t: ^testing.T) {
	lib, err := load("does-not-exist-volt-user.dll")
	_, is_not_found := err.(Library_Not_Found)
	testing.expect(t, is_not_found, "missing library should report Library_Not_Found")
	testing.expect_value(t, len(lib.packages), 0)
}

@(test)
stage_user_library_copies_to_unique_paths :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "volt-stage-", context.allocator)
	testing.expect_value(t, err, nil)
	if err != nil {
		return
	}
	defer os.remove_all(dir)

	src, _ := filepath.join({dir, "user.dll"}, context.allocator)
	defer delete(src)
	testing.expect_value(t, os.write_entire_file(src, "dll-bytes"), nil)

	first, ok1 := stage_user_library(src)
	testing.expect(t, ok1, "first stage should succeed")
	defer delete(first)
	second, ok2 := stage_user_library(src)
	testing.expect(t, ok2, "second stage should succeed")
	defer delete(second)

	testing.expect(t, first != second, "staged paths must be unique")
	testing.expect(t, strings.contains(first, STAGE_DIR_NAME), "stage lives under volt-user-hot")
	testing.expect(t, os.exists(first) && os.exists(second), "both staged copies exist")
	testing.expect(t, os.exists(src), "build artifact remains")
}
