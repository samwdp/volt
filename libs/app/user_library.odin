package app

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:editor"
import "libs:host"
import "libs:settings"
import "libs:syntax"

// Stages `built_path`, loads it, and swaps it into the running App. On load failure the previous
// library stays mapped. Caller owns nothing; `built_path` may be the rebuild artifact beside the exe.
replace_user_library_from_path :: proc(a: ^App, built_path: string) -> (ok: bool, message: string) {
	previous_staged := strings.clone(a.last_staged_user_library, context.temp_allocator)
	staged, staged_ok := host.stage_user_library(built_path)
	if !staged_ok {
		return false, fmt.tprintf("could not stage User Library from %s", built_path)
	}
	if parent := filepath.dir(staged); parent != "" {
		keep := make([dynamic]string, context.temp_allocator)
		append(&keep, staged)
		if previous_staged != "" {
			append(&keep, previous_staged)
		}
		host.prune_stale_staged_user_libraries(parent, keep[:])
	}

	next, load_err := host.load(staged)
	if load_err != nil {
		delete(staged)
		_ = os.remove(staged)
		return false, host.load_error_message(load_err, context.temp_allocator)
	}

	opt_ins := snapshot_opt_in_packages(a, context.temp_allocator)

	// Drop views into the old DLL before unload.
	syntax.destroy(&a.editor.syntax)
	a.editor.syntax = {}
	editor.set_snippets(&a.editor, nil)
	host.registry_destroy(&a.plugins)
	host.unload(&a.user)

	a.user = next
	delete(a.last_staged_user_library)
	a.last_staged_user_library = staged

	if reg_err := host.register_packages(&a.plugins, a.user.packages); reg_err != nil {
		return false, fmt.tprintf("User Library packages failed to register: %v", reg_err)
	}
	for name in opt_ins {
		_ = host.activate_package(&a.plugins, a.user.packages, name)
	}
	apply_user_library(a, "")
	return true, fmt.tprintf("Loaded runtime library from staged copy `%s`.", staged)
}

// Reloads from the freshest candidate: last staged build artifact beside the exe, override path,
// then `<exe>/user.dll`. Stages a new copy before mapping.
reload_user_library :: proc(a: ^App) -> (ok: bool, message: string) {
	candidates := user_library_reload_candidates(a, context.temp_allocator)
	last_err := "no runtime user library candidate found"
	for path in candidates {
		if !os.exists(path) || os.is_dir(path) {
			continue
		}
		// Prefer the on-disk build artifact over a previously staged copy of the same tree:
		// when reloading after an external rebuild, path is usually `<exe>/user.dll`.
		ok, message = replace_user_library_from_path(a, path)
		if ok {
			return true, message
		}
		last_err = message
	}
	return false, last_err
}

@(private)
user_library_reload_candidates :: proc(a: ^App, allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	if a.user_library_source != "" {
		append(&out, a.user_library_source)
	}
	if env, found := os.lookup_env("VOLT_USER_LIBRARY", context.temp_allocator); found && env != "" {
		append(&out, strings.clone(env, allocator))
	}
	append(&out, sibling_path(host.USER_LIBRARY_FILE))
	return out[:]
}

// Applies packages, snippets, syntax and the user.loaded hook for the currently mapped library.
@(private)
apply_user_library :: proc(a: ^App, grammar_dir := "") {
	editor.install_plugins(&a.editor, &a.plugins)
	editor.set_snippets(&a.editor, a.user.snippets)
	if a.user.has_markdown_pretty {
		editor.set_markdown_pretty_config(&a.editor, a.user.markdown_pretty)
	}
	editor.emit_hook(&a.editor, USER_LOADED_HOOK)
	if len(a.user.languages) > 0 {
		runtime_path := sibling_path(TREE_SITTER_RUNTIME)
		defer delete(runtime_path)
		grammars := grammar_dir != "" ? strings.clone(grammar_dir) : settings.grammars_dir()
		defer delete(grammars)
		queries := filepath.join(
			{settings.assets_dir(context.temp_allocator), "grammars", "queries"},
			context.temp_allocator,
		) or_else ""
		editor.set_syntax(&a.editor, runtime_path, grammars, queries, a.user.languages, a.user.themes)
	}
	theme_loaded(a)
}

