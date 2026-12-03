package plays

import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_dotnet_package_registers_and_opens_buffer :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "dotnet")
	for name in ([?]string {
			"dotnet.open",
			"dotnet.refresh",
			"dotnet.search",
			"dotnet.add",
			"dotnet.update",
			"dotnet.delete",
			"dotnet.activate",
		}) {
		play.assert_command_real(t, &p, name)
	}

	play.run_command(&p, "dotnet.open")
	focused := model.focused_buffer(&p.app.editor.model)
	testing.expect(t, focused != nil, "dotnet.open should focus a buffer")
	if focused == nil {
		return
	}
	testing.expect_value(t, focused.name, "*dotnet-packages*")
	text := play.buffer_text(&p)
	testing.expect(t, len(text) > 0, "packages buffer should not be empty")

	play.run_command(&p, "buffer.close")
	play.frames(&p, 1)
	testing.expect(t, play.chord(&p, "space"), "leader")
	testing.expect(t, play.chord(&p, "n"), "leader n")
	testing.expect(t, play.chord(&p, "o"), "space n o → dotnet.open")
	play.frames(&p, 1)
	play.assert_focus_buffer_named(t, &p, "*dotnet-packages*")
}

@(test)
play_dotnet_search_prompt_opens :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	play.run_command(&p, "dotnet.search")
	prompt, has := editor.vim_pending_prompt(&p.app.editor)
	testing.expect(t, has, "dotnet.search should open a line prompt")
	testing.expect(t, strings.contains(prompt, "NuGet"), "prompt should mention NuGet: %s", prompt)
}
