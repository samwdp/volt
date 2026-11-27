package host

import "core:testing"
import "user:sdk"

@(private = "file")
HELLO_ACTIONS := [?]sdk.Action{{kind = .Log_Message, target = "hello"}}

@(test)
registry_activates_only_auto_load_packages :: proc(t: ^testing.T) {
	commands := [?]sdk.Command{sdk.command("demo.hello", "Say hello", HELLO_ACTIONS[:])}
	manual := [?]sdk.Command{sdk.command("git.status", "Git status", nil)}
	bindings := [?]sdk.Key_Binding{{chord = "ctrl+h", command = "demo.hello", vim_mode = .Normal}}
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
	testing.expect_value(t, registry.key_bindings[0].chord, "ctrl+h")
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
	bindings := [?]sdk.Key_Binding{{chord = "x", command = "missing"}}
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