// Opt-in packages currently active (not auto_load in the live library list).
@(private)
snapshot_opt_in_packages :: proc(a: ^App, allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	for active in a.plugins.packages {
		auto := false
		for p in a.user.packages {
			if string(p.name) == active {
				auto = p.auto_load
				break
			}
		}
		if !auto {
			append(&out, strings.clone(active, allocator))
		}
	}
	return out[:]
}

// Stages `path` for a long-lived load. On failure returns the original path (caller still owns it).
@(private)
stage_for_startup :: proc(path: string, allocator := context.allocator) -> (staged: string, owned: bool) {
	if staged_path, ok := host.stage_user_library(path, allocator); ok {
		return staged_path, true
	}
	return path, false
}

// `<exe>/user` when that directory exists (shipped User Source Tree).
resolve_default_user_workspace :: proc(allocator := context.allocator) -> (root: string, ok: bool) {
	dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil {
		return "", false
	}
	for ancestor := dir; len(ancestor) > 0; {
		candidate, _ := filepath.join({ancestor, "user"}, context.temp_allocator)
		if os.exists(candidate) && os.is_dir(candidate) {
			sdk_path, _ := filepath.join({candidate, "sdk", "sdk.odin"}, context.temp_allocator)
			if os.exists(sdk_path) {
				return strings.clone(candidate, allocator), true
			}
		}
		parent := filepath.dir(ancestor)
		if parent == ancestor {
			break
		}
		ancestor = parent
	}
	fallback, _ := filepath.join({dir, "user"}, context.temp_allocator)
	if os.exists(fallback) && os.is_dir(fallback) {
		return strings.clone(fallback, allocator), true
	}
	return "", false
}

@(private)
editor_reload_user_library_cb :: proc(data: rawptr) -> bool {
	a := (^App)(data)
	ok, message := reload_user_library(a)
	if ok {
		editor.notify_simple(&a.editor, "user-library", .Info, "User library hot-reloaded", message)
		editor.log_message(&a.editor, message)
	} else {
		editor.notify_simple(&a.editor, "user-library", .Error, "User library reload failed", message)
		editor.log_message(&a.editor, message)
	}
	return ok
}

// True when `root` is a User Library package root or an Odin tree that builds user.dll.
is_user_library_workspace :: proc(root: string) -> bool {
	if len(root) == 0 {
		return false
	}
	sdk_here, _ := filepath.join({root, "sdk", "sdk.odin"}, context.temp_allocator)
	if os.exists(sdk_here) {
		return true
	}
	sdk_user, _ := filepath.join({root, "user", "sdk", "sdk.odin"}, context.temp_allocator)
	return os.exists(sdk_user)
}

// Built artifact path for a user-library workspace compile, if one exists on disk.
built_user_library_path :: proc(root: string, allocator := context.allocator) -> (path: string, ok: bool) {
	sdk_here, _ := filepath.join({root, "sdk", "sdk.odin"}, context.temp_allocator)
	if os.exists(sdk_here) {
		parent := filepath.dir(root)
		candidate, _ := filepath.join({parent, host.USER_LIBRARY_FILE}, allocator)
		return candidate, os.exists(candidate) && !os.is_dir(candidate)
	}
	candidate, _ := filepath.join({root, "build", host.USER_LIBRARY_FILE}, allocator)
	return candidate, os.exists(candidate) && !os.is_dir(candidate)
}

@(private)
editor_hot_reload_after_compile_cb :: proc(data: rawptr, workspace_root: string) -> bool {
	a := (^App)(data)
	if !is_user_library_workspace(workspace_root) {
		return false
	}
	built, found := built_user_library_path(workspace_root)
	if !found {
		editor.log_message(&a.editor, "compile: finished but no user library artifact to hot-reload")
		return false
	}
	defer delete(built)
	ok, message := replace_user_library_from_path(a, built)
	if ok {
		editor.notify_simple(&a.editor, "user-library", .Info, "User library hot-reloaded", message)
		editor.log_message(&a.editor, "── ✓ User library hot-reloaded ──")
		editor.log_message(&a.editor, message)
	} else {
		editor.notify_simple(&a.editor, "user-library", .Error, "User library hot-reload failed", message)
		editor.log_message(&a.editor, message)
	}
	return ok
}
