package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:buffer"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:process"

@(private = "file")
wait_until :: proc(p: ^play.Play, done: proc(p: ^play.Play) -> bool, timeout := 10 * time.Second) -> bool {
	start := time.now()
	for time.since(start) < timeout {
		app.frame(p.app)
		if done(p) {
			return true
		}
		time.sleep(10 * time.Millisecond)
	}
	return false
}

// F9 sets a breakpoint; `:debug` runs to it, jumps there and fills *debug*; F10 steps; F5
// continues to the end; the output and exit code are kept.
@(test)
play_debug_session_with_fixture_adapter :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("debugged.c", "int main() {\n  int x = 1;\n  x += 1;\n  return x;\n}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open")
	play.keys(&p, "j")
	play.chord(&p, "f9")
	focused := editor.focused_buffer(&p.app.editor)
	bp, _ := editor.debug_line_marks(&p.app.editor, focused, 1)
	testing.expect(t, bp, "F9 sets a breakpoint on line 2")

	dap_program, dap_args, dap_ok := play.fixture_dap_adapter()
	testing.expect(t, dap_ok, "fixture DAP adapter path")
	started := editor.debug_start_with(&p.app.editor, dap_program, dap_args, path)
	testing.expect(t, started, "debug session starts")

	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		b := editor.focused_buffer(&p.app.editor)
		_, stopped := editor.debug_line_marks(&p.app.editor, b, 1)
		return stopped
	}), "stops at the breakpoint")
	play.assert_cursor(t, &p, 1, 0)
	testing.expect(t, p.app.editor.debug.layout_active, "Debug Layout installs on start")
	testing.expect(t, editor.pane_count(&p.app.editor) == 3, "Breakpoints | editor | Locals")
	ws := editor.active_workspace(&p.app.editor)
	testing.expect(t, ws != nil && len(ws.panes) == 3, "three layout panes")
	if ws != nil && len(ws.panes) == 3 {
		bp_buf := model.find_buffer(ws, ws.panes[0].buffer)
		ed_buf := model.find_buffer(ws, ws.panes[1].buffer)
		loc_buf := model.find_buffer(ws, ws.panes[2].buffer)
		testing.expect(t, bp_buf != nil && bp_buf.kind == .Dap_Breakpoints, "*breakpoints* kind")
		testing.expect(t, ed_buf != nil && ed_buf.kind == .File, "editor column is source")
		testing.expect(t, loc_buf != nil && loc_buf.kind == .Dap_Locals, "*locals* kind")
		testing.expect(t, loc_buf != nil && loc_buf.highlight_active, "*locals* uses theme spans")
		if loc_buf != nil {
			loc_text := buffer.contents(&loc_buf.text, context.temp_allocator)
			testing.expect(t, strings.contains(loc_text, "Locals"), "locals section header")
			testing.expect(t, strings.contains(loc_text, "Expressions"), "expressions section")
			testing.expect(t, strings.contains(loc_text, "x:"), "local x shown")
			testing.expect(t, strings.contains(loc_text, "> "), "expressions input row")
		}
	}
	editor.debug_view(&p.app.editor)
	testing.expect(t, p.app.editor.debug.layout_active, "layout survives debug.view")
	testing.expect(t, editor.pane_count(&p.app.editor) == 3, "side panes survive debug.view")
	play.assert_buffer_contains(t, &p, "Stopped: breakpoint")
	play.assert_buffer_contains(t, &p, "#0 main  debugged.c:2")
	play.assert_buffer_contains(t, &p, "x: 20")

	testing.expect(t, play.open_file(&p, path), "back to the file")
	play.chord(&p, "f10")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		b := editor.focused_buffer(&p.app.editor)
		_, stopped := editor.debug_line_marks(&p.app.editor, b, 2)
		return stopped
	}), "F10 steps to line 3")

	play.chord(&p, "f5")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		return p.app.editor.debug.session == nil
	}), "F5 runs to the end")
	editor.debug_view(&p.app.editor)
	play.assert_buffer_contains(t, &p, "Ended (exit code 3)")
	play.assert_buffer_contains(t, &p, "done")
	testing.expect(t, !strings.contains(play.buffer_text(&p), "Stopped"), "no stale stop")
}

// The same against a real adapter: lldb-dap debugging a gcc -g program (set VOLT_PLAY_LLDB=1).
@(test)
play_debug_session_with_lldb_dap :: proc(t: ^testing.T) {
	if value, found := os.lookup_env("VOLT_PLAY_LLDB", context.temp_allocator); !found || value != "1" {
		return
	}
	source := "#include <stdio.h>\nint main(void) {\n  int x = 41;\n  x += 1;\n  printf(\"x=%d\", x);\n  return 0;\n}\n"
	path, fixture_ok := play.write_fixture("lldb_target.c", source)
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)
	exe := strings.concatenate({strings.trim_suffix(path, ".c"), ".exe"}, context.temp_allocator)
	built, code, ran := process.capture("gcc", {"-gdwarf-4", "-O0", path, "-o", exe}, 60 * time.Second, context.temp_allocator)
	testing.expectf(t, ran && code == 0, "gcc builds the target: %v %d %q", ran, code, built)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open")
	play.keys(&p, "jjj")
	play.chord(&p, "f9")
	testing.expect(t, editor.debug_start(&p.app.editor, exe), "lldb-dap starts")
	stopped := wait_until(&p, proc(p: ^play.Play) -> bool {
		s := p.app.editor.debug.session
		return s != nil && s.state == .Stopped && len(s.variables) > 0
	}, 60 * time.Second)
	if s := p.app.editor.debug.session; !stopped && s != nil {
		testing.expectf(t, false, "state %v frames %v vars %v output %q", s.state, s.frames[:], s.variables[:], string(s.output[:]))
	}
	testing.expectf(t, stopped, "stops at line 4; log %v", editor.messages(&p.app.editor))
	if stopped {
		editor.debug_view(&p.app.editor)
		play.assert_buffer_contains(t, &p, "Stopped: breakpoint")
		play.assert_buffer_contains(t, &p, "x: int = 41")
	}
	play.chord(&p, "f5")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		return p.app.editor.debug.session == nil
	}, 30 * time.Second), "runs to the end")
	editor.debug_view(&p.app.editor)
	play.assert_buffer_contains(t, &p, "Ended (exit code 0)")
}

