package plays

import "core:os"
import "core:testing"
import "core:time"
import "clients:lsp_client"
import "libs:app"
import "libs:editor"
import "libs:play"
import "libs:process"

// Real Auth0 solution (GIF / insert crash). Opt-in: VOLT_PLAY_ROSLYN_REAL=1.
// Regression: ranged full-document didChange exited roslyn-language-server after typing.
@(test)
play_roslyn_real_auth0_survives_insert :: proc(t: ^testing.T) {
	if value, found := os.lookup_env("VOLT_PLAY_ROSLYN_REAL", context.temp_allocator); !found || value != "1" {
		return
	}
	cs_path := `W:\af-platform-shared\auth0\src\AssetFusion.Shared.Core\Services\Auth0ExternalUserProviderService.cs`
	if !os.exists(cs_path) {
		testing.expectf(t, false, "missing real Auth0 file %s", cs_path)
		return
	}
	resolved, resolved_ok := editor.resolve_language_server_program("roslyn-language-server", "roslyn-language-server", context.temp_allocator)
	if !resolved_ok {
		testing.expect(t, false, "roslyn-language-server must be on PATH")
		return
	}
	_ = resolved

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	testing.expect(t, play.open_file(&p, cs_path), "open Auth0 service")

	ready := false
	process_id: process.Owned_Process_Id
	session: ^lsp_client.Session
	for _ in 0 ..< 600 {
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
	testing.expect(t, ready && process_id != 0 && session != nil, "roslyn ready")

	got_diag := false
	for _ in 0 ..< 800 {
		app.frame(p.app)
		if len(editor.diagnostics(&p.app.editor)) > 0 {
			got_diag = true
			break
		}
		if editor.owned_process_exited(&p.app.editor, process_id) {
			code, _ := editor.owned_process_exit_code(&p.app.editor, process_id)
			testing.expectf(t, false, "roslyn died before edit; exit=%d log=%q", code, log_tail(session))
			return
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, got_diag, "expected some diagnostics before edit")

	play.chord(&p, "G")
	play.chord(&p, "A")
	testing.expect(t, play.type_text(&p, " // volt-roslyn-probe-0123456789"), "type probe")
	play.chord(&p, "Escape")
	for i in 0 ..< 120 {
		app.frame(p.app)
		if editor.owned_process_exited(&p.app.editor, process_id) {
			code, _ := editor.owned_process_exit_code(&p.app.editor, process_id)
			testing.expectf(t, false, "roslyn died after insert idle frame %d; exit=%d log=%q", i, code, log_tail(session))
			return
		}
		time.sleep(50 * time.Millisecond)
	}

	play.chord(&p, ":")
	play.chord(&p, "w")
	play.chord(&p, "Enter")
	for i in 0 ..< 40 {
		app.frame(p.app)
		if editor.owned_process_exited(&p.app.editor, process_id) {
			code, _ := editor.owned_process_exit_code(&p.app.editor, process_id)
			testing.expectf(t, false, "roslyn died after :w frame %d; exit=%d log=%q", i, code, log_tail(session))
			return
		}
		time.sleep(50 * time.Millisecond)
	}
	play.chord(&p, "u")
	play.chord(&p, ":")
	play.chord(&p, "w")
	play.chord(&p, "Enter")
	for _ in 0 ..< 20 {
		app.frame(p.app)
		time.sleep(30 * time.Millisecond)
	}
}

@(private = "file")
log_tail :: proc(session: ^lsp_client.Session) -> string {
	if session == nil {
		return ""
	}
	text := lsp_client.log_text(session)
	if len(text) > 1000 {
		return text[len(text) - 1000:]
	}
	return text
}
