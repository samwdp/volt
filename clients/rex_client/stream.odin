package rex_client

import "core:bytes"
import "core:fmt"
import "core:strconv"
import "core:strings"

// Pieces from a Rex terminal data stream after Ghostty snapshot restore (or skipped).
Stream_Piece :: union {
	Stream_Output,
	Stream_Message,
}

Stream_Output :: struct {
	bytes: []u8,
}

Stream_Message_Kind :: enum {
	Unknown,
	Resize,
	Theme,
	Child_Exited,
}

Stream_Message :: struct {
	kind:      Stream_Message_Kind,
	cols:      int,
	rows:      int,
	exit_code: int,
}

// Filters Rex APC messages (`ESC _ rex1;<nonce>;{json} ESC \`) out of a PTY byte stream
// and optionally skips a leading Ghostty snapshot (`GHOSTSNP…`).
Stream_Filter :: struct {
	nonce:         u64,
	skip_snapshot: bool,
	snapshot_done: bool,
	snapshot_buf:  [dynamic]u8,
	pending:       [dynamic]u8,
}

init_filter :: proc(f: ^Stream_Filter, nonce: u64, skip_snapshot: bool, allocator := context.allocator) {
	f^ = {
		nonce         = nonce,
		skip_snapshot = skip_snapshot,
		snapshot_done = !skip_snapshot,
	}
	f.snapshot_buf.allocator = allocator
	f.pending.allocator = allocator
}

destroy_filter :: proc(f: ^Stream_Filter) {
	delete(f.snapshot_buf)
	delete(f.pending)
	f^ = {}
}

// Feeds raw stream bytes. Invokes `on_piece` for each output chunk or Rex message.
// `on_piece` must not retain Output.bytes beyond the callback.
feed_filter :: proc(
	f: ^Stream_Filter,
	data: []u8,
	on_piece: proc(piece: Stream_Piece, user: rawptr),
	user: rawptr = nil,
) {
	if f == nil || len(data) == 0 {
		return
	}
	rest := data
	if f.skip_snapshot && !f.snapshot_done {
		append(&f.snapshot_buf, ..rest)
		consumed, done := snapshot_consume(f.snapshot_buf[:])
		if !done {
			return
		}
		f.snapshot_done = true
		rest = f.snapshot_buf[consumed:]
		clear(&f.snapshot_buf)
		if len(rest) == 0 {
			return
		}
	}
	append(&f.pending, ..rest)
	scan_pending(f, on_piece, user)
}

@(private)
GHOSTSNP :: "GHOSTSNP"

// Returns bytes consumed by a complete Ghostty snapshot, or (0, false) while incomplete.
@(private)
snapshot_consume :: proc(buf: []u8) -> (consumed: int, done: bool) {
	if len(buf) < len(GHOSTSNP) {
		return 0, false
	}
	if string(buf[:len(GHOSTSNP)]) != GHOSTSNP {
		// Not a snapshot — treat entire buffer as live PTY (format.vt path).
		return 0, true
	}
	// Without libghostty we cannot decode the snapshot. Cut at the first Rex APC
	// if present; otherwise keep buffering until a size cap.
	for i in 0 ..< len(buf) {
		if buf[i] == 0x1b && i + 6 < len(buf) {
			if buf[i + 1] == '_' &&
			   buf[i + 2] == 'r' &&
			   buf[i + 3] == 'e' &&
			   buf[i + 4] == 'x' &&
			   buf[i + 5] == '1' &&
			   buf[i + 6] == ';' {
				return i, true
			}
		}
	}
	if len(buf) > 16 << 20 {
		return len(buf), true
	}
	return 0, false
}

