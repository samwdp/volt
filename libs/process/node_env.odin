// Windows Node toolchain PATH enrichment for GUI hosts.
//
// Shortcut/Cursor launches often miss User Path (WinGet Links) and never load a
// shell profile, so bare `npm`/`node` fail even when fnm or nvm-windows is
// installed. Enrich this process once; CreateProcess inherits the updated env.
package process

import "base:runtime"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

// cmd.exe stops resolving commands once PATH is too long; npm then prepends
// node_modules/.bin. Keep the PATH handed to npm.cmd under this budget.
WINDOWS_NPM_PATH_BUDGET :: 2500

@(private)
host_path_enriched: bool

@(private)
persistent_path_cached: bool

@(private)
persistent_path_value: string

// Ensures Machine+User Path and fnm/nvm Node shims sit on this process PATH
// (plus related env). Idempotent. Call at boot; also safe from resolve/find paths.
ensure_host_path_enriched :: proc(cwd := "") {
	when ODIN_OS != .Windows {
		return
	} else {
		if host_path_enriched {
			return
		}
		host_path_enriched = true
		enrich_host_path_with_node_manager(cwd)
	}
}

// Always applies enrichment (plays that thin PATH after boot can re-run this).
enrich_host_path_with_node_manager :: proc(cwd := "") {
	when ODIN_OS != .Windows {
		return
	} else {
		apply_windows_persistent_path_to_host()
		if apply_windows_fnm_environment_to_host(cwd) {
			return
		}
		_ = apply_windows_nvm_environment_to_host(cwd)
	}
}

@(private)
restore_host_path :: proc(previous: string, had: bool) {
	if had {
		_ = os.set_env("PATH", previous)
	} else {
		_ = os.unset_env("PATH")
	}
}

// When `program` is an absolute npm/npx shim with a sibling node.exe, return a
// PATH that puts that directory first (bounded for npm). Empty means no change.
sibling_node_path_for_program :: proc(program: string, allocator := context.allocator) -> string {
	when ODIN_OS != .Windows {
		return ""
	} else {
		if len(program) == 0 || !filepath.is_abs(program) {
			return ""
		}
		dir := filepath.dir(program)
		node_exe, _ := filepath.join({dir, "node.exe"}, context.temp_allocator)
		if !os.exists(node_exe) {
			return ""
		}
		existing, _ := os.lookup_env("PATH", context.temp_allocator)
		stem := filepath.stem(program)
		if strings.equal_fold(stem, "npm") || strings.equal_fold(stem, "npx") {
			return bounded_path_with_node_dir(dir, existing, allocator)
		}
		return prepend_path_entry(dir, existing, allocator)
	}
}

@(private)
apply_windows_persistent_path_to_host :: proc() {
	persistent := windows_persistent_path()
	if len(persistent) == 0 {
		return
	}
	current, _ := os.lookup_env("PATH", context.temp_allocator)
	merged := merge_windows_path_values(persistent, current, context.temp_allocator)
	_ = os.set_env("PATH", merged)
}

@(private)
apply_windows_fnm_environment_to_host :: proc(cwd: string) -> bool {
	runtime_env, ok := windows_fnm_environment(cwd, context.temp_allocator)
	if !ok {
		return false
	}
	apply_runtime_env_to_host(runtime_env)
	return true
}

@(private)
apply_windows_nvm_environment_to_host :: proc(cwd: string) -> bool {
	runtime_env, ok := windows_nvm_environment(cwd, context.temp_allocator)
	if !ok {
		return false
	}
	apply_runtime_env_to_host(runtime_env)
	return true
}

@(private)
Env_Pair :: struct {
	key:   string,
	value: string,
}

@(private)
apply_runtime_env_to_host :: proc(runtime_env: []Env_Pair) {
	current_path, _ := os.lookup_env("PATH", context.temp_allocator)
	for pair in runtime_env {
		if strings.equal_fold(pair.key, "PATH") {
			merged := pair.value
			if len(current_path) > 0 {
				merged = strings.concatenate({pair.value, ";", current_path}, context.temp_allocator)
			}
			_ = os.set_env("PATH", merged)
			continue
		}
		_ = os.set_env(pair.key, pair.value)
	}
}

