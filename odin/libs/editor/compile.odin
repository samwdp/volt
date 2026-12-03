package editor

import "core:os"
import "core:strings"
import "libs:model"

// The `compile` Builtin Plugin: run a Workspace's build in a Command Stream Popup.

// model is also an Editor field name, so the Editor struct spells the id type through this alias.
Workspace_Id :: model.Workspace_Id

// The last build command run per Workspace; strings are owned.
Compile_Entry :: struct {
	program: string,
	args:    []string,
}

Build_Command :: struct {
	// File in the Workspace root that selects this build.
	marker:  string,
	program: string,
	args:    []string,
}

// Build commands by root marker, first match wins. Add an entry to support another toolchain.
@(private)
BUILD_COMMANDS := [?]Build_Command {
	{"Cargo.toml", "cargo", {"build"}},
	{"package.json", "npm", {"run", "build"}},
	{"build.ps1", "powershell.exe", {"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "build.ps1"}},
	{"build.cmd", "cmd.exe", {"/c", "build.cmd"}},
	{"build.sh", "/bin/sh", {"build.sh"}},
	{"Makefile", "make", {}},
	{"makefile", "make", {}},
}

// workspace.compile: runs the build command selected by the active Project Workspace's root.
compile_run :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || workspace.is_default || workspace.root == "" {
		log_message(e, "compile needs a Project Workspace")
		return false
	}
	for candidate in BUILD_COMMANDS {
		path := strings.concatenate({workspace.root, "/", candidate.marker}, context.temp_allocator)
		if os.exists(path) {
			return compile_launch(e, workspace, candidate.program, candidate.args)
		}
	}
	log_message(e, strings.concatenate({"compile: no build command for ", workspace.root}, context.temp_allocator))
	return false
}

// workspace.recompile: reruns the last build command of the active Workspace, or compiles when
// none has run yet.
compile_rerun :: proc(e: ^Editor) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if last, found := e.compile_last[workspace.id]; found {
		return compile_launch(e, workspace, last.program, last.args)
	}
	return compile_run(e)
}

@(private)
compile_launch :: proc(e: ^Editor, workspace: ^model.Workspace, program: string, args: []string) -> bool {
	id, launched := launch_external_command(e, program, args, workspace.root)
	if !launched {
		log_message(e, "compile: could not start the build command")
		return false
	}
	compile_watch(e, id, workspace.root)
	remember_compile(e, workspace.id, program, args)
	return true
}

@(private)
remember_compile :: proc(e: ^Editor, id: model.Workspace_Id, program: string, args: []string) {
	// Clone first: program and rgs may be the entry being replaced.
	kept := make([]string, len(args))
	for arg, i in args {
		kept[i] = strings.clone(arg)
	}
	entry := Compile_Entry{strings.clone(program), kept}
	if previous, found := e.compile_last[id]; found {
		free_compile_entry(previous)
	}
	e.compile_last[id] = entry
}

@(private)
free_compile_entry :: proc(entry: Compile_Entry) {
	for arg in entry.args {
		delete(arg)
	}
	delete(entry.args)
	delete(entry.program)
}

@(private)
destroy_compile :: proc(e: ^Editor) {
	for _, entry in e.compile_last {
		free_compile_entry(entry)
	}
	delete(e.compile_last)
}
