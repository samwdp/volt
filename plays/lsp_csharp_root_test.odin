package plays

import "core:os"
import "core:strings"
import "core:testing"
import "libs:editor"
import "libs:model"
import "libs:play"

@(test)
play_csharp_root_prefers_solution_over_csproj :: proc(t: ^testing.T) {
	root, wrote := play.fixture_tree("csharp_root", {"App.sln", "src/Api/Api.csproj", "src/Api/Program.cs"})
	testing.expect(t, wrote, "fixture tree")
	if !wrote {
		return
	}
	defer delete(root)
	defer play.remove_fixture_tree(root)

	sln := play.fixture_path(root, "App.sln")
	csproj := play.fixture_path(root, "src/Api/Api.csproj")
	cs := play.fixture_path(root, "src/Api/Program.cs")
	defer delete(sln)
	defer delete(csproj)
	defer delete(cs)
	testing.expect(t, os.write_entire_file(sln, transmute([]u8)string("")) == nil)
	testing.expect(t, os.write_entire_file(csproj, transmute([]u8)string(`<Project Sdk="Microsoft.NET.Sdk"></Project>`)) == nil)
	testing.expect(t, os.write_entire_file(cs, transmute([]u8)string("class Program {}")) == nil)

	got := editor.csharp_language_server_root_for_test(cs, root, context.temp_allocator)
	want := model.normalize_path(root, context.temp_allocator)
	got_n := model.normalize_path(got, context.temp_allocator)
	testing.expectf(t, strings.equal_fold(want, got_n), "want solution root %s, got %s", want, got_n)
}
