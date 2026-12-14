package editor

import "core:fmt"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import "clients:acp_client"
import "libs:buffer"
import "libs:git"
import "libs:model"

// What an ACP session offers beyond prompting: answering its permission request without the
// picker, switching modes and models, and completing slash commands in the prompt.

// --- Permission -------------------------------------------------------------------------------

// The session whose permission request acp.permission-* answers: the focused ACP Buffer's when it
// has one, else the first session that is waiting.
@(private)
acp_permission_target :: proc(e: ^Editor) -> ^Acp_Session {
	if session := focused_acp_session(e); session != nil && session.client.permission.active {
		return session
	}
	for &session in e.acp_sessions {
		if session.client.permission.active {
			return &session
		}
	}
	return nil
}

// acp.permission-approve: picks the first `allow*` option of the pending permission request.
acp_permission_approve :: proc(e: ^Editor) -> bool {
	session := acp_permission_target(e)
	if session == nil {
		log_message(e, "acp.permission-approve: no permission request is waiting")
		return false
	}
	for option in session.client.permission.options {
		if strings.has_prefix(option.kind, "allow") {
			acp_permission_answer(e, session, option.id)
			return true
		}
	}
	log_message(e, "acp.permission-approve: the request offers no allow option")
	return false
}

// acp.permission-deny: cancels the pending permission request.
acp_permission_deny :: proc(e: ^Editor) -> bool {
	session := acp_permission_target(e)
	if session == nil {
		log_message(e, "acp.permission-deny: no permission request is waiting")
		return false
	}
	acp_permission_answer(e, session, "")
	return true
}

@(private)
acp_permission_answer :: proc(e: ^Editor, session: ^Acp_Session, option_id: string) {
	acp_client.answer_permission(&session.client, option_id)
	session.permission_shown = false
	if e.picker.open && e.picker.source == .Acp_Permission {
		close_picker(e)
	}
	acp_render(e, session)
}

// --- Modes and models -------------------------------------------------------------------------

// acp.cycle-mode: the agent's next mode.
@(private)
acp_cycle_mode :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil {
		log_message(e, "acp.cycle-mode: not in an ACP buffer")
		return
	}
	id, ok := acp_client.next_mode(&session.client)
	if !ok || !acp_client.set_mode(&session.client, id) {
		log_message(e, "acp.cycle-mode: the agent offers no other mode")
		return
	}
	log_message(e, fmt.tprintf("acp: mode %s", acp_client.choice_name(session.client.modes[:], id)))
	acp_render(e, session)
}

// acp.pick-mode / acp.pick-model: a picker of what the focused session's agent offers.
@(private)
acp_pick_option :: proc(e: ^Editor, source: Picker_Source) {
	session := focused_acp_session(e)
	if session == nil {
		log_message(e, "acp: not in an ACP buffer")
		return
	}
	offered := len(session.client.modes) if source == .Acp_Modes else len(session.client.models)
	if offered == 0 {
		log_message(e, "acp: the agent offers no modes" if source == .Acp_Modes else "acp: the agent offers no models")
		return
	}
	e.acp_picker_session = session.client.process_id
	open_picker(e, source)
}

@(private)
acp_picker_target :: proc(e: ^Editor) -> ^Acp_Session {
	for &session in e.acp_sessions {
		if session.client.process_id == e.acp_picker_session {
			return &session
		}
	}
	return nil
}

@(private)
acp_choice_label :: proc(e: ^Editor, choice: acp_client.Choice, current: bool) -> string {
	name := choice.name if len(choice.name) > 0 else choice.id
	mark := "* " if current else "  "
	if len(choice.description) > 0 {
		return picker_own_printf(e, "%s%s — %s", mark, name, choice.description)
	}
	return picker_own_printf(e, "%s%s", mark, name)
}

@(private)
fill_acp_mode_rows :: proc(e: ^Editor) {
	session := acp_picker_target(e)
	if session == nil {
		return
	}
	for choice, i in session.client.modes {
		append(&e.picker.items, Picker_Row{label = acp_choice_label(e, choice, choice.id == session.client.current_mode), index = i})
	}
}

@(private)
fill_acp_model_rows :: proc(e: ^Editor) {
	session := acp_picker_target(e)
	if session == nil {
		return
	}
	for choice, i in session.client.models {
		append(&e.picker.items, Picker_Row{label = acp_choice_label(e, choice, choice.id == session.client.current_model), index = i})
	}
}

