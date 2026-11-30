package editor

import "core:fmt"
import "core:strings"
import "core:unicode"
import "clients:acp_client"
import "libs:buffer"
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

// Session whose ACP input drives an open Acp_Slash picker, or the focused ACP Buffer.
@(private)
acp_slash_session :: proc(e: ^Editor) -> ^Acp_Session {
	if e.picker.open && e.picker.source == .Acp_Slash {
		if session := acp_picker_target(e); session != nil {
			return session
		}
	}
	return focused_acp_session(e)
}

// Opens or refreshes the slash-command picker while the ACP input is a bare `/token` (Rust
// `maybe_open_acp_input_completion`). Closes an open Acp_Slash picker when the input leaves that
// shape. True when a picker was opened or refreshed.
maybe_open_acp_slash_picker :: proc(e: ^Editor) -> bool {
	session := acp_slash_session(e)
	if session == nil || session.section != .Input {
		if e.picker.open && e.picker.source == .Acp_Slash {
			close_picker(e)
		}
		return false
	}
	if len(session.client.commands) == 0 {
		if e.picker.open && e.picker.source == .Acp_Slash {
			close_picker(e)
		}
		return false
	}
	prefix, ok := acp_slash_completion_query(acp_input(e, session))
	if !ok {
		if e.picker.open && e.picker.source == .Acp_Slash {
			close_picker(e)
		}
		return false
	}
	_ = prefix
	e.acp_picker_session = session.client.process_id
	if e.picker.open && e.picker.source == .Acp_Slash {
		workspace := model.active_workspace(&e.model)
		clear_picker_rows(e)
		fill_command_picker_rows(e, workspace, .Acp_Slash)
		refilter_picker(e)
		return true
	}
	if e.picker.open {
		// Another picker owns the UI; leave it alone.
		return false
	}
	open_picker(e, .Acp_Slash)
	return true
}

// Indices of the agent's slash commands starting with `prefix` (any case).
@(private)
acp_slash_matches :: proc(session: ^Acp_Session, prefix: string) -> [dynamic]int {
	matches := make([dynamic]int, context.temp_allocator)
	for command, i in session.client.commands {
		if len(prefix) <= len(command.id) && strings.equal_fold(command.id[:len(prefix)], prefix) {
			append(&matches, i)
		}
	}
	return matches
}

// acp.complete-slash: completes the `/command` the prompt starts with. One match is completed at
// once; several open a picker of them.
@(private)
acp_complete_slash :: proc(e: ^Editor) {
	session := focused_acp_session(e)
	if session == nil {
		log_message(e, "acp.complete-slash: not in an ACP buffer")
		return
	}
	_, prefix, found := acp_slash_token(acp_input(e, session))
	if !found {
		log_message(e, "acp.complete-slash: the prompt does not start with /")
		return
	}
	if len(session.client.commands) == 0 {
		log_message(e, "acp.complete-slash: the agent offers no slash commands")
		return
	}
	matches := acp_slash_matches(session, prefix)
	switch len(matches) {
	case 0:
		log_message(e, fmt.tprintf("acp.complete-slash: no command starts with /%s", prefix))
	case 1:
		acp_apply_slash(e, session, matches[0])
	case:
		e.acp_picker_session = session.client.process_id
		open_picker(e, .Acp_Slash)
	}
}

@(private)
fill_acp_slash_rows :: proc(e: ^Editor) {
	session := acp_picker_target(e)
	if session == nil {
		return
	}
	_, prefix, _ := acp_slash_token(acp_input(e, session))
	for i in acp_slash_matches(session, prefix) {
		command := session.client.commands[i]
		label := picker_own_printf(e, "/%s — %s", command.id, command.description) if len(command.description) > 0 else picker_own_printf(e, "/%s", command.id)
		append(&e.picker.items, Picker_Row{label = label, index = i})
	}
}

@(private)
select_acp_slash_row :: proc(e: ^Editor, index: int) -> bool {
	session := acp_picker_target(e)
	if session == nil || index < 0 || index >= len(session.client.commands) {
		return false
	}
	return acp_apply_slash(e, session, index)
}

// Replaces the prompt's leading `/token` with `/name ` and leaves the cursor after it in Insert.
@(private)
acp_apply_slash :: proc(e: ^Editor, session: ^Acp_Session, index: int) -> bool {
	target := model.find_buffer(acp_workspace(e, session.workspace), session.buffer)
	if target == nil {
		return false
	}
	end, _, found := acp_slash_token(acp_input(e, session))
	if !found {
		return false
	}
	floor := session.transcript_len
	completion := fmt.tprintf("/%s ", session.client.commands[index].id)
	buffer.delete_range(&target.text, floor, floor + end)
	buffer.insert(&target.text, floor, completion)
	if model.focused_buffer(&e.model) == target {
		enter_insert(e, &target.text, floor + len(completion))
		session.section = .Input
	}
	if e.picker.open && e.picker.source == .Acp_Slash {
		close_picker(e)
	}
	return true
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

// Splits `text` into ACP prompt blocks, swapping `![name](acp-image:id)` mentions for Image blocks.
compose_acp_prompt_blocks :: proc(
	text: string,
	images: []Acp_Pasted_Image,
	allocator := context.allocator,
) -> []acp_client.Prompt_Block {
	out := make([dynamic]acp_client.Prompt_Block, 0, 4, allocator)
	i := 0
	text_start := 0
	for i < len(text) {
		if text[i] == '!' {
			if end, image, ok := parse_acp_image_mention(text, i, images); ok {
				if end_text := i; end_text > text_start {
					append(&out, acp_client.Prompt_Block{kind = .Text, text = text[text_start:end_text]})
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

// The card of session `index`; the strings live in the temp allocator or the Model.
acp_dock_card :: proc(e: ^Editor, index: int) -> (card: Acp_Dock_Card, ok: bool) {
	if index < 0 || index >= len(e.acp_sessions) {
		return {}, false
	}
	session := &e.acp_sessions[index]
	card.client = session.client_label
	card.status = acp_dock_status(e, index)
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
