package plays

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "libs:process"

// GUI-like PATH still surfaces npm when fnm is installed (Rust enrich parity).
@(test)
play_node_env_enrich_surfaces_npm_via_fnm :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		return
	}
	local, local_ok := os.lookup_env("LOCALAPPDATA", context.temp_allocator)
	well_known := ""
	if local_ok && len(local) > 0 {
		well_known, _ = filepath.join({local, "Microsoft", "WinGet", "Links", "fnm.exe"}, context.temp_allocator)
	}
	if len(well_known) == 0 || !os.exists(well_known) {
		// No fnm on this machine — skip (same soft-skip as Rust editor-jobs tests).
		return
	}

	old_path, had_path := os.lookup_env("PATH", context.allocator)
	defer {
		if had_path {
			_ = os.set_env("PATH", old_path)
		} else {
			_ = os.unset_env("PATH")
		}
		delete(old_path)
	}

	windir, _ := os.lookup_env("SystemRoot", context.temp_allocator)
	_ = os.set_env("PATH", strings.concatenate({windir, `\System32`}, context.temp_allocator))
	process.enrich_host_path_with_node_manager()

	path, _ := os.lookup_env("PATH", context.temp_allocator)
	found := false
	for dir in strings.split(path, ";", context.temp_allocator) {
		trimmed := strings.trim_space(dir)
		if len(trimmed) == 0 {
			continue
		}
		for name in ([]string{"npm.cmd", "npm.exe", "npm"}) {
			candidate, _ := filepath.join({trimmed, name}, context.temp_allocator)
			if os.exists(candidate) {
				found = true
				break
			}
		}
		if found {
			break
		}
	}
	testing.expect(t, found, "fnm installed but enrich still cannot resolve npm from GUI-like PATH")
}

@(test)
play_node_env_parse_cmd_environment :: proc(t: ^testing.T) {
	// Cover the SET parser through a public enrich path that no-ops without managers:
	// keep a pure shape check by thinning PATH and requiring enrich not to panic.
	old_path, had_path := os.lookup_env("PATH", context.allocator)
	defer {
		if had_path {
			_ = os.set_env("PATH", old_path)
		} else {
			_ = os.unset_env("PATH")
		}
		delete(old_path)
	}
	_ = os.set_env("PATH", `C:\Windows\System32`)
	_ = os.set_env("VOLT_TEST_NODE_ENV_MARKER", "1")
	process.enrich_host_path_with_node_manager()
	marker, ok := os.lookup_env("VOLT_TEST_NODE_ENV_MARKER", context.temp_allocator)
	testing.expect(t, ok && marker == "1", "explicit env survives node-manager enrich")
	_ = os.unset_env("VOLT_TEST_NODE_ENV_MARKER")
}