@(private)
windows_persistent_path :: proc() -> string {
	if persistent_path_cached {
		return persistent_path_value
	}
	persistent_path_cached = true
	persistent_path_value = windows_persistent_path_uncached()
	return persistent_path_value
}

@(private)
windows_persistent_path_uncached :: proc() -> string {
	system_root, _ := os.lookup_env("SystemRoot", context.temp_allocator)
	if len(system_root) == 0 {
		system_root, _ = os.lookup_env("WINDIR", context.temp_allocator)
	}
	if len(system_root) == 0 {
		system_root = `C:\Windows`
	}
	powershell, _ := filepath.join(
		{system_root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe"},
		context.temp_allocator,
	)
	if !os.exists(powershell) {
		return ""
	}
	script := strings.concatenate(
		{
			"$machine = [Environment]::GetEnvironmentVariable('Path','Machine');",
			"$user = [Environment]::GetEnvironmentVariable('Path','User');",
			"$parts = @();",
			"if (-not [string]::IsNullOrEmpty($machine)) { $parts += $machine };",
			"if (-not [string]::IsNullOrEmpty($user)) { $parts += $user };",
			"[Environment]::ExpandEnvironmentVariables(($parts -join ';'))",
		},
		context.temp_allocator,
	)
	text, exit_code, ok := capture(
		powershell,
		{"-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script},
		5 * time.Second,
		context.temp_allocator,
	)
	if !ok || exit_code != 0 {
		return ""
	}
	path := strings.trim_space(text)
	if len(path) == 0 {
		return ""
	}
	// Process-lifetime cache (like Rust OnceLock); heap so Play trackers ignore it.
	return strings.clone(path, runtime.heap_allocator())
}

@(private)
resolve_windows_fnm_program :: proc(allocator := context.allocator) -> (string, bool) {
	if found := search_path_program("fnm", allocator); found != "" {
		return found, true
	}
	for candidate in windows_fnm_well_known_candidates(context.temp_allocator) {
		if os.exists(candidate) {
			return strings.clone(candidate, allocator), true
		}
	}
	return "", false
}

@(private)
windows_fnm_well_known_candidates :: proc(allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	if local, ok := os.lookup_env("LOCALAPPDATA", context.temp_allocator); ok && len(local) > 0 {
		append(&out, filepath.join({local, "Microsoft", "WinGet", "Links", "fnm.exe"}, allocator) or_else "")
		append(&out, filepath.join({local, "fnm", "fnm.exe"}, allocator) or_else "")
	}
	if home, ok := os.lookup_env("USERPROFILE", context.temp_allocator); ok && len(home) > 0 {
		append(&out, filepath.join({home, "scoop", "shims", "fnm.exe"}, allocator) or_else "")
		append(&out, filepath.join({home, ".local", "bin", "fnm.exe"}, allocator) or_else "")
	}
	append(&out, `C:\ProgramData\chocolatey\bin\fnm.exe`)
	return out[:]
}

@(private)
windows_fnm_environment :: proc(cwd: string, allocator := context.allocator) -> (pairs: []Env_Pair, ok: bool) {
	program, found := resolve_windows_fnm_program(context.temp_allocator)
	if !found {
		return nil, false
	}
	text, exit_code, captured := capture_with_cwd(
		program,
		{"env", "--shell", "cmd"},
		cwd,
		5 * time.Second,
		context.temp_allocator,
	)
	if !captured || exit_code != 0 {
		return nil, false
	}
	return parse_windows_cmd_environment(text, allocator)
}

@(private)
windows_nvm_environment :: proc(cwd: string, allocator := context.allocator) -> (pairs: []Env_Pair, ok: bool) {
	nvm_home, home_ok := windows_nvm_home(context.temp_allocator)
	if !home_ok {
		return nil, false
	}
	nvm_exe, _ := filepath.join({nvm_home, "nvm.exe"}, context.temp_allocator)
	if !os.exists(nvm_exe) {
		return nil, false
	}
	text, exit_code, captured := capture_with_cwd(nvm_exe, {"current"}, cwd, 5 * time.Second, context.temp_allocator)
	if !captured || exit_code != 0 {
		return nil, false
	}
	version, version_ok := parse_windows_nvm_current_version(text)
	if !version_ok {
		return nil, false
	}
	node_dir, node_ok := windows_nvm_node_dir(nvm_home, version, context.temp_allocator)
	if !node_ok {
		return nil, false
	}
	out := make([dynamic]Env_Pair, allocator)
	append(&out, Env_Pair{"PATH", strings.clone(node_dir, allocator)})
	append(&out, Env_Pair{"NVM_HOME", strings.clone(nvm_home, allocator)})
	if symlink, found := os.lookup_env("NVM_SYMLINK", context.temp_allocator); found && len(symlink) > 0 {
		append(&out, Env_Pair{"NVM_SYMLINK", strings.clone(symlink, allocator)})
	}
	return out[:], true
}

@(private)
windows_nvm_home :: proc(allocator := context.allocator) -> (string, bool) {
	if home, ok := os.lookup_env("NVM_HOME", context.temp_allocator); ok && len(home) > 0 {
		return strings.clone(home, allocator), true
	}
	if appdata, ok := os.lookup_env("APPDATA", context.temp_allocator); ok && len(appdata) > 0 {
		path, _ := filepath.join({appdata, "nvm"}, allocator)
		return path, len(path) > 0
	}
	return "", false
}

@(private)
parse_windows_nvm_current_version :: proc(output: string) -> (string, bool) {
	for token in strings.fields(output) {
		if len(token) == 0 {
			continue
		}
		if strings.equal_fold(token, "none") || strings.equal_fold(token, "n/a") {
			continue
		}
		ch := token[0]
		if ch == 'v' || (ch >= '0' && ch <= '9') {
			return token, true
		}
	}
	return "", false
}

@(private)
windows_nvm_node_dir :: proc(nvm_home, version: string, allocator := context.allocator) -> (string, bool) {
	candidates := make([dynamic]string, context.temp_allocator)
	append(&candidates, version)
	if strings.has_prefix(version, "v") {
		append(&candidates, version[1:])
	} else {
		append(&candidates, strings.concatenate({"v", version}, context.temp_allocator))
	}
	for candidate in candidates {
		node_dir, _ := filepath.join({nvm_home, candidate}, context.temp_allocator)
		node_exe, _ := filepath.join({node_dir, "node.exe"}, context.temp_allocator)
		if os.exists(node_exe) {
			return strings.clone(node_dir, allocator), true
		}
	}
	return "", false
}

@(private)
parse_windows_cmd_environment :: proc(output: string, allocator := context.allocator) -> ([]Env_Pair, bool) {
	pairs := make([dynamic]Env_Pair, allocator)
	for line in strings.split_lines(output, context.temp_allocator) {
		rest := strings.trim_space(line)
		if len(rest) < 4 || !strings.equal_fold(rest[:4], "SET ") {
			continue
		}
		rest = rest[4:]
		eq := strings.index_byte(rest, '=')
		if eq <= 0 {
			continue
		}
		key := rest[:eq]
		value := rest[eq + 1:]
		if len(key) == 0 {
			continue
		}
		append(&pairs, Env_Pair{strings.clone(key, allocator), strings.clone(value, allocator)})
	}
	if len(pairs) == 0 {
		return nil, false
	}
	return pairs[:], true
}

@(private)
merge_windows_path_values :: proc(preferred, existing: string, allocator := context.allocator) -> string {
	entries := make([dynamic]string, context.temp_allocator)
	push_unique_path_parts(&entries, preferred)
	push_unique_path_parts(&entries, existing)
	return strings.join(entries[:], ";", allocator)
}

@(private)
push_unique_path_parts :: proc(entries: ^[dynamic]string, value: string) {
	for part in strings.split(value, ";", context.temp_allocator) {
		trimmed := strings.trim_space(part)
		if len(trimmed) == 0 {
			continue
		}
		already := false
		for entry in entries {
			if strings.equal_fold(entry, trimmed) {
				already = true
				break
			}
		}
		if !already {
			append(entries, trimmed)
		}
	}
}

@(private)
prepend_path_entry :: proc(node_dir, existing: string, allocator := context.allocator) -> string {
	entries := make([dynamic]string, context.temp_allocator)
	append(&entries, node_dir)
	push_unique_path_parts(&entries, existing)
	// First entry may duplicate; rebuild unique with node_dir first.
	unique := make([dynamic]string, context.temp_allocator)
	append(&unique, node_dir)
	for entry in entries[1:] {
		dup := false
		for u in unique {
			if strings.equal_fold(u, entry) {
				dup = true
				break
			}
		}
		if !dup {
			append(&unique, entry)
		}
	}
	return strings.join(unique[:], ";", allocator)
}

@(private)
bounded_path_with_node_dir :: proc(node_dir, existing: string, allocator := context.allocator) -> string {
	entries := make([dynamic]string, context.temp_allocator)
	append_unique_path(&entries, node_dir)
	system_root, _ := os.lookup_env("SystemRoot", context.temp_allocator)
	if len(system_root) == 0 {
		system_root = `C:\Windows`
	}
	append_unique_path(&entries, strings.concatenate({system_root, `\System32`}, context.temp_allocator))
	append_unique_path(&entries, system_root)
	for part in strings.split(existing, ";", context.temp_allocator) {
		trimmed := strings.trim_space(part)
		if windows_path_entry_is_git(trimmed) {
			append_unique_path(&entries, trimmed)
		}
	}
	for part in strings.split(existing, ";", context.temp_allocator) {
		trimmed := strings.trim_space(part)
		if len(trimmed) == 0 {
			continue
		}
		if path_entries_len(entries[:]) >= WINDOWS_NPM_PATH_BUDGET {
			break
		}
		before := len(entries)
		append_unique_path(&entries, trimmed)
		if len(entries) > before && path_entries_len(entries[:]) > WINDOWS_NPM_PATH_BUDGET {
			pop(&entries)
			break
		}
	}
	return strings.join(entries[:], ";", allocator)
}

@(private)
append_unique_path :: proc(entries: ^[dynamic]string, part: string) {
	if len(part) == 0 {
		return
	}
	for entry in entries {
		if strings.equal_fold(entry, part) {
			return
		}
	}
	append(entries, part)
}

@(private)
path_entries_len :: proc(entries: []string) -> int {
	total := 0
	for entry, i in entries {
		total += len(entry)
		if i > 0 {
			total += 1
		}
	}
	return total
}

@(private)
windows_path_entry_is_git :: proc(part: string) -> bool {
	lower := strings.to_lower(part, context.temp_allocator)
	return strings.has_suffix(lower, `\git\cmd`) || strings.has_suffix(lower, `\git\bin`)
}

// Like capture, but sets the child working directory when non-empty.
@(private)
capture_with_cwd :: proc(
	program: string,
	args: []string,
	cwd: string,
	timeout := 10 * time.Second,
	allocator := context.allocator,
) -> (
	text: string,
	exit_code: int,
	ok: bool,
) {
	r: Process_Registry
	init(&r, allocator)
	defer destroy(&r)
	id := launch(&r, {program = program, args = args, cwd = cwd}) or_return
	builder := strings.builder_make(allocator)
	start := time.now()
	for time.since(start) < timeout {
		chunk := drain(&r, id, allocator) or_return
		if len(chunk) > 0 {
			strings.write_string(&builder, chunk)
			delete(chunk, allocator)
		}
		_, exited, code, found := query(&r, id)
		if found && exited {
			chunk = drain(&r, id, allocator) or_return
			if len(chunk) > 0 {
				strings.write_string(&builder, chunk)
				delete(chunk, allocator)
			}
			return strings.to_string(builder), code, true
		}
		time.sleep(5 * time.Millisecond)
	}
	strings.builder_destroy(&builder)
	return "", -1, false
}
