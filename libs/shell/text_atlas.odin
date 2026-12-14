package shell

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

// Text atlas: glyphs/runs are rasterized once with SDL_ttf (white, straight alpha), packed into
// shared RGBA textures, and drawn as sub-rect blits.
//
// Ligatures off: one codepoint per `cell_w` (caret-safe).
// Ligatures on: ASCII runs go through HarfBuzz via RenderText_Blended (liga/calt), then the
// blit is fitted to `rune_cells * cell_w` so the caret grid stays exact.
//
// Keying: (text, font generation) for ASCII, tinted per draw with texture color mod.
// Non-ASCII (emoji / icon fonts may carry their own colors) are keyed by
// (text, rgba, font generation) and drawn untinted.
//
// Bounding: at most ATLAS_MAX_PAGES pages and ATLAS_MAX_ENTRIES entries. When either limit is
// hit mid-frame, the overflowing glyph is drawn uncached and the whole atlas is cleared at the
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
atlas_key :: proc(line: string, rgba: u32, generation: u32, style := Text_Style{}) -> u64 {
	h: u64 = 0xcbf29ce484222325
	for b in transmute([]u8)line {
		h = (h ~ u64(b)) * 0x100000001b3
	}
	h = (h ~ u64(rgba)) * 0x100000001b3
	h = (h ~ u64(generation)) * 0x100000001b3
	h = (h ~ u64(transmute(u8)style)) * 0x100000001b3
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
render_run_surface :: proc(s: ^Shell, line: string, color: Color, style := Text_Style{}) -> ^sdl.Surface {
	font := font_for_style(s, style)
	if font == nil {
		return nil
	}
	bytes, length := ttf.ExpandString(line)
	return ttf.RenderText_Blended(font, bytes, length, sdl.Color{color.r, color.g, color.b, color.a})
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
	atlas_blit_width(s, x, y, entry, color, entry.src.w)
}

// Caps destination width (single glyphs must not spill into the next cell).
@(private)
atlas_blit_width :: proc(s: ^Shell, x, y: f32, entry: Atlas_Entry, color: Color, max_w: f32) {
	texture := s.atlas.pages[entry.page].texture
	if entry.tint {
		_ = sdl.SetTextureColorMod(texture, color.r, color.g, color.b)
		_ = sdl.SetTextureAlphaMod(texture, color.a)
	} else {
		_ = sdl.SetTextureColorMod(texture, 255, 255, 255)
		_ = sdl.SetTextureAlphaMod(texture, 255)
	}
	src := entry.src
	dst_w := src.w
	if max_w > 0 && dst_w > max_w {
		src.w = max_w
		dst_w = max_w
	}
	dst := sdl.FRect{x, y, dst_w, src.h}
	_ = sdl.RenderTexture(s.renderer, texture, &src, &dst)
}

// Stretch/squash a shaped run to an exact pixel width (N * cell_w) so liga/calt ink stays on grid.
@(private)
atlas_blit_fit :: proc(s: ^Shell, x, y: f32, entry: Atlas_Entry, color: Color, target_w: f32) {
	texture := s.atlas.pages[entry.page].texture
	if entry.tint {
		_ = sdl.SetTextureColorMod(texture, color.r, color.g, color.b)
		_ = sdl.SetTextureAlphaMod(texture, color.a)
	} else {
		_ = sdl.SetTextureColorMod(texture, 255, 255, 255)
		_ = sdl.SetTextureAlphaMod(texture, 255)
	}
	src := entry.src
	dst_w := target_w if target_w > 0 else src.w
	dst := sdl.FRect{x, y, dst_w, src.h}
	_ = sdl.RenderTexture(s.renderer, texture, &src, &dst)
}

// Buffer/UI text. Ligatures on → shaped ASCII run (HB liga/calt) fitted to the cell grid;
// ligatures off → one glyph per cell.
@(private)
draw_text_ttf :: proc(s: ^Shell, x, y: f32, line: string, color: Color, style := Text_Style{}) {
	if is_blank_run(line) {
		return
	}
	if s.ligatures && is_ascii_run(line) && !run_has_zero_width(line) {
		cells := rune_cell_count(line)
		if cells > 0 {
			atlas_draw_run(s, x, y, line, color, f32(cells) * cell_size(s), style)
			return
		}
	}
	draw_text_per_cell(s, x, y, line, color, style)
}

@(private)
draw_text_per_cell :: proc(s: ^Shell, x, y: f32, line: string, color: Color, style := Text_Style{}) {
	cw := cell_size(s)
	col := 0
	i := 0
	for i < len(line) {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		if rune_zero_width_cell(r) {
			i += size
			continue
		}
		if r != ' ' && r != '\t' {
			atlas_draw_glyph(s, x + f32(col) * cw, y, line[i:i + size], color, style)
		}
		col += 1
		i += size
	}
}

@(private)
run_has_zero_width :: proc(line: string) -> bool {
	for r in line {
		if rune_zero_width_cell(r) {
			return true
		}
	}
	return false
}

@(private)
rune_cell_count :: proc(line: string) -> int {
	n := 0
	for r in line {
		if !rune_zero_width_cell(r) {
			n += 1
		}
	}
	return n
}

@(private)
rune_zero_width_cell :: proc(r: rune) -> bool {
	u := u32(r)
	return (u >= 0x200C && u <= 0x200D) ||
		u == 0xFEFF ||
		(u >= 0xFE00 && u <= 0xFE0F) ||
		(u >= 0xE0100 && u <= 0xE01EF)
}

// Shaped multi-char ASCII run (HB liga/calt via RenderText_Blended), fitted to target_w.
@(private)
atlas_draw_run :: proc(s: ^Shell, x, y: f32, run: string, color: Color, target_w: f32, style := Text_Style{}) {
	if len(run) == 0 {
		return
	}
	tint := is_ascii_run(run)
	rgba := u32(0) if tint else pack_rgba(color)
	key := atlas_key(run, rgba, s.atlas.generation, style)

	if entry, found := s.atlas.entries[key]; found {
		if entry.text == run {
			s.atlas.hits += 1
			atlas_blit_fit(s, x, y, entry, color, target_w)
			return
		}
		s.atlas.uncached += 1
		draw_run_uncached_fit(s, x, y, run, color, target_w, style)
		return
	}

	s.atlas.misses += 1
	raster_color := Color{255, 255, 255, 255} if tint else color
	surface := render_run_surface(s, run, raster_color, style)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)

	if entry, ok := atlas_insert(s, surface, run, tint); ok {
		s.atlas.entries[key] = entry
		atlas_blit_fit(s, x, y, entry, color, target_w)
		return
	}
	s.atlas.uncached += 1
	draw_run_uncached_fit(s, x, y, run, color, target_w, style)
}