@(private)
select_acp_mode_row :: proc(e: ^Editor, index: int) -> bool {
	session := acp_picker_target(e)
	if session == nil || index < 0 || index >= len(session.client.modes) {
		return false
	}
	ok := acp_client.set_mode(&session.client, session.client.modes[index].id)
	acp_render(e, session)
	return ok
}

@(private)
select_acp_model_row :: proc(e: ^Editor, index: int) -> bool {
	session := acp_picker_target(e)
	if session == nil || index < 0 || index >= len(session.client.models) {
		return false
	}
	ok := acp_client.set_model(&session.client, session.client.models[index].id)
	acp_render(e, session)
	return ok
}

// --- Slash commands ---------------------------------------------------------------------------

// Host-owned slash commands available for every ACP client (Rust `universal_acp_slash_commands`).
@(private)
ACP_HOST_SLASH :: [2]acp_client.Choice {
	{id = "clear", name = "clear", description = "Start a new ACP session"},
	{id = "capabilities", name = "capabilities", description = "Show ACP session capabilities"},
}

// Host commands first, then agent commands whose ids are not already host names.
@(private)
acp_merged_slash_commands :: proc(session: ^Acp_Session) -> []acp_client.Choice {
	out := make([dynamic]acp_client.Choice, 0, 2 + len(session.client.commands), context.temp_allocator)
	for command in ACP_HOST_SLASH {
		append(&out, command)
	}
	for command in session.client.commands {
		host := false
		for h in ACP_HOST_SLASH {
			if strings.equal_fold(command.id, h.id) {
				host = true
				break
			}
		}
		if !host {
			append(&out, command)
		}
	}
	return out[:]
}

// Leading `/token` with no whitespace yet (Rust `acp_slash_completion_query`). False once a space
// or newline appears — the prompt is past slash completion.
@(private)
acp_slash_completion_query :: proc(input: string) -> (prefix: string, ok: bool) {
	if !strings.has_prefix(input, "/") {
		return "", false
	}
	rest := input[1:]
	for r in rest {
		if unicode.is_space(r) {
			return "", false
		}
	}
	return rest, true
}

// The `/command` token the prompt starts with: its bytes [0, end) of the input and the text after
// the slash. False when the prompt does not start with one.
@(private)
acp_slash_token :: proc(input: string) -> (end: int, prefix: string, ok: bool) {
	if !strings.has_prefix(input, "/") {
		return 0, "", false
	}
	end = len(input)
	for r, i in input {
		if unicode.is_space(r) {
			end = i
			break
		}
	}
	return end, input[1:end], true
}

// Session whose ACP input drives an open Acp_Slash / Acp_File picker, or the focused ACP Buffer.
@(private)
acp_input_completion_session :: proc(e: ^Editor) -> ^Acp_Session {
	if e.picker.open && (e.picker.source == .Acp_Slash || e.picker.source == .Acp_File) {
		if session := acp_picker_target(e); session != nil {
			return session
		}
	}
	return focused_acp_session(e)
}

@(private)
acp_close_inline_picker :: proc(e: ^Editor) {
	if e.picker.open && (e.picker.source == .Acp_Slash || e.picker.source == .Acp_File) {
		close_picker(e)
	}
}

// Opens or refreshes slash / @ file pickers while typing in ACP Input (Rust
// `maybe_open_acp_input_completion`). Closes an open inline picker when the input leaves that shape.
maybe_open_acp_slash_picker :: proc(e: ^Editor) -> bool {
	return maybe_open_acp_input_completion(e)
}

maybe_open_acp_input_completion :: proc(e: ^Editor) -> bool {
	session := acp_input_completion_session(e)
	if session == nil || session.section != .Input {
		acp_close_inline_picker(e)
		return false
	}
	input := acp_input(e, session)
	if prefix, ok := acp_slash_completion_query(input); ok {
		_ = prefix
		return acp_open_or_refresh_picker(e, session, .Acp_Slash)
	}
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	cursor := 0
	if target != nil {
		cursor = max(target.text.cursor - session.transcript_len, 0)
	}
	if _, _, _, ok := acp_file_mention_at_cursor(input, cursor); ok {
		return acp_open_or_refresh_picker(e, session, .Acp_File)
	}
	acp_close_inline_picker(e)
	return false
}

