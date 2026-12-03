package shell

import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

// Text atlas: shaped runs are rasterized once with SDL_ttf (white, straight alpha), packed into
// shared RGBA textures, and drawn as sub-rect blits. Every draw then reuses the same few
// textures, so SDL can batch them and no surface/texture is created per frame.
//
// Keying: (text, font generation) for ASCII runs, tinted per draw with texture color mod.
// Runs containing non-ASCII (emoji / icon fonts may carry their own colors) are keyed by
// (text, rgba, font generation) and drawn untinted.
//
// Bounding: at most ATLAS_MAX_PAGES pages and ATLAS_MAX_ENTRIES entries. When either limit is
// hit mid-frame, the overflowing run is drawn uncached and the whole atlas is cleared at the
// next begin_frame (never mid-frame: queued draws still reference old page pixels).

ATLAS_PAGE_SIZE :: 2048
// ACP Output packs many unique icon+color runs. Two pages filled once, then every miss set
// `reset_pending` and the next frame wiped the atlas — perpetual TTF re-rasterize (looked like
// ~0.6–1.5 MB/s disk against the memory-mapped NFM.ttf). Keep headroom for dense sessions.
ATLAS_MAX_PAGES :: 8
ATLAS_MAX_ENTRIES :: 16384
ATLAS_PAD :: 1
// Runs larger than this are not worth packing; drawn through a one-shot texture.
ATLAS_MAX_RUN_W :: 640
ATLAS_MAX_RUN_H :: 128

@(private)
Atlas_Page :: struct {
	texture: ^sdl.Texture,
	cursor_x: i32,
	cursor_y: i32,
	row_h: i32,
}

@(private)
Atlas_Entry :: struct {
	text: string, // owned; verifies hash hits
	page: int,
	src: sdl.FRect,
	tint: bool,
}

@(private)
Text_Atlas :: struct {
	pages: [dynamic]Atlas_Page,
	entries: map[u64]Atlas_Entry,
	generation: u32, // bumped on every font change; part of every key
	reset_pending: bool,
	hits: u64,
	misses: u64,
	uncached: u64,
}

// Frame timing. stderr log when VOLT_FPS_LOG=1; `fps` always updated for the overlay.
@(private)
Frame_Stats :: struct {
	enabled: bool,
	last_present: u64,
	window_start: u64,
	frames: u64,
	worst: u64,
	fps: f32,
	hits_at_start: u64,
	misses_at_start: u64,
}

@(private)
atlas_key :: proc(line: string, rgba: u32, generation: u32) -> u64 {
	h: u64 = 0xcbf29ce484222325
	for b in transmute([]u8)line {
		h = (h ~ u64(b)) * 0x100000001b3
	}
	h = (h ~ u64(rgba)) * 0x100000001b3
	h = (h ~ u64(generation)) * 0x100000001b3
	return h
}

@(private)
is_blank_run :: proc(line: string) -> bool {
	for b in transmute([]u8)line {
		if b != ' ' {
			return false
		}
	}
	return true
}

@(private)
is_ascii_run :: proc(line: string) -> bool {
	for b in transmute([]u8)line {
		if b >= 0x80 {
			return false
		}
	}
	return true
}

// Frees entries and page textures, keeping the allocation (pages are lazily recreated).
@(private)
atlas_clear :: proc(s: ^Shell) {
	for _, entry in s.atlas.entries {
		delete(entry.text)
	}
	clear(&s.atlas.entries)
	for &page in s.atlas.pages {
		page.cursor_x = 0
		page.cursor_y = 0
		page.row_h = 0
	}
	s.atlas.reset_pending = false
}

@(private)
atlas_destroy :: proc(s: ^Shell) {
	atlas_clear(s)
	for page in s.atlas.pages {
		if page.texture != nil {
			sdl.DestroyTexture(page.texture)
		}
	}
	delete(s.atlas.pages)
	delete(s.atlas.entries)
	s.atlas = {}
}

// Drops every cached run (font changed). Page textures are reused.
@(private)
atlas_invalidate :: proc(s: ^Shell) {
	atlas_clear(s)
	s.atlas.generation += 1
}

@(private)
atlas_begin_frame :: proc(s: ^Shell) {
	if s.atlas.reset_pending {
		atlas_clear(s)
	}
}