// A program with no breakpoint runs until paused: debug.pause (from the command picker, then F8)
// breaks in, jumps to the stopped line and fills *debug* with the stack. debug.restart (picker,
// then Ctrl+Shift+F5) relaunches the same program, arguments and adapter, keeping the breakpoint
// set while paused, so the new run stops there. Restart also works after the program has ended.
@(test)
play_debug_pause_and_restart_with_fixture_adapter :: proc(t: ^testing.T) {
	path, fixture_ok := play.write_fixture("paused.c", "int main() {\n  int x = 1;\n  for (;;) x += 1;\n  return x;\n}\n")
	testing.expect(t, fixture_ok, "fixture should be written")
	defer delete(path)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_file(&p, path), "open")

	// Nothing to pause or restart yet.
	play.chord(&p, "f8")
	play.assert_message_count(t, &p, "debug: no session to pause", 1)
	play.chord(&p, "ctrl+shift+f5")
	play.assert_message_count(t, &p, "debug: nothing to restart (start with :debug <program> [args])", 1)

	dap_program, dap_args, dap_ok := play.fixture_dap_adapter()
	testing.expect(t, dap_ok, "fixture DAP adapter path")
	started := editor.debug_start_with(
		&p.app.editor,
		dap_program,
		dap_args,
		strings.concatenate({path, " alpha beta"}, context.temp_allocator),
	)
	testing.expect(t, started, "debug session starts")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		s := p.app.editor.debug.session
		return s != nil && s.state == .Running && s.thread_id == 1
	}), "the program runs (no breakpoint)")
	first := p.app.editor.debug.session

	// Pause through the command picker.
	play.chord(&p, "ctrl+p")
	play.type_text(&p, "debug.pause")
	play.assert_picker_row(t, &p, 0, "debug.pause")
	play.chord(&p, "enter")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		b := editor.focused_buffer(&p.app.editor)
		_, stopped := editor.debug_line_marks(&p.app.editor, b, 2)
		return stopped
	}), "pause stops on line 3 and marks it")
	play.assert_cursor(t, &p, 2, 0)
	editor.debug_view(&p.app.editor)
	play.assert_buffer_contains(t, &p, "Stopped: pause")
	play.assert_buffer_contains(t, &p, "#0 main  paused.c:3")
	play.assert_buffer_contains(t, &p, "started alpha beta")

	// Already stopped: F8 says so rather than sending a request.
	play.chord(&p, "f8")
	play.assert_message_count(t, &p, "debug: the program is already stopped", 1)

	// A breakpoint set while paused survives the restart.
	testing.expect(t, play.open_file(&p, path), "back to the file")
	play.keys(&p, "gg")
	play.keys(&p, "j")
	play.chord(&p, "f9")

	play.chord(&p, "ctrl+p")
	play.type_text(&p, "debug.restart")
	play.assert_picker_row(t, &p, 0, "debug.restart")
	play.chord(&p, "enter")
	second := p.app.editor.debug.session
	testing.expect(t, second != nil && second != first, "restart starts a new session")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		b := editor.focused_buffer(&p.app.editor)
		_, stopped := editor.debug_line_marks(&p.app.editor, b, 1)
		return stopped
	}), "the restarted program stops at the kept breakpoint")
	editor.debug_view(&p.app.editor)
	play.assert_buffer_contains(t, &p, "Stopped: breakpoint")
	play.assert_buffer_contains(t, &p, "started alpha beta")
	testing.expect(t, strings.count(play.buffer_text(&p), "started") == 1, "only the new run's output")

	// Run to the end, then Ctrl+Shift+F5 runs it again.
	testing.expect(t, play.open_file(&p, path), "back to the file")
	play.chord(&p, "f5")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		return p.app.editor.debug.session == nil
	}), "F5 runs to the end")
	play.chord(&p, "ctrl+shift+f5")
	testing.expect(t, p.app.editor.debug.session != nil, "restart after the end relaunches")
	testing.expect(t, wait_until(&p, proc(p: ^play.Play) -> bool {
		b := editor.focused_buffer(&p.app.editor)
		_, stopped := editor.debug_line_marks(&p.app.editor, b, 1)
		return stopped
	}), "and stops at the breakpoint again")
}