// Filter fragment shown next to `>` for inline ACP pickers (typed into the ACP input, not picker.query).
@(private)
acp_inline_picker_query :: proc(e: ^Editor, source: Picker_Source) -> string {
	session := acp_picker_target(e)
	if session == nil {
		return ""
	}
	input := acp_input(e, session)
	#partial switch source {
	case .Acp_File:
		target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
		cursor := len(input)
		if target != nil {
			cursor = max(target.text.cursor - session.transcript_len, 0)
		}
		_, _, query, ok := acp_file_mention_at_cursor(input, cursor)
		return query if ok else ""
	case .Acp_Slash:
		if prefix, ok := acp_slash_completion_query(input); ok {
			return prefix
		}
	}
	return ""
}

@(private)
acp_open_or_refresh_picker :: proc(e: ^Editor, session: ^Acp_Session, source: Picker_Source) -> bool {
	e.acp_picker_session = session.client.process_id
	if e.picker.open && e.picker.source == source {
		workspace := model.active_workspace(&e.model)
		clear_picker_rows(e)
		fill_command_picker_rows(e, workspace, source)
		// Mirror the @/ fragment into picker.query so the `>` line paints what was typed.
		set_picker_query(e, acp_inline_picker_query(e, source))
		return true
	}
	if e.picker.open {
		// Another picker owns the UI; leave it alone (unless swapping slash <-> file).
		if e.picker.source == .Acp_Slash || e.picker.source == .Acp_File {
			close_picker(e)
		} else {
			return false
		}
	}
	open_picker(e, source)
	set_picker_query(e, acp_inline_picker_query(e, source))
	return true
}

// Indices into the merged slash list that start with `prefix` (any case).
@(private)
acp_slash_matches :: proc(session: ^Acp_Session, prefix: string) -> [dynamic]int {
	commands := acp_merged_slash_commands(session)
	matches := make([dynamic]int, context.temp_allocator)
	for command, i in commands {
		if len(prefix) <= len(command.id) && strings.equal_fold(command.id[:len(prefix)], prefix) {
			append(&matches, i)
		}
	}
	return matches
}

// acp.complete-slash: @ mention first (Rust), else completes the prompt's /command.
@(private)
acp_complete_slash :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil {
		log_message(e, "acp.complete-slash: not in an ACP buffer")
		return
	}
	input := acp_input(e, session)
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	cursor := 0
	if target != nil {
		cursor = max(target.text.cursor - session.transcript_len, 0)
	}
	if _, _, query, ok := acp_file_mention_at_cursor(input, cursor); ok {
		_ = query
		_ = acp_open_or_refresh_picker(e, session, .Acp_File)
		return
	}
	_, prefix, found := acp_slash_token(input)
	if !found {
		log_message(e, "acp.complete-slash: the prompt does not start with /")
		return
	}
	matches := acp_slash_matches(session, prefix)
	switch len(matches) {
	case 0:
		log_message(e, fmt.tprintf("acp.complete-slash: no command starts with /%s", prefix))
	case 1:
		acp_apply_slash(e, session, matches[0])
	case:
		_ = acp_open_or_refresh_picker(e, session, .Acp_Slash)
	}
}

@(private)
fill_acp_slash_rows :: proc(e: ^Editor) {
	session := acp_picker_target(e)
	if session == nil {
		return
	}
	commands := acp_merged_slash_commands(session)
	_, prefix, _ := acp_slash_token(acp_input(e, session))
	for i in acp_slash_matches(session, prefix) {
		command := commands[i]
		label := picker_own_printf(e, "/%s — %s", command.id, command.description) if len(command.description) > 0 else picker_own_printf(e, "/%s", command.id)
		append(&e.picker.items, Picker_Row{label = label, index = i})
	}
}

@(private)
select_acp_slash_row :: proc(e: ^Editor, index: int) -> bool {
	session := acp_picker_target(e)
	commands := acp_merged_slash_commands(session) if session != nil else []acp_client.Choice{}
	if session == nil || index < 0 || index >= len(commands) {
		return false
	}
	return acp_apply_slash(e, session, index)
}

