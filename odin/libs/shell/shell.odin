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

// Width and height in pixels of one debug-font cell.
CELL_SIZE :: f32(sdl.DEBUG_TEXT_FONT_CHARACTER_SIZE)

Shell :: struct {
	window:   ^sdl.Window,
	renderer: ^sdl.Renderer,
	running:  bool,
}

open :: proc(options := DEFAULT_OPTIONS) -> (s: Shell, ok: bool) {
	if !sdl.Init(sdl.INIT_VIDEO) {
		fmt.eprintfln("shell: SDL_Init failed: %s", sdl.GetError())
		return {}, false
	}

	flags := sdl.WINDOW_RESIZABLE | sdl.WINDOW_HIGH_PIXEL_DENSITY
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
	return s.running
}

// Clears the back buffer for a new frame.
begin_frame :: proc(s: ^Shell) {
	sdl.SetRenderDrawColor(s.renderer, 0x1e, 0x1e, 0x2e, 0xff)
	sdl.RenderClear(s.renderer)
}

// Draws one line of text with the built-in debug font at a pixel position.
draw_text :: proc(s: ^Shell, x, y: f32, line: string) {
	c_line := strings.clone_to_cstring(line)
	defer delete(c_line)
	sdl.SetRenderDrawColor(s.renderer, 0xcd, 0xd6, 0xf4, 0xff)
	sdl.RenderDebugText(s.renderer, x, y, c_line)
}

present :: proc(s: ^Shell) -> bool {
	return sdl.RenderPresent(s.renderer) && s.running
}

// Queues a TEXT_INPUT event as if the user had typed `text`; the next poll delivers it.
inject_text :: proc(s: ^Shell, text: string) -> bool {
	c_text := strings.clone_to_cstring(text)
	defer delete(c_text)

	event: sdl.Event
	event.text.type = .TEXT_INPUT
	event.text.windowID = sdl.GetWindowID(s.window)
	event.text.text = c_text
	// SDL copies TEXT_INPUT strings when queueing, so c_text may be freed right after.
	return sdl.PushEvent(&event)
}

// Queues a KEY_DOWN event for `key` (lowercase printable rune or '\b') with `mods`.
inject_chord :: proc(s: ^Shell, key: rune, mods: input.Modifiers) -> bool {
	event: sdl.Event
	event.key.type = .KEY_DOWN
	event.key.windowID = sdl.GetWindowID(s.window)
	event.key.key = sdl.Keycode(key)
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
	code := u32(key.key)
	if code != u32('\b') && (code < 0x20 || code > 0x7e) {
		return {}, false
	}
	chord.key = rune(code)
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
