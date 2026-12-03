package lsp_client

import json "core:encoding/json"
import "core:fmt"
import "core:strings"

// Work-done progress surfaced to the editor toast stack (Rust LspNotificationProgress parity).

Progress_Level :: enum u8 {
	Info,
	Success,
	Warning,
	Error,
}

Progress_Track :: struct {
	// Owned token key (string or decimal form of a numeric token).
	token:           string,
	title:           string,
	message:         string,
	has_percentage:  bool,
	percentage:      int,
}

// One begin/report/end update queued for the editor; drained via `take_progress`.
Progress_Notification :: struct {
	token:         string,
	level:         Progress_Level,
	body0:         string,
	body1:         string,
	has_progress:  bool,
	percentage:    int, // -1 = indeterminate while active
	active:        bool,
}

@(private)
progress_token_key :: proc(params: json.Value) -> string {
	args := make([]json.Match_Key_Variant, 1, context.temp_allocator)
	args[0] = "token"
	value, err := json.match(params, ..args)
	if err != nil {
		return ""
	}
	#partial switch v in value {
	case json.String:
		return strings.trim_space(string(v))
	case json.Integer:
		return fmt.tprintf("%d", v)
	case json.Float:
		return fmt.tprintf("%d", i64(v))
	}
	return ""
}

@(private)
progress_optional_text :: proc(root: json.Value, key: string) -> (text: string, present: bool) {
	args := make([]json.Match_Key_Variant, 1, context.temp_allocator)
	args[0] = key
	value, err := json.match(root, ..args)
	if err != nil {
		return "", false
	}
	present = true
	if s, ok := value.(json.String); ok {
		trimmed := strings.trim_space(string(s))
		if len(trimmed) > 0 {
			return trimmed, true
		}
	}
	return "", true
}

@(private)
progress_optional_percentage :: proc(root: json.Value) -> (percentage: int, present: bool) {
	args := make([]json.Match_Key_Variant, 1, context.temp_allocator)
	args[0] = "percentage"
	value, err := json.match(root, ..args)
	if err != nil {
		return 0, false
	}
	present = true
	#partial switch number in value {
	case json.Integer:
		p := int(number)
		if p < 0 {
			p = 0
		} else if p > 100 {
			p = 100
		}
		return p, true
	case json.Float:
		p := int(number)
		if p < 0 {
			p = 0
		} else if p > 100 {
			p = 100
		}
		return p, true
	}
	return 0, true
}

@(private)
progress_find_track :: proc(session: ^Session, token: string) -> (^Progress_Track, int) {
	for &track, i in session.progress_tracks {
		if track.token == token {
			return &track, i
		}
	}
	return nil, -1
}

@(private)
progress_body_lines :: proc(track: Progress_Track) -> (body0, body1: string) {
	title := strings.trim_space(track.title)
	message := strings.trim_space(track.message)
	if len(title) > 0 {
		body0 = title
		if len(message) > 0 && message != title {
			body1 = message
		}
		return
	}
	if len(message) > 0 {
		body0 = message
		return
	}
	body0 = "Working"
	return
}

@(private)
progress_completion_level :: proc(message: string) -> Progress_Level {
	lower := strings.to_lower(message, context.temp_allocator)
	if strings.contains(lower, "fail") || strings.contains(lower, "error") {
		return .Error
	}
	if strings.contains(lower, "warn") {
		return .Warning
	}
	return .Success
}

@(private)
progress_queue :: proc(session: ^Session, note: Progress_Notification) {
	append(&session.progress_notifications, note)
}

@(private)
progress_clone_text :: proc(session: ^Session, text: string) -> string {
	if len(text) == 0 {
		return ""
	}
	return strings.clone(text, session.allocator)
}

