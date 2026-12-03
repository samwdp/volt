package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "clients:lsp_client"
import "libs:app"
import "libs:editor"
import "libs:model"
import "libs:play"
import "libs:process"

// Typing after diagnostics must not kill roslyn-language-server (GIF: INSERT edit crash).
// Save after that must also leave it alive (sibling `.volt-save~` watcher hazard).
@(test)
play_roslyn_survives_edit_and_save :: proc(t: ^testing.T) {
	resolved, resolved_ok := editor.resolve_language_server_program("roslyn-language-server", "roslyn-language-server", context.temp_allocator)
	if !resolved_ok {
		testing.expect(t, false, "roslyn-language-server must be on PATH for this play")
		return
	}
	_ = resolved

	root, wrote := play.fixture_tree("roslyn_edit_save", {"App.csproj", "Service.cs"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	csproj_path := play.fixture_path(root, "App.csproj")
	cs_path := play.fixture_path(root, "Service.cs")
	defer delete(csproj_path)
	defer delete(cs_path)

	csproj := `<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net9.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
</Project>
`
	// Broken identifiers like the Auth0 GIF: diags first, then edit the bad name.
	cs_src := `namespace Demo;

public class Service
{
    public int Delete(string email)
    {
        var userId = 1;
        return usersToRemove;
    }
}
`
	testing.expect(t, os.write_entire_file(csproj_path, transmute([]u8)csproj) == nil)
	testing.expect(t, os.write_entire_file(cs_path, transmute([]u8)cs_src) == nil)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, cs_path), "open Service.cs")

	ready := false
	process_id: process.Owned_Process_Id
	session: ^lsp_client.Session
	for _ in 0 ..< 240 {
		app.frame(p.app)
		if editor.lsp_ready(&p.app.editor) {
			ready = true
			for &server in p.app.editor.lsp_servers {
				if server.server_id == "roslyn-language-server" {
					process_id = server.session.process_id
					session = &server.session
					break
				}
			}
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, ready, "roslyn session ready")
	testing.expect(t, process_id != 0 && session != nil, "roslyn process id")

	got_diag := false
	for _ in 0 ..< 400 {
		app.frame(p.app)
		for d in editor.diagnostics(&p.app.editor) {
			if strings.contains(d.message, "usersToRemove") {
				got_diag = true
				break
			}
		}
		if got_diag {
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, got_diag, "diagnostic for usersToRemove before edit")

	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil && focused.kind == model.Buffer_Kind.File, "file focused")
	if focused == nil {
		return
	}

	// INSERT: change the bad name like the recording (per-keystroke didChange + pull diags).
	play.chord(&p, "G")
	play.chord(&p, "k")
	play.chord(&p, "$")
	play.chord(&p, "b")
	play.chord(&p, "c")
	play.chord(&p, "w")
	testing.expect(t, play.type_text(&p, "userId"), "type replacement")
	for _ in 0 ..< 5 {
		app.frame(p.app)
		time.sleep(20 * time.Millisecond)
	}
	for _ in 0 ..< 30 {
		app.frame(p.app)
		time.sleep(30 * time.Millisecond)
	}
	testing.expectf(
		t,
		!editor.owned_process_exited(&p.app.editor, process_id),
		"roslyn should still be alive after insert edit; log=%q",
		log_tail(session),
	)

	play.chord(&p, "Escape")
	play.chord(&p, ":")
	play.chord(&p, "w")
	play.chord(&p, "Enter")
	for _ in 0 ..< 40 {
		app.frame(p.app)
		time.sleep(50 * time.Millisecond)
	}
	testing.expectf(
		t,
		!editor.owned_process_exited(&p.app.editor, process_id),
		"roslyn should still be alive after save; log=%q",
		log_tail(session),
	)
	testing.expect(t, editor.lsp_ready(&p.app.editor), "session still ready after save")
}

@(private = "file")
log_tail :: proc(session: ^lsp_client.Session) -> string {
	if session == nil {
		return ""
	}
	text := lsp_client.log_text(session)
	if len(text) > 800 {
		return text[len(text) - 800:]
	}
	return text
}