@(private)
atlas_new_page :: proc(s: ^Shell) -> (index: int, ok: bool) {
	if len(s.atlas.pages) >= ATLAS_MAX_PAGES {
		return -1, false
	}
	texture := sdl.CreateTexture(s.renderer, .RGBA32, .STATIC, ATLAS_PAGE_SIZE, ATLAS_PAGE_SIZE)
	if texture == nil {
		return -1, false
	}
	_ = sdl.SetTextureBlendMode(texture, sdl.BLENDMODE_BLEND)
	append(&s.atlas.pages, Atlas_Page{texture = texture})
	return len(s.atlas.pages) - 1, true
}

// Reserves a `w` x `h` cell (padding included) on some page.
@(private)
atlas_alloc :: proc(s: ^Shell, w, h: i32) -> (page: int, x, y: i32, ok: bool) {
	if w > ATLAS_PAGE_SIZE || h > ATLAS_PAGE_SIZE {
		return -1, 0, 0, false
	}
	for &p, i in s.atlas.pages {
		if p.cursor_x + w > ATLAS_PAGE_SIZE {
			p.cursor_y += p.row_h
			p.cursor_x = 0
			p.row_h = 0
		}
		if p.cursor_y + h > ATLAS_PAGE_SIZE {
			continue
		}
		x, y = p.cursor_x, p.cursor_y
		p.cursor_x += w
		p.row_h = max(p.row_h, h)
		return i, x, y, true
	}
	index := atlas_new_page(s) or_return
	p := &s.atlas.pages[index]
	p.cursor_x = w
	p.row_h = h
	return index, 0, 0, true
}

@(private)
render_run_surface :: proc(s: ^Shell, line: string, color: Color) -> ^sdl.Surface {
	bytes, length := ttf.ExpandString(line)
	return ttf.RenderText_Blended(s.font, bytes, length, sdl.Color{color.r, color.g, color.b, color.a})
}

// One-shot path for runs the atlas cannot hold.
@(private)
draw_run_direct :: proc(s: ^Shell, x, y: f32, surface: ^sdl.Surface) {
	texture := sdl.CreateTextureFromSurface(s.renderer, surface)
	if texture == nil {
		return
	}
	defer sdl.DestroyTexture(texture)
	dst := sdl.FRect{x, y, f32(surface.w), f32(surface.h)}
	_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
}

// Copies `surface` (+ transparent padding) into the atlas. Returns the entry on success.
@(private)
atlas_insert :: proc(s: ^Shell, surface: ^sdl.Surface, line: string, tint: bool) -> (entry: Atlas_Entry, ok: bool) {
	w := surface.w + 2 * ATLAS_PAD
	h := surface.h + 2 * ATLAS_PAD
	if surface.w > ATLAS_MAX_RUN_W || surface.h > ATLAS_MAX_RUN_H {
		return {}, false
	}
	if len(s.atlas.entries) >= ATLAS_MAX_ENTRIES {
		s.atlas.reset_pending = true
		return {}, false
	}

	padded := sdl.CreateSurface(w, h, .RGBA32)
	if padded == nil {
		return {}, false
	}
	defer sdl.DestroySurface(padded)
	_ = sdl.FillSurfaceRect(padded, nil, 0)
	// Copy alpha verbatim instead of blending onto the cleared surface.
	_ = sdl.SetSurfaceBlendMode(surface, sdl.BLENDMODE_NONE)
	dst_rect := sdl.Rect{ATLAS_PAD, ATLAS_PAD, surface.w, surface.h}
	if !sdl.BlitSurface(surface, nil, padded, &dst_rect) {
		return {}, false
	}

	page, x, y, packed := atlas_alloc(s, w, h)
	if !packed {
		s.atlas.reset_pending = true
		return {}, false
	}
	upload := sdl.Rect{x, y, w, h}
	if !sdl.UpdateTexture(s.atlas.pages[page].texture, &upload, padded.pixels, padded.pitch) {
		return {}, false
	}
	return Atlas_Entry {
			text = strings.clone(line),
			page = page,
			src = {f32(x + ATLAS_PAD), f32(y + ATLAS_PAD), f32(surface.w), f32(surface.h)},
			tint = tint,
		},
		true
}