@(private)
handle_progress_notification :: proc(session: ^Session, value: json.Value) {
	params_val, params_err := json.match(value, "params")
	if params_err != nil {
		return
	}
	token := progress_token_key(params_val)
	if len(token) == 0 {
		return
	}
	progress_val, value_err := json.match(params_val, "value")
	if value_err != nil {
		return
	}
	kind := json_string(progress_val, "kind")
	switch kind {
	case "begin":
		title, _ := progress_optional_text(progress_val, "title")
		message, _ := progress_optional_text(progress_val, "message")
		percentage, has_pct := progress_optional_percentage(progress_val)
		if existing, idx := progress_find_track(session, token); existing != nil {
			delete(existing.title, session.allocator)
			delete(existing.message, session.allocator)
			existing.title = progress_clone_text(session, title)
			existing.message = progress_clone_text(session, message)
			existing.has_percentage = has_pct
			existing.percentage = percentage if has_pct else 0
			_ = idx
		} else {
			append(
				&session.progress_tracks,
				Progress_Track {
					token = strings.clone(token, session.allocator),
					title = progress_clone_text(session, title),
					message = progress_clone_text(session, message),
					has_percentage = has_pct,
					percentage = percentage if has_pct else 0,
				},
			)
		}
		track, _ := progress_find_track(session, token)
		if track == nil {
			return
		}
		body0, body1 := progress_body_lines(track^)
		pct := -1
		if track.has_percentage {
			pct = track.percentage
		}
		progress_queue(
			session,
			Progress_Notification {
				token = strings.clone(token, session.allocator),
				level = .Info,
				body0 = progress_clone_text(session, body0),
				body1 = progress_clone_text(session, body1),
				has_progress = true,
				percentage = pct,
				active = true,
			},
		)
	case "report":
		track, _ := progress_find_track(session, token)
		if track == nil {
			append(
				&session.progress_tracks,
				Progress_Track{token = strings.clone(token, session.allocator)},
			)
			track, _ = progress_find_track(session, token)
		}
		if track == nil {
			return
		}
		if title, present := progress_optional_text(progress_val, "title"); present {
			delete(track.title, session.allocator)
			track.title = progress_clone_text(session, title)
		}
		if message, present := progress_optional_text(progress_val, "message"); present {
			delete(track.message, session.allocator)
			track.message = progress_clone_text(session, message)
		}
		if percentage, present := progress_optional_percentage(progress_val); present {
			track.has_percentage = true
			track.percentage = percentage
		}
		body0, body1 := progress_body_lines(track^)
		pct := -1
		if track.has_percentage {
			pct = track.percentage
		}
		progress_queue(
			session,
			Progress_Notification {
				token = strings.clone(token, session.allocator),
				level = .Info,
				body0 = progress_clone_text(session, body0),
				body1 = progress_clone_text(session, body1),
				has_progress = true,
				percentage = pct,
				active = true,
			},
		)
	case "end":
		track_ptr, idx := progress_find_track(session, token)
		track: Progress_Track
		if track_ptr != nil {
			track = track_ptr^
			ordered_remove(&session.progress_tracks, idx)
		}
		if message, present := progress_optional_text(progress_val, "message"); present {
			delete(track.message, session.allocator)
			track.message = progress_clone_text(session, message)
		}
		body0, body1 := progress_body_lines(track)
		has_progress := track.has_percentage
		pct := -1
		if has_progress {
			pct = track.percentage
		}
		progress_queue(
			session,
			Progress_Notification {
				token = strings.clone(token, session.allocator),
				level = progress_completion_level(track.message),
				body0 = progress_clone_text(session, body0),
				body1 = progress_clone_text(session, body1),
				has_progress = has_progress,
				percentage = pct,
				active = false,
			},
		)
		delete(track.token, session.allocator)
		delete(track.title, session.allocator)
		delete(track.message, session.allocator)
	}
}

// Hands queued progress updates to the caller; the session forgets them.
take_progress :: proc(session: ^Session, out: ^[dynamic]Progress_Notification) {
	for note in session.progress_notifications {
		body0 := ""
		body1 := ""
		if len(note.body0) > 0 {
			body0 = strings.clone(note.body0, context.temp_allocator)
		}
		if len(note.body1) > 0 {
			body1 = strings.clone(note.body1, context.temp_allocator)
		}
		append(
			out,
			Progress_Notification {
				token = strings.clone(note.token, context.temp_allocator),
				level = note.level,
				body0 = body0,
				body1 = body1,
				has_progress = note.has_progress,
				percentage = note.percentage,
				active = note.active,
			},
		)
	}
	clear_progress_notifications(session)
}

@(private)
clear_progress_notifications :: proc(session: ^Session) {
	for note in session.progress_notifications {
		delete(note.token, session.allocator)
		delete(note.body0, session.allocator)
		delete(note.body1, session.allocator)
	}
	clear(&session.progress_notifications)
}

@(private)
clear_progress_tracks :: proc(session: ^Session) {
	for track in session.progress_tracks {
		delete(track.token, session.allocator)
		delete(track.title, session.allocator)
		delete(track.message, session.allocator)
	}
	clear(&session.progress_tracks)
}
