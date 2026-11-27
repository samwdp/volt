// Package shell owns the SDL3 window and renderer that host the editor.
package shell

import "core:fmt"
import "core:strings"
import "libs:input"
import sdl "vendor:sdl3"

Options :: struct {
	title:  cstring,
	width:  i32,
	height: i32,
	hidden: bool,
}

DEFAULT_OPTIONS :: Options {
	title  = "Volt",
	width  = 1280,
	height = 800,
	hidden = false,
}

Color :: struct {
	r, g, b, a: u8,
}

DEFAULT_BACKGROUND :: Color{0x18, 0x1b, 0x22, 0xff}
DEFAULT_FOREGROUND :: Color{0xd7, 0xdd, 0xe8, 0xff}
DEFAULT_CURSOR :: Color{0x6e, 0xaa, 0xff, 0xff}
DEFAULT_CURRENT_LINE :: Color{0x22, 0x26, 0x2e, 0xff}
DEFAULT_PICKER_BG :: Color{0x2a, 0x2d, 0x34, 0xff}
DEFAULT_PICKER_SEL :: Color{0x32, 0x35, 0x3c, 0xff}
DEFAULT_SCRIM :: Color{0x00, 0x00, 0x00, 0x99}

// Unpacks 0xRRGGBBAA.
color_from_rgba :: proc(rgba: u32) -> Color {
	return {u8(rgba >> 24), u8(rgba >> 16), u8(rgba >> 8), u8(rgba)}
}

// Width and height in pixels of one debug-font cell.
CELL_SIZE :: f32(sdl.DEBUG_TEXT_FONT_CHARACTER_SIZE)

Shell :: struct {
	window:   ^sdl.Window,
	renderer: ^sdl.Renderer,
	running:  bool,
	// Text queued by inject_text. SDL keeps only the pointer, so it lives until poll drains it.
	injected: [dynamic]cstring,
}

open :: proc(options := DEFAULT_OPTIONS) -> (s: Shell, ok: bool) {
	if !sdl.Init(sdl.INIT_VIDEO) {
		fmt.eprintfln("shell: SDL_Init failed: %s", sdl.GetError())
		return {}, false
	}

	// Skip HIGH_PIXEL_DENSITY while the shell uses SDL debug text: DPI scaling
	// leaves an 8px glyph tiny on common Windows display scales.
	flags := sdl.WINDOW_RESIZABLE
	if options.hidden {
		flags |= sdl.WINDOW_HIDDEN
	}

	s.window = sdl.CreateWindow(options.title, options.width, options.height, flags)
	if s.window == nil {
		fmt.eprintfln("shell: SDL_CreateWindow failed: %s", sdl.GetError())
		sdl.Quit()
		return {}, false
	}

	s.renderer = sdl.CreateRenderer(s.window, nil)
	if s.renderer == nil {
		fmt.eprintfln("shell: SDL_CreateRenderer failed: %s", sdl.GetError())
		sdl.DestroyWindow(s.window)
		sdl.Quit()
		return {}, false
	}

	if !sdl.StartTextInput(s.window) {
		fmt.eprintfln("shell: SDL_StartTextInput failed: %s", sdl.GetError())
	}

	s.running = true
	return s, true
}

// Drains pending SDL events into `events` (text and key chords the editor understands).
// Text in the appended events is owned by the caller; release with input.destroy_events.
// Returns false once the shell should stop.
poll :: proc(s: ^Shell, events: ^[dynamic]input.Event) -> bool {
	if !s.running {
		return false
	}

	event: sdl.Event
	for sdl.PollEvent(&event) {
		#partial switch event.type {
		case .QUIT, .WINDOW_CLOSE_REQUESTED:
			s.running = false
		case .TEXT_INPUT:
			append(events, input.Text{text = strings.clone(string(event.text.text))})
		case .KEY_DOWN:
			if chord, ok := chord_from_key(event.key); ok {
				append(events, chord)
			}
		}
	}
	free_injected(s)
	return s.running
}

// Clears the back buffer for a new frame.
begin_frame :: proc(s: ^Shell, background := DEFAULT_BACKGROUND) {
	sdl.SetRenderDrawColor(s.renderer, background.r, background.g, background.b, background.a)
	sdl.RenderClear(s.renderer)
}

// Fills a pixel rectangle with `color`.
fill_rect :: proc(s: ^Shell, x, y, w, h: f32, color: Color) {
	sdl.SetRenderDrawColor(s.renderer, color.r, color.g, color.b, color.a)
	rect := sdl.FRect{x, y, w, h}
	sdl.RenderFillRect(s.renderer, &rect)
}

// Size in pixels of the render output.
output_size :: proc(s: ^Shell) -> (w, h: f32) {
	pw, ph: i32
	if sdl.GetCurrentRenderOutputSize(s.renderer, &pw, &ph) {
		return f32(pw), f32(ph)
	}
	return f32(DEFAULT_OPTIONS.width), f32(DEFAULT_OPTIONS.height)
}