// Replaces the prompt's leading `/token` with `/name ` and leaves the cursor after it in Insert.
@(private)
acp_apply_slash :: proc(e: ^Editor, session: ^Acp_Session, index: int) -> bool {
	commands := acp_merged_slash_commands(session)
	if index < 0 || index >= len(commands) {
		return false
	}
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return false
	}
	end, _, found := acp_slash_token(acp_input(e, session))
	if !found {
		return false
	}
	floor := session.transcript_len
	completion := fmt.tprintf("/%s ", commands[index].id)
	buffer.delete_range(&target.text, floor, floor + end)
	buffer.insert(&target.text, floor, completion)
	if model.focused_buffer(&e.model) == target {
		enter_insert(e, &target.text, floor + len(completion))
		session.section = .Input
	}
	acp_close_inline_picker(e)
	return true
}

// Runs host `/clear` / `/capabilities` on send. True when handled (input already cleared).
@(private)
try_run_universal_acp_slash :: proc(e: ^Editor, session: ^Acp_Session, text: string) -> bool {
	end, name, found := acp_slash_token(strings.trim_space(text))
	if !found {
		return false
	}
	_ = end
	switch name {
	case "clear":
		acp_clear_input(e, session)
		acp_close_inline_picker(e)
		acp_new_session(e)
		return true
	case "capabilities":
		acp_clear_input(e, session)
		acp_close_inline_picker(e)
		acp_show_capabilities(e, session)
		return true
	}
	return false
}

@(private)
acp_clear_input :: proc(e: ^Editor, session: ^Acp_Session) {
	if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil {
		n := buffer.length(&target.text)
		buffer.replace_untracked(&target.text, min(session.transcript_len, n), n, "")
	}
	acp_clear_pasted_images(session, e.model.allocator)
}

@(private)
acp_show_capabilities :: proc(e: ^Editor, session: ^Acp_Session) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "ACP capabilities\n")
	fmt.sbprintf(&b, "session/load: %s\n", "yes" if session.client.can_load_session else "no")
	fmt.sbprintf(&b, "session/list: %s\n", "yes" if session.client.can_list_sessions else "no")
	fmt.sbprintf(&b, "modes: %d  models: %d  slash: %d\n", len(session.client.modes), len(session.client.models), len(acp_merged_slash_commands(session)))
	if len(session.client.subagents) == 0 {
		strings.write_string(&b, "subagents: none")
	} else {
		strings.write_string(&b, "subagents:")
		for sub in session.client.subagents {
			fmt.sbprintf(&b, "\n- %s", sub.title)
		}
	}
	append(&session.client.items, acp_client.Item{kind = .Notice})
	item := &session.client.items[len(session.client.items) - 1]
	item.text.allocator = session.client.allocator
	append(&item.text, ..transmute([]u8)strings.to_string(b))
	session.client.changed = true
	acp_render(e, session)
}

// --- @ file mentions --------------------------------------------------------------------------

// `@path` token under `cursor` (byte offset into the ACP input). Query is text after `@` up to the cursor.
@(private)
acp_file_mention_at_cursor :: proc(text: string, cursor_in: int) -> (at, end: int, query: string, ok: bool) {
	pos := clamp(cursor_in, 0, len(text))
	start := pos
	for start > 0 {
		r, size := utf8.decode_last_rune_in_string(text[:start])
		if size <= 0 {
			break
		}
		if unicode.is_space(r) {
			break
		}
		start -= size
	}
	if start >= len(text) || text[start] != '@' {
		return
	}
	if start > 0 {
		r, size := utf8.decode_last_rune_in_string(text[:start])
		if size > 0 && !unicode.is_space(r) {
			return
		}
	}
	end = start + 1
	for end < len(text) {
		r, size := utf8.decode_rune_in_string(text[end:])
		if size <= 0 || unicode.is_space(r) {
			break
		}
		end += size
	}
	if pos < start || pos > end {
		return
	}
	query_end := max(pos, start + 1)
	if query_end > end {
		query_end = end
	}
	return start, end, text[start + 1:query_end], true
}

