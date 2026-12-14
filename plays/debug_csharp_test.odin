package plays

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import "libs:app"
import "libs:editor"
import "libs:play"
import "libs:process"

// C# DAP prep must resolve a built entry DLL — launching Program.cs makes sharpdbg/netcoredbg
// fail at configurationDone.
@(test)
play_debug_csharp_finds_entry_dll :: proc(t: ^testing.T) {
	root, root_ok := play.fixture_dir("csharp_dap")
	testing.expect(t, root_ok, "fixture dir")
	if !root_ok {
		return
	}
	defer os.remove_all(root)

	csproj := filepath.join({root, "App.csproj"}, context.temp_allocator) or_else ""
	program := filepath.join({root, "Program.cs"}, context.temp_allocator) or_else ""
	csproj_text := `<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
`
	testing.expect(t, os.write_entire_file(csproj, transmute([]u8)csproj_text) == nil, "csproj")
	testing.expect(t, os.write_entire_file(program, transmute([]u8)string("System.Console.WriteLine(\"hi\");\n")) == nil, "program")

	project, found := editor.debug_find_csharp_project(program, root)
	testing.expect(t, found, "find csproj from Program.cs")
	testing.expect(t, strings.has_suffix(project.path, "App.csproj"), project.path)

	built, code, ran := process.capture("dotnet", {"build", csproj, "-v", "q"}, 120 * time.Second, context.temp_allocator)
	testing.expectf(t, ran && code == 0, "dotnet build: %v %d %q", ran, code, built)

	dll, ok := editor.debug_find_csharp_assembly(project)
	testing.expect(t, ok, "find App.dll under bin")
	testing.expect(t, strings.has_suffix(strings.to_lower(dll, context.temp_allocator), "app.dll"), dll)
	testing.expect(t, os.exists(dll), dll)
}

@(private = "file")
wait_until :: proc(p: ^play.Play, done: proc(p: ^play.Play) -> bool, timeout := 30 * time.Second) -> bool {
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

// End-to-end: dap.start-sharpdbg on a .cs file builds, launches the DLL, and finishes without the
// configurationDone toast that firing Program.cs as `program` used to cause.
@(test)
play_debug_sharpdbg_csharp_source_builds_and_runs :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("csharp_dap_run", {"Hi.csproj", "Program.cs"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	csproj := play.fixture_path(root, "Hi.csproj")
	program := play.fixture_path(root, "Program.cs")
	defer delete(csproj)
	defer delete(program)
	csproj_text := `<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
</Project>
`
	testing.expect(t, os.write_entire_file(csproj, transmute([]u8)csproj_text) == nil, "csproj")
	testing.expect(
		t,
		os.write_entire_file(program, transmute([]u8)string("System.Console.WriteLine(40 + 2);\n")) == nil,
		"program",
	)
	testing.expectf(t, os.exists(program), "Program.cs on disk at %q", program)

	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)
	testing.expect(t, play.open_project_workspace(&p, root), "open project")
	play.assert_project_workspace(t, &p, root)
	testing.expect(t, play.open_file(&p, program), "open Program.cs")

	started := editor.debug_start_named_adapter(&p.app.editor, "sharpdbg")
	if !started {
		testing.expectf(t, false, "sharpdbg start failed; messages=%v", editor.messages(&p.app.editor))
		return
	}

	finished := wait_until(&p, proc(p: ^play.Play) -> bool {
		return p.app.editor.debug.session == nil
	}, 60 * time.Second)
	testing.expectf(t, finished, "session ends; messages=%v", editor.messages(&p.app.editor))
	for m in editor.messages(&p.app.editor) {
		testing.expect(t, !strings.contains(m, "configurationDone"), m)
	}
}
