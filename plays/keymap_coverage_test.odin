package plays

import "core:fmt"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:host"
import "libs:play"
import "user:sdk"

// Every key binding the User Library declares resolves, names a registered command, and that
// command does something: its editor actions exist and the hooks it emits have a handler.
@(test)
play_every_key_binding_resolves :: proc(t: ^testing.T) {
	p, ok := open_user_play(t)
	if !ok {
		return
	}
	defer play.close(&p)
	e := &p.app.editor
	problems := strings.builder_make(context.temp_allocator)
	declared := len(p.app.plugins.key_bindings)
	if declared != len(e.keymap) {
		for kb in p.app.plugins.key_bindings {
			found := false
			for b in e.keymap {
				if b.command == kb.command {
					found = true
				}
			}
			if !found {
				fmt.sbprintf(
					&problems,
					"chord %q (%s) did not install\n",
					host.registered_chord_spec(kb),
					kb.command,
				)
			}
		}
	}
	for b in e.keymap {
		cmd_found := false
		for cmd in e.commands {
			if cmd.name != b.command {
				continue
			}
			cmd_found = true
			for action in cmd.actions {
				#partial switch action.kind {
				case .Editor_Action:
					if _, known := editor.action_from_name(string(action.target)); !known {
						fmt.sbprintf(&problems, "%s: unknown editor action %s\n", b.command, string(action.target))
					}
				case .Native:
					if action.handler == nil {
						fmt.sbprintf(&problems, "%s: native action without a handler\n", b.command)
					}
				case .Emit_Hook:
					handled := false
					for hb in e.hook_bindings {
						if hb.hook_name == string(action.target) {
							handled = true
						}
					}
					if !handled {
						fmt.sbprintf(&problems, "%s: hook %s has no handler\n", b.command, string(action.target))
					}
				}
			}
		}
		if !cmd_found {
			fmt.sbprintf(&problems, "binding to unregistered command %s\n", b.command)
		}
	}
	_ = sdk.Keymap_Scope.Global
	report := strings.to_string(problems)
	testing.expectf(t, len(report) == 0, "key binding problems:\n%s", report)
}

// Pressing each leader (`space …`) binding in Normal mode on a file runs its command.
@(test)
play_every_leader_binding_runs :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("leader_keys.txt", "alpha\nbeta\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	specs := make([dynamic][2]string, context.temp_allocator)
	{
		p, ok := open_user_play(t)
		if !ok {
			return
		}
		for kb in p.app.plugins.key_bindings {
			spec := host.registered_chord_spec(kb)
			if strings.has_prefix(spec, "space ") && (kb.vim_mode == .Normal || kb.vim_mode == .Any) && (kb.scope == .Workspace || kb.scope == .Global) {
				append(&specs, [2]string{strings.clone(spec, context.temp_allocator), strings.clone(kb.command, context.temp_allocator)})
			}
		}
		play.close(&p)
	}
	failed := strings.builder_make(context.temp_allocator)
	for spec in specs {
		p, ok := open_user_play(t)
		if !ok {
			return
		}
		play.open_file(&p, path)
		play.frames(&p, 1)
		p.app.editor.last_command = ""
		for part in strings.split(spec[0], " ", context.temp_allocator) {
			play.chord(&p, part)
		}
		play.flush_keys(&p)
		if p.app.editor.last_command != spec[1] {
			fmt.sbprintf(&failed, "%s -> expected %s, ran %q\n", spec[0], spec[1], p.app.editor.last_command)
		}
		play.close(&p)
	}
	report := strings.to_string(failed)
	testing.expectf(t, len(report) == 0, "%d leader bindings; these did not run:\n%s", len(specs), report)
}
