// Package shell owns the SDL3 window and renderer that host the editor.
package shell

import "core:fmt"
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

	s.running = true
	return s, true
}

// Drains pending events and presents one frame. Returns false once the shell should stop.
frame :: proc(s: ^Shell) -> bool {
	if !s.running {
		return false
	}

	event: sdl.Event
	for sdl.PollEvent(&event) {
		#partial switch event.type {
		case .QUIT, .WINDOW_CLOSE_REQUESTED:
			s.running = false
		}
	}

	sdl.SetRenderDrawColor(s.renderer, 0x1e, 0x1e, 0x2e, 0xff)
	sdl.RenderClear(s.renderer)
	return sdl.RenderPresent(s.renderer) && s.running
}

close :: proc(s: ^Shell) -> bool {
	if s.window == nil {
		return false
	}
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