// Draws one line of text with the built-in debug font at a pixel position.
draw_text :: proc(s: ^Shell, x, y: f32, line: string, color := DEFAULT_FOREGROUND) {
	c_line := strings.clone_to_cstring(line)
	defer delete(c_line)
	sdl.SetRenderDrawColor(s.renderer, color.r, color.g, color.b, color.a)
	sdl.RenderDebugText(s.renderer, x, y, c_line)
}

// Like `draw_text`, with a color as 0xRRGGBBAA.
draw_text_colored :: proc(s: ^Shell, x, y: f32, line: string, rgba: u32) {
	c_line := strings.clone_to_cstring(line)
	defer delete(c_line)
	sdl.SetRenderDrawColor(s.renderer, u8(rgba >> 24), u8(rgba >> 16), u8(rgba >> 8), u8(rgba))
	sdl.RenderDebugText(s.renderer, x, y, c_line)
}

present :: proc(s: ^Shell) -> bool {
	return sdl.RenderPresent(s.renderer) && s.running
}

// Queues a TEXT_INPUT event as if the user had typed `text`; the next poll delivers it.
inject_text :: proc(s: ^Shell, text: string) -> bool {
	c_text := strings.clone_to_cstring(text)
	append(&s.injected, c_text)

	event: sdl.Event
	event.text.type = .TEXT_INPUT
	event.text.windowID = sdl.GetWindowID(s.window)
	event.text.text = c_text
	return sdl.PushEvent(&event)
}

// Queues a KEY_DOWN event for `key` (printable rune or input.KEY_*) with `mods`.
inject_chord :: proc(s: ^Shell, key: rune, mods: input.Modifiers) -> bool {
	event: sdl.Event
	event.key.type = .KEY_DOWN
	event.key.windowID = sdl.GetWindowID(s.window)
	event.key.key = keycode_from_key(key)
	event.key.down = true
	if .Ctrl in mods {
		event.key.mod |= sdl.KMOD_LCTRL
	}
	if .Shift in mods {
		event.key.mod |= sdl.KMOD_LSHIFT
	}
	if .Alt in mods {
		event.key.mod |= sdl.KMOD_LALT
	}
	return sdl.PushEvent(&event)
}

close :: proc(s: ^Shell) -> bool {
	if s.window == nil {
		return false
	}
	_ = sdl.StopTextInput(s.window)
	sdl.DestroyRenderer(s.renderer)
	sdl.DestroyWindow(s.window)
	sdl.Quit()
	free_injected(s)
	delete(s.injected)
	s^ = {}
	return true
}

is_open :: proc(s: ^Shell) -> bool {
	return s.window != nil
}

is_hidden :: proc(s: ^Shell) -> bool {
	return s.window != nil && .HIDDEN in sdl.GetWindowFlags(s.window)
}

@(private)
chord_from_key :: proc(key: sdl.KeyboardEvent) -> (chord: input.Chord, ok: bool) {
	switch key.key {
	case sdl.K_LEFT:
		chord.key = input.KEY_LEFT
	case sdl.K_RIGHT:
		chord.key = input.KEY_RIGHT
	case sdl.K_UP:
		chord.key = input.KEY_UP
	case sdl.K_DOWN:
		chord.key = input.KEY_DOWN
	case sdl.K_F1 ..= sdl.K_F12:
		chord.key = input.KEY_F1 + rune(key.key - sdl.K_F1)
	case sdl.K_BACKSPACE, sdl.K_TAB, sdl.K_RETURN, sdl.K_ESCAPE, sdl.K_DELETE:
		chord.key = rune(key.key)
	case 0x20 ..= 0x7e:
		chord.key = rune(key.key)
	case:
		return {}, false
	}
	if key.mod & sdl.KMOD_CTRL != {} {
		chord.mods += {.Ctrl}
	}
	if key.mod & sdl.KMOD_SHIFT != {} {
		chord.mods += {.Shift}
	}
	if key.mod & sdl.KMOD_ALT != {} {
		chord.mods += {.Alt}
	}
	return chord, true
}

@(private)
free_injected :: proc(s: ^Shell) {
	for c_text in s.injected {
		delete(c_text)
	}
	clear(&s.injected)
}

@(private)
keycode_from_key :: proc(key: rune) -> sdl.Keycode {
	switch key {
	case input.KEY_LEFT:
		return sdl.K_LEFT
	case input.KEY_RIGHT:
		return sdl.K_RIGHT
	case input.KEY_UP:
		return sdl.K_UP
	case input.KEY_DOWN:
		return sdl.K_DOWN
	case input.KEY_F1 ..= input.KEY_F12:
		return sdl.K_F1 + sdl.Keycode(key - input.KEY_F1)
	}
	return sdl.Keycode(key)
}
