package editor

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "libs:model"

// Project launch configs live in `.volt/debug.json` (same shape as the Rust editor). History is
// process-local. Language-specific compile steps hang off the config's `compile` field — never
// hard-coded inside the start pipeline.

PROJECT_DEBUG_CONFIG_PATH :: ".volt/debug.json"
DEBUG_START_HISTORY_LIMIT :: 16

Debug_Request_Kind :: enum {
	Launch,
	Attach,
}

Debug_Config_Source :: enum {
	Project,
	Inferred,
	History,
	Command_Line,
}

Debug_Configuration :: struct {
	name:            string,
	request:         Debug_Request_Kind,
	program:         string,
	cwd:             string,
	args:            []string,
	adapter_id:      string,
	compile_command: string,
	process_id:      int,
}

Debug_Config_Candidate :: struct {
	configuration: Debug_Configuration,
	source:        Debug_Config_Source,
}

Debug_Start_Record :: struct {
	adapter_id:    string,
	adapter_args:  []string,
	configuration: Debug_Configuration,
}

@(private)
debug_config_free :: proc(c: Debug_Configuration, allocator := context.allocator) {
	delete(c.name, allocator)
	delete(c.program, allocator)
	delete(c.cwd, allocator)
	for arg in c.args {
		delete(arg, allocator)
	}
	delete(c.args, allocator)
	delete(c.adapter_id, allocator)
	delete(c.compile_command, allocator)
}

@(private)
debug_config_clone :: proc(c: Debug_Configuration, allocator := context.allocator) -> Debug_Configuration {
	args := make([]string, len(c.args), allocator)
	for arg, i in c.args {
		args[i] = strings.clone(arg, allocator)
	}
	return {
		name            = strings.clone(c.name, allocator),
		request         = c.request,
		program         = strings.clone(c.program, allocator),
		cwd             = strings.clone(c.cwd, allocator),
		args            = args,
		adapter_id      = strings.clone(c.adapter_id, allocator),
		compile_command = strings.clone(c.compile_command, allocator),
		process_id      = c.process_id,
	}
}

@(private)
debug_record_free :: proc(r: Debug_Start_Record, allocator := context.allocator) {
	delete(r.adapter_id, allocator)
	for arg in r.adapter_args {
		delete(arg, allocator)
	}
	delete(r.adapter_args, allocator)
	debug_config_free(r.configuration, allocator)
}

@(private)
debug_history_record :: proc(e: ^Editor, adapter_id: string, adapter_args: []string, configuration: Debug_Configuration) {
	allocator := e.model.allocator
	record := Debug_Start_Record {
		adapter_id    = strings.clone(adapter_id, allocator),
		adapter_args  = make([]string, len(adapter_args), allocator),
		configuration = debug_config_clone(configuration, allocator),
	}
	for arg, i in adapter_args {
		record.adapter_args[i] = strings.clone(arg, allocator)
	}
	// Dedupe identical adapter+name at the front.
	kept := make([dynamic]Debug_Start_Record, 0, len(e.debug.history) + 1, allocator)
	append(&kept, record)
	for existing in e.debug.history {
		same := existing.adapter_id == record.adapter_id &&
			existing.configuration.name == record.configuration.name
		if same {
			debug_record_free(existing, allocator)
			continue
		}
		append(&kept, existing)
	}
	delete(e.debug.history)
	e.debug.history = kept
	for len(e.debug.history) > DEBUG_START_HISTORY_LIMIT {
		last := pop(&e.debug.history)
		debug_record_free(last, allocator)
	}
	if e.debug.last_config_owned {
		debug_config_free(e.debug.last_config, allocator)
	}
	e.debug.last_config = debug_config_clone(configuration, allocator)
	e.debug.last_config_owned = true
}