@(private)
atlas_blit :: proc(s: ^Shell, x, y: f32, entry: Atlas_Entry, color: Color) {
	texture := s.atlas.pages[entry.page].texture
	if entry.tint {
		_ = sdl.SetTextureColorMod(texture, color.r, color.g, color.b)
		_ = sdl.SetTextureAlphaMod(texture, color.a)
	} else {
		_ = sdl.SetTextureColorMod(texture, 255, 255, 255)
		_ = sdl.SetTextureAlphaMod(texture, 255)
	}
	src := entry.src
	dst := sdl.FRect{x, y, src.w, src.h}
	_ = sdl.RenderTexture(s.renderer, texture, &src, &dst)
}

@(private)
draw_text_ttf :: proc(s: ^Shell, x, y: f32, line: string, color: Color) {
	if is_blank_run(line) {
		return
	}
	tint := is_ascii_run(line)
	rgba := u32(0) if tint else pack_rgba(color)
	key := atlas_key(line, rgba, s.atlas.generation)

	if entry, found := s.atlas.entries[key]; found {
		if entry.text == line {
			s.atlas.hits += 1
			atlas_blit(s, x, y, entry, color)
			return
		}
		// Hash collision: draw uncached rather than evict.
		s.atlas.uncached += 1
		draw_text_uncached(s, x, y, line, color)
		return
	}

	s.atlas.misses += 1
	// Tinted runs rasterize white; the draw color is applied through color mod.
	raster_color := Color{255, 255, 255, 255} if tint else color
	surface := render_run_surface(s, line, raster_color)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)

	if entry, ok := atlas_insert(s, surface, line, tint); ok {
		s.atlas.entries[key] = entry
		atlas_blit(s, x, y, entry, color)
		return
	}
	s.atlas.uncached += 1
	if tint {
		// Surface is white; tint through a one-shot texture's color mod.
		texture := sdl.CreateTextureFromSurface(s.renderer, surface)
		if texture == nil {
			return
		}
		defer sdl.DestroyTexture(texture)
		_ = sdl.SetTextureColorMod(texture, color.r, color.g, color.b)
		_ = sdl.SetTextureAlphaMod(texture, color.a)
		dst := sdl.FRect{x, y, f32(surface.w), f32(surface.h)}
		_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
		return
	}
	draw_run_direct(s, x, y, surface)
}

@(private)
draw_text_uncached :: proc(s: ^Shell, x, y: f32, line: string, color: Color) {
	surface := render_run_surface(s, line, color)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)
	draw_run_direct(s, x, y, surface)
}

@(private)
pack_rgba :: proc(c: Color) -> u32 {
	return u32(c.r) << 24 | u32(c.g) << 16 | u32(c.b) << 8 | u32(c.a)
}

@(private)
frame_stats_present :: proc(s: ^Shell) {
	st := &s.stats
	now := sdl.GetPerformanceCounter()
	freq := sdl.GetPerformanceFrequency()
	if st.window_start == 0 {
		st.window_start = now
		st.last_present = now
		st.hits_at_start = s.atlas.hits
		st.misses_at_start = s.atlas.misses
		return
	}
	st.worst = max(st.worst, now - st.last_present)
	st.last_present = now
	st.frames += 1
	if now - st.window_start >= freq {
		secs := f64(now - st.window_start) / f64(freq)
		st.fps = f32(f64(st.frames) / secs) if secs > 0 else 0
		if st.enabled {
			fmt.printfln(
				"shell: %.1f fps, worst frame %.2f ms, atlas entries=%d pages=%d hits=%d misses=%d uncached=%d reset=%v",
				f64(st.fps),
				f64(st.worst) * 1000 / f64(freq),
				len(s.atlas.entries),
				len(s.atlas.pages),
				s.atlas.hits - st.hits_at_start,
				s.atlas.misses - st.misses_at_start,
				s.atlas.uncached,
				s.atlas.reset_pending,
			)
		}
		st.window_start = now
		st.frames = 0
		st.worst = 0
		st.hits_at_start = s.atlas.hits
		st.misses_at_start = s.atlas.misses
	}
}

// Latest one-second FPS sample (0 until the first window completes).
current_fps :: proc(s: ^Shell) -> f32 {
	return s.stats.fps
}