@(private)
fill_acp_file_rows :: proc(e: ^Editor) {
	session := acp_picker_target(e)
	workspace := model.active_workspace(&e.model)
	if session == nil || workspace == nil || workspace.is_default || len(workspace.root) == 0 {
		return
	}
	input := acp_input(e, session)
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	cursor := len(input)
	if target != nil {
		cursor = max(target.text.cursor - session.transcript_len, 0)
	}
	_, _, query, _ := acp_file_mention_at_cursor(input, cursor)
	query_lower := strings.to_lower(query, context.temp_allocator)
	output, ok := git.command(workspace.root, []string{"ls-files", "-z"}, context.temp_allocator)
	if !ok {
		return
	}
	start := 0
	for i in 0 ..= len(output) {
		at_end := i == len(output)
		if !at_end && output[i] != 0 {
			continue
		}
		rel := output[start:i]
		start = i + 1
		if len(rel) == 0 {
			continue
		}
		if len(query_lower) > 0 {
			rel_lower := strings.to_lower(rel, context.temp_allocator)
			if !strings.contains(rel_lower, query_lower) {
				if at_end {
					break
				}
				continue
			}
		}
		label := strings.clone(rel, e.model.allocator)
		append(&e.picker.owned, label)
		append(&e.picker.items, Picker_Row{label = label, icon = oil_file_icon(rel), path = label, index = 0})
		if at_end {
			break
		}
	}
}

@(private)
select_acp_file_row :: proc(e: ^Editor, row: Picker_Row) -> bool {
	if len(row.path) == 0 || row.line < 0 {
		return true
	}
	session := acp_picker_target(e)
	if session == nil {
		return false
	}
	return acp_insert_file_mention(e, session, row.path)
}

@(private)
acp_insert_file_mention :: proc(e: ^Editor, session: ^Acp_Session, relative_path: string) -> bool {
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return false
	}
	input := acp_input(e, session)
	cursor := max(target.text.cursor - session.transcript_len, 0)
	at, end, _, found := acp_file_mention_at_cursor(input, cursor)
	if !found {
		at = cursor
		end = cursor
	}
	floor := session.transcript_len
	replacement := fmt.tprintf("@%s ", relative_path)
	buffer.delete_range(&target.text, floor + at, floor + end)
	buffer.insert(&target.text, floor + at, replacement)
	if model.focused_buffer(&e.model) == target {
		enter_insert(e, &target.text, floor + at + len(replacement))
		session.section = .Input
	}
	acp_close_inline_picker(e)
	return true
}

@(private)
acp_file_uri :: proc(path: string) -> string {
	slash, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
	if strings.has_prefix(slash, "/") {
		return strings.concatenate({"file://", slash}, context.temp_allocator)
	}
	return strings.concatenate({"file:///", slash}, context.temp_allocator)
}

// --- Pasted images ----------------------------------------------------------------------------

acp_image_mention_token :: proc(id: u64, name: string) -> string {
	return fmt.tprintf("![%s](acp-image:%d)", name, id)
}

acp_clear_pasted_images :: proc(session: ^Acp_Session, allocator := context.allocator) {
	for &image in session.pasted_images {
		delete(image.name, allocator)
		delete(image.mime_type, allocator)
		delete(image.data_b64, allocator)
	}
	delete(session.pasted_images)
	session.pasted_images = {}
	session.next_image_id = 0
}

// Stores `png_or_bytes` as a pasted image and returns the mention token to insert. Caller owns no
// part of the result (temp allocator).
acp_attach_pasted_image :: proc(
	e: ^Editor,
	session: ^Acp_Session,
	name: string,
	mime_type: string,
	data_b64: string,
) -> string {
	id := session.next_image_id
	session.next_image_id += 1
	if session.pasted_images.allocator != e.model.allocator {
		session.pasted_images = make([dynamic]Acp_Pasted_Image, e.model.allocator)
	}
	append(&session.pasted_images, Acp_Pasted_Image {
		id = id,
		name = strings.clone(name, e.model.allocator),
		mime_type = strings.clone(mime_type, e.model.allocator),
		data_b64 = strings.clone(data_b64, e.model.allocator),
	})
	return acp_image_mention_token(id, name)
}

