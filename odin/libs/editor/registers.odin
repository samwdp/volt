package editor

import "base:runtime"
import "core:strings"

// Vim registers. The unnamed register mirrors the system clipboard (like Vim's
// `clipboard=unnamedplus`): every yank or delete writes it, and `p` pastes the clipboard instead
// when another program changed it since. `"a`–`"z` are named registers (`"A`–`"Z` append),
// `"+` / `"*` are the clipboard itself, and `"_` discards.

// One clipboard image (PNG/JPEG/… bytes already base64-encoded for ACP prompts).
Clipboard_Image :: struct {
	name:      string,
	mime_type: string,
	data_b64:  string,
}

// Clipboard access the shell provides; nil procs (tests, headless) leave the clipboard alone.
Clipboard :: struct {
	set:          proc(text: string) -> bool,
	get:          proc(allocator: runtime.Allocator) -> string,
	get_image:    proc(allocator: runtime.Allocator) -> (Clipboard_Image, bool),
	// What the editor last wrote (owned), to tell outside changes from our own.
	last_written: string,
}

// How a register's text goes back in: as characters, as whole lines, or as a Visual Block
// rectangle (one row per newline-separated piece, put back column-aligned; see vim_block.odin).
// Rust keeps a block as a separate Vec<String> variant; here every kind is one string, so the
// clipboard, named registers and `"A` appends need no special case.
Register_Kind :: enum u8 {
	// Ordered weakest first: a `"A` append keeps the strongest kind of the two.
	Chars,
	Block,
	Lines,
}

Registers :: struct {
	// Register chosen with `"x` for the next yank, delete or put; 0 = unnamed.
	selected:   rune,
	named:      [26]string,
	named_kind: [26]Register_Kind,
}

// Wires the system clipboard (the app passes the shell's procs).
set_clipboard :: proc(
	e: ^Editor,
	set: proc(text: string) -> bool,
	get: proc(allocator: runtime.Allocator) -> string,
	get_image: proc(allocator: runtime.Allocator) -> (Clipboard_Image, bool) = nil,
) {
	e.clipboard.set = set
	e.clipboard.get = get
	e.clipboard.get_image = get_image
}

// Clipboard image when present (empty ok=false). Allocator owns the returned strings.
clipboard_image :: proc(e: ^Editor, allocator := context.allocator) -> (Clipboard_Image, bool) {
	if e.clipboard.get_image == nil {
		return {}, false
	}
	return e.clipboard.get_image(allocator)
}

// `"`: the next character names the register.
@(private)
select_register_start :: proc(e: ^Editor) {
	e.vim.pending_kind = .Register_Name
}

@(private)
select_register :: proc(e: ^Editor, r: rune) {
	switch r {
	case 'a' ..= 'z', 'A' ..= 'Z', '+', '*', '_', '"':
		e.registers.selected = r
	}
}

// Stores a yank or delete: in the selected register when one was chosen, and in the unnamed
// register (and clipboard) unless that was `"_`.
@(private)
store_register :: proc(e: ^Editor, text: string, kind: Register_Kind) {
	reg := e.registers.selected
	e.registers.selected = 0
	switch reg {
	case '_':
		return
	case 'a' ..= 'z':
		i := reg - 'a'
		delete(e.registers.named[i])
		e.registers.named[i] = strings.clone(text)
		e.registers.named_kind[i] = kind
	case 'A' ..= 'Z':
		i := reg - 'A'
		old := e.registers.named[i]
		e.registers.named[i] = strings.concatenate({old, text})
		// Appending keeps the strongest kind: lines over a block over characters.
		e.registers.named_kind[i] = max(e.registers.named_kind[i], kind)
		delete(old)
	}
	delete(e.vim.yank)
	e.vim.yank = strings.clone(text)
	e.vim.yank_kind = kind
	clipboard_write(e, text)
}

// Text and kind `p` should put: the selected register, else the clipboard when it
// changed outside the editor, else the unnamed register. Temp memory.
register_for_put :: proc(e: ^Editor) -> (text: string, kind: Register_Kind) {
	reg := e.registers.selected
	e.registers.selected = 0
	switch reg {
	case 'a' ..= 'z':
		return e.registers.named[reg - 'a'], e.registers.named_kind[reg - 'a']
	case 'A' ..= 'Z':
		return e.registers.named[reg - 'A'], e.registers.named_kind[reg - 'A']
	case '_':
		return "", .Chars
	case '+', '*':
		clip := clipboard_read(e)
		return clip, text_kind(clip)
	}
	if clip := clipboard_read(e); len(clip) > 0 && clip != e.clipboard.last_written {
		// Copied in another program: paste that, and remember it as ours.
		clipboard_remember(e, clip)
		return clip, text_kind(clip)
	}
	return strings.clone(e.vim.yank, context.temp_allocator), e.vim.yank_kind
}

// Kind of text that came from outside the editor: whole lines when it ends with a newline.
@(private)
text_kind :: proc(text: string) -> Register_Kind {
	return .Lines if strings.has_suffix(text, "\n") else .Chars
}

// The clipboard text for Insert-mode paste (ctrl+shift+v); falls back to the unnamed register.
clipboard_paste_text :: proc(e: ^Editor) -> string {
	if clip := clipboard_read(e); len(clip) > 0 {
		return clip
	}
	return e.vim.yank
}

// The clipboard text for a one-line prompt paste (ctrl+v on the `:` / `/` line): its first
// non-empty line, so a yanked line's trailing newline or a multi-line copy never puts a line
// break in the prompt. Rust instead deletes every newline, which glues the lines of a
// multi-line copy into one garbled path or pattern; the first line is what the user meant to
// run. Falls back to the unnamed register like Insert-mode paste. Temp memory.
prompt_paste_text :: proc(e: ^Editor) -> string {
	text := clipboard_paste_text(e)
	for line in strings.split_lines_iterator(&text) {
		if len(strings.trim_space(line)) > 0 {
			return strings.clone(line, context.temp_allocator)
		}
	}
	return ""
}

@(private)
clipboard_write :: proc(e: ^Editor, text: string) {
	if e.clipboard.set == nil || len(text) == 0 {
		return
	}
	if e.clipboard.set(text) {
		clipboard_remember(e, text)
	}
}

@(private)
clipboard_read :: proc(e: ^Editor) -> string {
	if e.clipboard.get == nil {
		return ""
	}
	text := e.clipboard.get(context.temp_allocator)
	if strings.contains(text, "\r\n") {
		text, _ = strings.replace_all(text, "\r\n", "\n", context.temp_allocator)
	}
	return text
}

@(private)
clipboard_remember :: proc(e: ^Editor, text: string) {
	delete(e.clipboard.last_written)
	e.clipboard.last_written = strings.clone(text)
}

@(private)
registers_destroy :: proc(e: ^Editor) {
	for text in e.registers.named {
		delete(text)
	}
	delete(e.clipboard.last_written)
}