@(private)
scan_pending :: proc(
	f: ^Stream_Filter,
	on_piece: proc(piece: Stream_Piece, user: rawptr),
	user: rawptr,
) {
	for len(f.pending) > 0 {
		idx := find_rex_apc(f.pending[:])
		if idx < 0 {
			on_piece(Stream_Output{bytes = f.pending[:]}, user)
			clear(&f.pending)
			return
		}
		if idx > 0 {
			on_piece(Stream_Output{bytes = f.pending[:idx]}, user)
		}
		end := find_st(f.pending[idx:])
		if end < 0 {
			if idx > 0 {
				kept := f.pending[idx:]
				clear(&f.pending)
				append(&f.pending, ..kept)
			}
			return
		}
		end += idx
		msg := parse_rex_apc(f.pending[idx:end + 2], f.nonce)
		on_piece(msg, user)
		rest := f.pending[end + 2:]
		kept := make([]u8, len(rest), context.temp_allocator)
		copy(kept, rest)
		clear(&f.pending)
		append(&f.pending, ..kept)
	}
}

@(private)
find_rex_apc :: proc(buf: []u8) -> int {
	for i in 0 ..< len(buf) {
		if buf[i] != 0x1b {
			continue
		}
		if i + 6 >= len(buf) {
			return -1
		}
		if buf[i + 1] == '_' &&
		   buf[i + 2] == 'r' &&
		   buf[i + 3] == 'e' &&
		   buf[i + 4] == 'x' &&
		   buf[i + 5] == '1' &&
		   buf[i + 6] == ';' {
			return i
		}
	}
	return -1
}

@(private)
find_st :: proc(buf: []u8) -> int {
	for i in 0 ..< len(buf) - 1 {
		if buf[i] == 0x1b && buf[i + 1] == '\\' {
			return i
		}
	}
	return -1
}

@(private)
parse_rex_apc :: proc(apc: []u8, want_nonce: u64) -> Stream_Message {
	msg := Stream_Message{kind = .Unknown}
	if len(apc) < 10 {
		return msg
	}
	body := apc[7:]
	semi := bytes.index_byte(body, ';')
	if semi < 0 {
		return msg
	}
	nonce_str := string(body[:semi])
	nonce, n_ok := strconv.parse_u64(nonce_str)
	if !n_ok {
		return msg
	}
	if want_nonce != 0 && nonce != want_nonce {
		return msg
	}
	json_body := body[semi + 1:]
	if len(json_body) >= 2 && json_body[len(json_body) - 2] == 0x1b {
		json_body = json_body[:len(json_body) - 2]
	}
	s := string(json_body)
	if strings.contains(s, `"type":"resize"`) || strings.contains(s, `"type": "resize"`) {
		msg.kind = .Resize
		msg.cols = json_int_field(s, "cols")
		msg.rows = json_int_field(s, "rows")
		return msg
	}
	if strings.contains(s, `"type":"theme"`) || strings.contains(s, `"type": "theme"`) {
		msg.kind = .Theme
		return msg
	}
	if strings.contains(s, `"type":"child_exited"`) || strings.contains(s, `"type": "child_exited"`) {
		msg.kind = .Child_Exited
		msg.exit_code = json_int_field(s, "exit_code")
		return msg
	}
	return msg
}

@(private)
json_int_field :: proc(s, key: string) -> int {
	needle := fmt.tprintf(`"%s":`, key)
	idx := strings.index(s, needle)
	if idx < 0 {
		needle = fmt.tprintf(`"%s": `, key)
		idx = strings.index(s, needle)
		if idx < 0 {
			return 0
		}
	}
	rest := s[idx + len(needle):]
	for len(rest) > 0 && (rest[0] == ' ' || rest[0] == '\t') {
		rest = rest[1:]
	}
	n := 0
	i := 0
	neg := false
	if len(rest) > 0 && rest[0] == '-' {
		neg = true
		i = 1
	}
	for i < len(rest) && rest[i] >= '0' && rest[i] <= '9' {
		n = n * 10 + int(rest[i] - '0')
		i += 1
	}
	if neg {
		n = -n
	}
	return n
}
