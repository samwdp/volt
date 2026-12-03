package editor

import "core:fmt"
import "core:strings"
import "core:time"

@(private)
notification_now_ms :: proc() -> u64 {
	return u64(time.to_unix_nanoseconds(time.now()) / 1_000_000)
}

// Toast stack (Rust NotificationCenter / render_notification_overlay parity).

NOTIFICATION_AUTO_DISMISS_MS :: u64(5_000)
NOTIFICATION_VISIBLE_LIMIT :: 3
NOTIFICATION_MAX_STORED :: 12
NOTIFICATION_MAX_BODY_LINES :: 4

Notification_Severity :: enum u8 {
	Info,
	Success,
	Warning,
	Error,
}

Notification_Progress :: struct {
	has:        bool,
	percentage: int, // -1 = indeterminate while active
}

Shell_Notification :: struct {
	key:         string,
	severity:    Notification_Severity,
	title:       string,
	body_lines:  [dynamic]string,
	progress:    Notification_Progress,
	active:      bool,
	updated_ms:  u64,
	expires_ms:  u64, // 0 = none
	sequence:    u64,
}

Notification_Center :: struct {
	entries:   [dynamic]Shell_Notification,
	revision:  u64,
	next_seq:  u64,
}

Notification_Update :: struct {
	key:        string,
	severity:   Notification_Severity,
	title:      string,
	body_lines: []string,
	progress:   Notification_Progress,
	active:     bool,
}

@(private)
notification_free_entry :: proc(entry: ^Shell_Notification, allocator := context.allocator) {
	delete(entry.key, allocator)
	delete(entry.title, allocator)
	for line in entry.body_lines {
		delete(line, allocator)
	}
	delete(entry.body_lines)
}

notifications_destroy :: proc(center: ^Notification_Center, allocator := context.allocator) {
	for &entry in center.entries {
		notification_free_entry(&entry, allocator)
	}
	delete(center.entries)
	center^ = {}
}

// Upserts a toast by key. Active toasts stay until cleared; inactive ones expire after 5s.
notify :: proc(e: ^Editor, update: Notification_Update) -> bool {
	center := &e.notifications
	alloc := e.model.allocator
	now := notification_now_ms()
	expires: u64 = 0
	if !update.active {
		expires = now + NOTIFICATION_AUTO_DISMISS_MS
	}
	body: [dynamic]string
	body.allocator = alloc
	for line in update.body_lines {
		trimmed := strings.trim_space(line)
		if len(trimmed) == 0 {
			continue
		}
		append(&body, strings.clone(trimmed, alloc))
	}
	for &entry in center.entries {
		if entry.key != update.key {
			continue
		}
		delete(entry.title, alloc)
		for line in entry.body_lines {
			delete(line, alloc)
		}
		clear(&entry.body_lines)
		entry.severity = update.severity
		entry.title = strings.clone(update.title, alloc)
		for line in body {
			append(&entry.body_lines, line)
		}
		delete(body)
		entry.progress = update.progress
		entry.active = update.active
		entry.updated_ms = now
		entry.expires_ms = expires
		entry.sequence = center.next_seq
		center.next_seq += 1
		center.revision += 1
		notifications_trim(center)
		return true
	}
	append(
		&center.entries,
		Shell_Notification {
			key = strings.clone(update.key, alloc),
			severity = update.severity,
			title = strings.clone(update.title, alloc),
			body_lines = body,
			progress = update.progress,
			active = update.active,
			updated_ms = now,
			expires_ms = expires,
			sequence = center.next_seq,
		},
	)
	center.next_seq += 1
	center.revision += 1
	notifications_trim(center)
	return true
}

notification_has_key :: proc(e: ^Editor, key: string) -> bool {
	for entry in e.notifications.entries {
		if entry.key == key {
			return true
		}
	}
	return false
}