@(private)
// One-shot shaped run (atlas full or wider than ATLAS_MAX_RUN_W). Color is baked into the
// surface — do not ColorMod again (that double-tints and muddies long ACP/input lines once
// they cross the atlas width cap; short cached runs stay white+mod and looked fine).
draw_run_uncached_fit :: proc(s: ^Shell, x, y: f32, run: string, color: Color, target_w: f32, style := Text_Style{}) {
	surface := render_run_surface(s, run, color, style)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)
	texture := sdl.CreateTextureFromSurface(s.renderer, surface)
	if texture == nil {
		return
	}
	defer sdl.DestroyTexture(texture)
	dst_w := target_w if target_w > 0 else f32(surface.w)
	dst := sdl.FRect{x, y, dst_w, f32(surface.h)}
	_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
}

// Rasterize / cache / blit one codepoint (or short cluster string) at a pixel origin.
@(private)
atlas_draw_glyph :: proc(s: ^Shell, x, y: f32, glyph: string, color: Color, style := Text_Style{}) {
	if len(glyph) == 0 {
		return
	}
	tint := is_ascii_run(glyph)
	rgba := u32(0) if tint else pack_rgba(color)
	key := atlas_key(glyph, rgba, s.atlas.generation, style)

	cw := cell_size(s)
	if entry, found := s.atlas.entries[key]; found {
		if entry.text == glyph {
			s.atlas.hits += 1
			atlas_blit_width(s, x, y, entry, color, cw)
			return
		}
		s.atlas.uncached += 1
		draw_glyph_uncached(s, x, y, glyph, color, cw, style)
		return
	}

	s.atlas.misses += 1
	raster_color := Color{255, 255, 255, 255} if tint else color
	surface := render_run_surface(s, glyph, raster_color, style)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)

	if entry, ok := atlas_insert(s, surface, glyph, tint); ok {
		s.atlas.entries[key] = entry
		atlas_blit_width(s, x, y, entry, color, cw)
		return
	}
	s.atlas.uncached += 1
	if tint {
		texture := sdl.CreateTextureFromSurface(s.renderer, surface)
		if texture == nil {
			return
		}
		defer sdl.DestroyTexture(texture)
		_ = sdl.SetTextureColorMod(texture, color.r, color.g, color.b)
		_ = sdl.SetTextureAlphaMod(texture, color.a)
		dst_w := f32(surface.w)
		if cw > 0 && dst_w > cw {
			dst_w = cw
		}
		dst := sdl.FRect{x, y, dst_w, f32(surface.h)}
		_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
		return
	}
	draw_run_direct(s, x, y, surface)
}

@(private)
draw_glyph_uncached :: proc(s: ^Shell, x, y: f32, glyph: string, color: Color, max_w: f32 = 0, style := Text_Style{}) {
	surface := render_run_surface(s, glyph, color, style)
	if surface == nil {
		return
	}
	defer sdl.DestroySurface(surface)
	texture := sdl.CreateTextureFromSurface(s.renderer, surface)
	if texture == nil {
		return
	}
	defer sdl.DestroyTexture(texture)
	dst_w := f32(surface.w)
	if max_w > 0 && dst_w > max_w {
		dst_w = max_w
	}
	dst := sdl.FRect{x, y, dst_w, f32(surface.h)}
	_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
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
