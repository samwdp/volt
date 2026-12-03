package editor

import "core:strings"
import "libs:input"
import "libs:model"

// Dot repeat (`.`) and macros (`q{reg}` … `q`, `@{reg}`, `@@`) share one mechanism: the input
// events that made a change are recorded and replayed through `handle_input`, so a replay runs
// exactly the commands, counts, pending characters and Insert-mode text the user typed.

MACRO_REGISTERS :: 26

Recorder :: struct {
	// Events of the command in progress (owned texts); kept as `last_change` if it edited text.
	current:      [dynamic]input.Event,
	active:       bool,
	start_gen:    u64,
	start_buffer: model.Buffer_Id,
	// Events of the last completed change (owned texts).
	last_change:  [dynamic]input.Event,
	// Macro being recorded (0 = none, else 'a'..'z') and every macro's events (owned texts).
	macro_reg:    rune,
	macros:       [MACRO_REGISTERS][dynamic]input.Event,
	last_played:  rune,
	// The pending register character starts a playback (`@`) rather than a recording (`q`).
	play_pending: bool,
	// Nesting depth of replays; recording is off while replaying.
	replaying:    int,
}

// Wraps one input event: records it for dot repeat and macros.
@(private)
record_before :: proc(e: ^Editor, event: input.Event) {
	r := &e.recorder
	if r.replaying > 0 {
		return
	}
	if r.macro_reg != 0 {
		append(&r.macros[r.macro_reg - 'a'], clone_event(event))
	}
	if !r.active {
		focused := model.focused_buffer(&e.model)
		if focused == nil || !vim_idle(e) || e.vim.mode != .Normal {
			return
		}
		// Printable keys reach Normal mode as text, others as chords. `.` itself, `q` and `@`
		// never start the change to repeat.
		key: rune
		switch ev in event {
		case input.Chord:
			if ev.mods == {} {
				key = ev.key
			}
		case input.Text:
			if len(ev.text) == 1 {
				key = rune(ev.text[0])
			}
		}
		if key == '.' || key == 'q' || key == '@' {
			return
		}
		r.active = true
		r.start_gen = focused.text.edit_gen
		r.start_buffer = focused.id
		clear_events(&r.current)
	}
	append(&r.current, clone_event(event))
}

// After the event: a command that finished back in idle Normal mode and edited its Buffer becomes
// the change `.` repeats; anything else is forgotten.
@(private)
record_after :: proc(e: ^Editor) {
	r := &e.recorder
	if r.replaying > 0 || !r.active || !vim_idle(e) || e.vim.mode != .Normal {
		return
	}
	r.active = false
	focused := model.focused_buffer(&e.model)
	edited := focused != nil && focused.id == r.start_buffer && focused.text.edit_gen != r.start_gen
	replayed := e.last_command == "vim.repeat-change" || e.last_command == "vim.start-macro-playback"
	if edited && !replayed && e.last_command != "vim.undo" && e.last_command != "vim.redo" {
		clear_events(&r.last_change)
		r.last_change, r.current = r.current, r.last_change
	} else {
		clear_events(&r.current)
	}
}

// No count, operator, awaited character or half-typed key sequence.
@(private)
vim_idle :: proc(e: ^Editor) -> bool {
	return(
		e.vim.pending_kind == .None &&
		e.vim.operator == .None &&
		e.vim.pending_count == 0 &&
		e.vim.count == 0 \
	)
}

// `.`: replays the last change (`3.` replays it three times).
@(private)
repeat_change :: proc(e: ^Editor) {
	r := &e.recorder
	if len(r.last_change) == 0 || r.replaying > 0 {
		return
	}
	replay(e, r.last_change[:])
}

// `q`: stops a running macro recording, or waits for the register to record into.
@(private)
macro_record_toggle :: proc(e: ^Editor) {
	r := &e.recorder
	if r.macro_reg != 0 {
		events := &r.macros[r.macro_reg - 'a']
		// Drop the `q` chord that ended the recording (it was recorded before it ran).
		if len(events) > 0 {
			input.destroy_event(&events[len(events) - 1])
			pop(events)
		}
		r.macro_reg = 0
		return
	}
	r.play_pending = false
	e.vim.pending_kind = .Macro_Register
}

// `@`: waits for the register to play.
@(private)
macro_playback_start :: proc(e: ^Editor) {
	e.recorder.play_pending = true
	e.vim.pending_kind = .Macro_Register
}

// The register character after `q` or `@`.
@(private)
macro_register :: proc(e: ^Editor, reg: rune) {
	r := &e.recorder
	reg := reg
	if r.play_pending {
		r.play_pending = false
		if reg == '@' {
			reg = r.last_played
		}
		if reg < 'a' || reg > 'z' || r.replaying > 0 {
			return
		}
		r.last_played = reg
		replay(e, r.macros[reg - 'a'][:])
		return
	}
	if reg >= 'A' && reg <= 'Z' {
		reg += 'a' - 'A'
	}
	if reg < 'a' || reg > 'z' {
		return
	}
	clear_events(&r.macros[reg - 'a'])
	r.macro_reg = reg
}

// Statusline hint while a macro records.
macro_recording :: proc(e: ^Editor) -> (reg: rune, ok: bool) {
	return e.recorder.macro_reg, e.recorder.macro_reg != 0
}

@(private)
replay :: proc(e: ^Editor, events: []input.Event) {
	r := &e.recorder
	// Copy first: replayed commands may record a new change into the source array.
	copies := make([]input.Event, len(events), context.temp_allocator)
	for event, i in events {
		copies[i] = event
	}
	r.replaying += 1
	defer r.replaying -= 1
	for event in copies {
		handle_input(e, event)
	}
}

@(private)
clone_event :: proc(event: input.Event) -> input.Event {
	if text, is_text := event.(input.Text); is_text {
		return input.Text{text = strings.clone(text.text)}
	}
	return event
}

@(private)
clear_events :: proc(events: ^[dynamic]input.Event) {
	for &event in events {
		input.destroy_event(&event)
	}
	clear(events)
}

@(private)
recorder_destroy :: proc(e: ^Editor) {
	r := &e.recorder
	clear_events(&r.current)
	clear_events(&r.last_change)
	delete(r.current)
	delete(r.last_change)
	for &events in r.macros {
		clear_events(&events)
		delete(events)
	}
}
