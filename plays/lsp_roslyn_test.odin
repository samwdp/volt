package plays

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"

@(test)
play_roslyn_pull_diagnostics_for_csharp :: proc(t: ^testing.T) {
	resolved, resolved_ok := editor.resolve_language_server_program("roslyn-language-server", "roslyn-language-server", context.temp_allocator)
	if !resolved_ok {
		testing.expect(t, false, "roslyn-language-server must be on PATH for this play")
		return
	}
	_ = resolved

	root, wrote := play.fixture_tree("roslyn_diags", {"App.csproj", "Service.cs"})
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
	cs_src := `using System.Threading.Tasks;

namespace Demo
{
    public class Service
    {
        private async Task<string> CheckIfUserExists(string email)
        {
            var result = await Task.FromResult(originalEmail);
        }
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
	for _ in 0 ..< 240 {
		app.frame(p.app)
		if editor.lsp_ready(&p.app.editor) {
			ready = true
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	testing.expect(t, ready, "roslyn-language-server session ready")

	got_original_email := false
	for _ in 0 ..< 400 {
		app.frame(p.app)
		for d in editor.diagnostics(&p.app.editor) {
			if strings.contains(d.message, "originalEmail") {
				got_original_email = true
				break
			}
		}
		if got_original_email {
			break
		}
		time.sleep(50 * time.Millisecond)
	}
	if !got_original_email {
		msgs: [dynamic]string
		msgs.allocator = context.temp_allocator
		for d in editor.diagnostics(&p.app.editor) {
			append(&msgs, d.message)
		}
		testing.expectf(
			t,
			false,
			"roslyn should report diagnostic for originalEmail; got %d diagnostics: %s",
			len(msgs),
			strings.join(msgs[:], " | ", context.temp_allocator),
		)
		return
	}
}
