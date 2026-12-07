package plays

import "core:fmt"
import "core:testing"
import "core:time"
import "clients:rex_client"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_rex_workspace_session :: proc(t: ^testing.T) {
	if !rex_client.available(context.temp_allocator) {
		testing.expect(t, true, "skip: rex not installed")
		return
	}
	info := rex_client.server_info(context.temp_allocator)
	defer rex_client.destroy_server_info(&info, context.temp_allocator)
	if !info.ok {
		testing.expect(t, true, "skip: rex server unreachable")
		return
	}

	p, ok := play.open()
	testing.expect(t, ok, "Play should open the editor")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "rex")
	workspace := model.active_workspace(&p.app.editor.model)
	testing.expect(t, workspace != nil, "active workspace")
	if workspace == nil {
		return
	}

	testing.expect(t, play.run_command(&p, "rex.new"), "rex.new should run")
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == .Rex, "rex.new should focus a Rex Buffer")
	if focused == nil || focused.kind != .Rex {
		return
	}
	testing.expect(t, len(workspace.rex_session_id) > 0, "workspace should bind a Rex session id")
	rex := editor.focused_rex_terminal(&p.app.editor)
	testing.expect(t, rex != nil, "focused Rex terminal session")
	if rex == nil {
		return
	}
	testing.expect(
		t,
		rex.session_id == workspace.rex_session_id,
		"buffer session matches workspace session",
	)

	marker := "volt-rex-ws"
	testing.expect(t, play.type_text(&p, fmt.tprintf("echo %s", marker)), "text should reach Rex")
	testing.expect(t, play.chord(&p, "enter"), "enter should reach Rex")
	testing.expect(
		t,
		play.wait_for_stream(&p, marker, 12 * time.Second),
		"Rex Buffer should show echo marker from workspace session",
	)

	// Attach picker only lists this workspace session's blocks.
	testing.expect(t, play.run_command(&p, "rex.attach"), "rex.attach should run")
	play.assert_picker_focus(t, &p, .Rex_Blocks)
}