// Drops the toast with `key`, if shown. Click dismiss uses this (MVP; action hooks later).
notification_clear :: proc(e: ^Editor, key: string) -> bool {
	center := &e.notifications
	removed := false
	for i := len(center.entries) - 1; i >= 0; i -= 1 {
		if center.entries[i].key != key {
			continue
		}
		notification_free_entry(&center.entries[i], e.model.allocator)
		ordered_remove(&center.entries, i)
		removed = true
	}
	if removed {
		center.revision += 1
	}
	return removed
}

notify_simple :: proc(
	e: ^Editor,
	key: string,
	severity: Notification_Severity,
	title: string,
	body: string = "",
	active := false,
	progress := false,
) {
	lines: []string
	if len(body) > 0 {
		lines = {body}
	}
	prog: Notification_Progress
	if progress {
		prog = {has = true, percentage = -1}
	}
	_ = notify(
		e,
		Notification_Update {
			key = key,
			severity = severity,
			title = title,
			body_lines = lines,
			progress = prog,
			active = active,
		},
	)
}

notifications_prune :: proc(e: ^Editor) -> bool {
	center := &e.notifications
	now := notification_now_ms()
	before := len(center.entries)
	for i := len(center.entries) - 1; i >= 0; i -= 1 {
		entry := &center.entries[i]
		if notification_visible(entry, now) {
			continue
		}
		notification_free_entry(entry, e.model.allocator)
		ordered_remove(&center.entries, i)
	}
	if len(center.entries) != before {
		center.revision += 1
		return true
	}
	return false
}

@(private)
notification_visible :: proc(entry: ^Shell_Notification, now: u64) -> bool {
	if entry.active {
		return true
	}
	return entry.expires_ms == 0 || now <= entry.expires_ms
}

@(private)
notifications_trim :: proc(center: ^Notification_Center) {
	if len(center.entries) <= NOTIFICATION_MAX_STORED {
		return
	}
	// Drop oldest by updated_ms / sequence.
	for len(center.entries) > NOTIFICATION_MAX_STORED {
		oldest := 0
		for i in 1 ..< len(center.entries) {
			a, b := center.entries[i], center.entries[oldest]
			if a.updated_ms < b.updated_ms || (a.updated_ms == b.updated_ms && a.sequence < b.sequence) {
				oldest = i
			}
		}
		notification_free_entry(&center.entries[oldest])
		ordered_remove(&center.entries, oldest)
	}
}

// Visible toasts newest-first, capped (temp slice into center storage — valid until next mutate).
notifications_visible :: proc(e: ^Editor, allocator := context.temp_allocator) -> []^Shell_Notification {
	_ = notifications_prune(e)
	now := notification_now_ms()
	out: [dynamic]^Shell_Notification
	out.allocator = allocator
	for &entry in e.notifications.entries {
		if notification_visible(&entry, now) {
			append(&out, &entry)
		}
	}
	// Sort: active first, then newer updated_ms, then sequence.
	for i in 1 ..< len(out) {
		j := i
		for j > 0 {
			a, b := out[j - 1], out[j]
			swap := false
			if a.active != b.active {
				swap = !a.active && b.active
			} else if a.updated_ms != b.updated_ms {
				swap = a.updated_ms < b.updated_ms
			} else {
				swap = a.sequence < b.sequence
			}
			if !swap {
				break
			}
			out[j - 1], out[j] = b, a
			j -= 1
		}
	}
	if len(out) > NOTIFICATION_VISIBLE_LIMIT {
		resize(&out, NOTIFICATION_VISIBLE_LIMIT)
	}
	return out[:]
}

notification_status_text :: proc(entry: ^Shell_Notification) -> string {
	if !entry.active || !entry.progress.has {
		return ""
	}
	if entry.progress.percentage >= 0 {
		return fmt.tprintf("%d%%", entry.progress.percentage)
	}
	return "Working"
}

notification_severity_token :: proc(severity: Notification_Severity) -> string {
	switch severity {
	case .Info:
		return "ui.notification.info"
	case .Success:
		return "ui.notification.success"
	case .Warning:
		return "ui.notification.warning"
	case .Error:
		return "ui.notification.error"
	}
	return "ui.notification.info"
}