// Loads `.volt/debug.json` under the active workspace root (empty slice when missing).
debug_load_project_configs :: proc(e: ^Editor, allocator := context.allocator) -> []Debug_Configuration {
	workspace := model.active_workspace(&e.model)
	if workspace == nil || len(workspace.root) == 0 {
		return {}
	}
	path := filepath.join({workspace.root, PROJECT_DEBUG_CONFIG_PATH}, context.temp_allocator) or_else ""
	data, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return {}
	}
	value, err := json.parse(data, allocator = context.temp_allocator)
	if err != nil {
		log_message(e, fmt.tprintf("debug: cannot parse %s", path))
		return {}
	}
	root, is_obj := value.(json.Object)
	if !is_obj {
		return {}
	}
	configs_val, has := root["configurations"]
	if !has {
		return {}
	}
	arr, is_arr := configs_val.(json.Array)
	if !is_arr {
		return {}
	}
	out := make([dynamic]Debug_Configuration, 0, len(arr), allocator)
	for entry in arr {
		obj, entry_ok := entry.(json.Object)
		if !entry_ok {
			continue
		}
		name := json_obj_string(obj, "name")
		if len(name) == 0 {
			continue
		}
		request_text := strings.to_lower(json_obj_string(obj, "request"), context.temp_allocator)
		request: Debug_Request_Kind = .Launch
		if request_text == "attach" {
			request = .Attach
		}
		program := json_obj_string(obj, "program")
		cwd := json_obj_string(obj, "cwd")
		if len(cwd) == 0 {
			cwd = workspace.root
		} else if !filepath.is_abs(cwd) {
			cwd = filepath.join({workspace.root, cwd}, context.temp_allocator) or_else cwd
		}
		if len(program) > 0 && !filepath.is_abs(program) {
			program = filepath.join({workspace.root, program}, context.temp_allocator) or_else program
		}
		args_val, has_args := obj["args"]
		args: []string
		if has_args {
			if args_arr, args_ok := args_val.(json.Array); args_ok {
				list := make([dynamic]string, 0, len(args_arr), allocator)
				for a in args_arr {
					if s, s_ok := a.(json.String); s_ok {
						append(&list, strings.clone(string(s), allocator))
					}
				}
				args = list[:]
			}
		}
		append(
			&out,
			Debug_Configuration {
				name            = strings.clone(name, allocator),
				request         = request,
				program         = strings.clone(program, allocator),
				cwd             = strings.clone(cwd, allocator),
				args            = args,
				adapter_id      = strings.clone(json_obj_string(obj, "adapter"), allocator),
				compile_command = strings.clone(json_obj_string(obj, "compile"), allocator),
				process_id      = json_obj_int(obj, "processId"),
			},
		)
	}
	return out[:]
}

@(private)
json_obj_string :: proc(obj: json.Object, key: string) -> string {
	v, ok := obj[key]
	if !ok {
		return ""
	}
	s, is_str := v.(json.String)
	return string(s) if is_str else ""
}

@(private)
json_obj_int :: proc(obj: json.Object, key: string) -> int {
	v, ok := obj[key]
	if !ok {
		return 0
	}
	#partial switch n in v {
	case json.Integer:
		return int(n)
	case json.Float:
		return int(n)
	case json.String:
		parsed, parse_ok := strconv.parse_int(string(n))
		return parsed if parse_ok else 0
	}
	return 0
}

// Infers a single launch config from the focused file (Python / C# / native executable heuristic).
debug_infer_config :: proc(e: ^Editor, allocator := context.allocator) -> (Debug_Configuration, bool) {
	workspace := model.active_workspace(&e.model)
	b := model.focused_buffer(&e.model)
	if workspace == nil || b == nil || b.kind != .File || len(b.path) == 0 {
		return {}, false
	}
	cwd := workspace.root
	if len(cwd) == 0 {
		cwd = filepath.dir(b.path)
	}
	adapter_id := ""
	if debug_is_csharp_source(b.path) || debug_is_dotnet_assembly(b.path) {
		if launch := debug_resolve_adapter_id("sharpdbg"); launch.ok {
			adapter_id = "sharpdbg"
		} else {
			adapter_id = "netcoredbg"
		}
	}
	return Debug_Configuration {
			name       = strings.clone(filepath.base(b.path), allocator),
			request    = .Launch,
			program    = strings.clone(b.path, allocator),
			cwd        = strings.clone(cwd, allocator),
			adapter_id = strings.clone(adapter_id, allocator),
		}, true
}

// Builds picker rows: project configs, then history, then an inferred row when possible.
debug_collect_candidates :: proc(e: ^Editor, allocator := context.allocator) -> []Debug_Config_Candidate {
	out := make([dynamic]Debug_Config_Candidate, allocator)
	for cfg in debug_load_project_configs(e, allocator) {
		append(&out, Debug_Config_Candidate{configuration = cfg, source = .Project})
	}
	for record in e.debug.history {
		append(
			&out,
			Debug_Config_Candidate {
				configuration = debug_config_clone(record.configuration, allocator),
				source        = .History,
			},
		)
	}
	if inferred, ok := debug_infer_config(e, allocator); ok {
		append(&out, Debug_Config_Candidate{configuration = inferred, source = .Inferred})
	}
	return out[:]
}

debug_config_source_label :: proc(source: Debug_Config_Source) -> string {
	switch source {
	case .Project:
		return "project"
	case .Inferred:
		return "inferred"
	case .History:
		return "recent"
	case .Command_Line:
		return "command"
	}
	return ""
}