// Splits `text` into ACP prompt blocks: image mentions, `@path` resource links, and plain text.
compose_acp_prompt_blocks :: proc(
	text: string,
	images: []Acp_Pasted_Image,
	workspace_root := "",
	allocator := context.allocator,
) -> []acp_client.Prompt_Block {
	out := make([dynamic]acp_client.Prompt_Block, 0, 4, allocator)
	i := 0
	text_start := 0
	for i < len(text) {
		if text[i] == '!' {
			if end, image, ok := parse_acp_image_mention(text, i, images); ok {
				if i > text_start {
					append(&out, acp_client.Prompt_Block{kind = .Text, text = text[text_start:i]})
				}
				append(&out, acp_client.Prompt_Block {
					kind = .Image,
					text = image.name,
					mime = image.mime_type,
					data_b64 = image.data_b64,
				})
				i = end
				text_start = end
				continue
			}
		}
		at_boundary := i == 0
		if i > 0 {
			prev, _ := utf8.decode_last_rune_in_string(text[:i])
			at_boundary = unicode.is_space(prev)
		}
		if text[i] == '@' && at_boundary {
			if at, end, _, ok := acp_file_mention_at_cursor(text, i + 1); ok && end > at + 1 {
				relative := text[at + 1:end]
				if len(relative) > 0 {
					if at > text_start {
						append(&out, acp_client.Prompt_Block{kind = .Text, text = text[text_start:at]})
					}
					abs := relative if len(workspace_root) == 0 else join_path(workspace_root, relative)
					append(&out, acp_client.Prompt_Block {
						kind = .Resource_Link,
						text = relative,
						uri = acp_file_uri(abs),
					})
					i = end
					text_start = end
					continue
				}
			}
		}
		i += 1
	}
	if text_start < len(text) {
		append(&out, acp_client.Prompt_Block{kind = .Text, text = text[text_start:]})
	}
	if len(out) == 0 {
		append(&out, acp_client.Prompt_Block{kind = .Text, text = text})
	}
	return out[:]
}

@(private)
parse_acp_image_mention :: proc(
	text: string,
	index: int,
	images: []Acp_Pasted_Image,
) -> (
	end: int,
	image: Acp_Pasted_Image,
	ok: bool,
) {
	rest := text[index:]
	if !strings.has_prefix(rest, "![") {
		return
	}
	rest = rest[2:]
	close_name := strings.index_byte(rest, ']')
	if close_name < 0 || close_name + 1 >= len(rest) || !strings.has_prefix(rest[close_name + 1:], "(acp-image:") {
		return
	}
	id_start := close_name + 1 + len("(acp-image:")
	rest_id := rest[id_start:]
	close_paren := strings.index_byte(rest_id, ')')
	if close_paren <= 0 {
		return
	}
	id_text := rest_id[:close_paren]
	id: u64
	for c in id_text {
		if c < '0' || c > '9' {
			return
		}
		id = id * 10 + u64(c - '0')
	}
	for img in images {
		if img.id == id {
			consumed := 2 + close_name + len("](acp-image:") + close_paren + 1
			return index + consumed, img, true
		}
	}
	return
}

// Insert-mode paste of a clipboard image into the focused ACP input. False when not ACP / no image.
acp_paste_image_into_input :: proc(e: ^Editor, name: string, mime_type: string, data_b64: string) -> bool {
	session := focused_acp_session(e)
	if session == nil || e.vim.mode != .Insert {
		return false
	}
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return false
	}
	session.section = .Input
	if e.picker.open && e.picker.source == .Acp_Slash {
		close_picker(e)
	}
	token := acp_attach_pasted_image(e, session, name, mime_type, data_b64)
	input := acp_input(e, session)
	needs_space := len(input) > 0 && input[len(input) - 1] > ' '
	piece := strings.concatenate({token, " "}, context.temp_allocator)
	if needs_space {
		piece = strings.concatenate({" ", token, " "}, context.temp_allocator)
	}
	buffer.type_text(&target.text, piece)
	return true
}

// --- ACP Dock cards ---------------------------------------------------------------------------

// What one ACP Dock card shows.
Acp_Dock_Card :: struct {
	name:   string,
	client: string,
	status: string,
}

// The card of Dock index `dock_index` in the active Workspace; strings live in temp or the Model.
acp_dock_card :: proc(e: ^Editor, dock_index: int) -> (card: Acp_Dock_Card, ok: bool) {
	global, found := acp_dock_session_index(e, dock_index)
	if !found {
		return {}, false
	}
	session := &e.acp_sessions[global]
	card.client = session.client_label
	card.status = acp_dock_status(e, dock_index)
	if mode := acp_client.choice_name(session.client.modes[:], session.client.current_mode); len(mode) > 0 {
		card.status = fmt.tprintf("%s · %s", card.status, mode)
	}
	if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil {
		card.name = target.name
	}
	return card, true
}

// The label the footer shows for `session`: its client, else the Buffer name.
acp_session_label :: proc(e: ^Editor, session: ^Acp_Session) -> string {
	if len(session.client_label) > 0 {
		return session.client_label
	}
	if target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer); target != nil {
		return target.name
	}
	return "agent"
}
