// Package shell owns the SDL3 window and renderer that host the editor.
package shell

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import "libs:input"
import "libs:settings"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Options :: struct {
	title:       cstring,
	width:       i32,
	height:      i32,
	hidden:      bool,
	transparent: bool, // SDL WINDOW_TRANSPARENT for compositor materials
}

DEFAULT_OPTIONS :: Options {
	title       = "Volt",
	width       = 1280,
	height      = 800,
	hidden      = false,
	transparent = false,
}

Color :: struct {
	r, g, b, a: u8,
}

// Theme `;bold` / `;italic` — painted with real weight faces when present (see font_for_style).
Text_Style_Flag :: enum u8 {
	Bold,
	Italic,
}

Text_Style :: distinct bit_set[Text_Style_Flag; u8]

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

// Fallback cell size when the UI font is not loaded (SDL debug text).
DEBUG_CELL_SIZE :: f32(sdl.DEBUG_TEXT_FONT_CHARACTER_SIZE)

Shell :: struct {
	window:    ^sdl.Window,
	renderer:  ^sdl.Renderer,
	running:   bool,
	font:      ^ttf.Font,
	font_path: string,
	// Real weight/slant faces beside `font` (Regular). Missing faces fall back to Regular;
	// italic-only may use a Regular copy with SDL italic when no Italic file exists.
	// Never faux-bold via SetFontStyle — that breaks the monospace cell grid.
	font_bold:         ^ttf.Font,
	font_italic:       ^ttf.Font,
	font_bold_italic:  ^ttf.Font,
	// Optional color-emoji font, registered as an SDL_ttf fallback of `font`.
	emoji_font: ^ttf.Font,
	// Bundled icon fonts from assets/font (NFM, Font Awesome, …) chained after emoji.
	// Same set Rust loads at startup — not Segoe / system symbol fonts.
	icon_fonts: [dynamic]^ttf.Font,
	atlas:      Text_Atlas,
	images:     Image_Cache,
	stats:     Frame_Stats,
	// When true, ASCII atlas runs are HarfBuzz-shaped (liga/calt) and fitted to N*cell_w.
	ligatures: bool,
	cell_w:    f32,
	cell_h:    f32,
	line_gap:  f32,
	// Text queued by inject_text. SDL keeps only the pointer, so it lives until poll drains it.
	injected:  [dynamic]cstring,
	// Active drawing viewport (pane): drawing is offset to and clipped by it, and `output_size`
	// reports its size. `view_set` false means the whole window.
	view:      sdl.Rect,
	view_set:  bool,
	// Mouse events from the last poll, and ones queued by inject_mouse for the next.
	mouse:          [dynamic]input.Mouse,
	mouse_injected: [dynamic]input.Mouse,
}

open :: proc(options := DEFAULT_OPTIONS) -> (s: Shell, ok: bool) {
	if !sdl.Init(sdl.INIT_VIDEO) {
		fmt.eprintfln("shell: SDL_Init failed: %s", sdl.GetError())
		return {}, false
	}

	// HIGH_PIXEL_DENSITY stays off until layout is DPI-aware; debug glyphs were tiny with it.
	flags := sdl.WINDOW_RESIZABLE
	if options.hidden {
		flags |= sdl.WINDOW_HIDDEN
	}
	if options.transparent {
		flags |= sdl.WINDOW_TRANSPARENT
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

	s.cell_w = DEBUG_CELL_SIZE
	s.cell_h = DEBUG_CELL_SIZE
	s.line_gap = 2
	s.ligatures = true
	s.running = true
	if flag, found := os.lookup_env("VOLT_FPS_LOG", context.temp_allocator); found && flag != "" && flag != "0" {
		s.stats.enabled = true
	}
	return s, true
}

// Loads the UI font from `request` (family name or path) at `pt_size`. A non-empty
// `emoji_request` also loads an emoji font used for codepoints the main font lacks.
// Any font change invalidates the text atlas.
set_font :: proc(
	s: ^Shell,
	request: string,
	pt_size: int,
	line_height: f32 = 1.0,
	emoji_request: string = "",
	emoji_pt_size: int = 0,
) -> bool {
	clear_font(s)
	atlas_invalidate(s)
	path := resolve_font_path(request)
	if path == "" {
		s.cell_w = DEBUG_CELL_SIZE
		s.cell_h = DEBUG_CELL_SIZE
		return false
	}
	if ttf.WasInit() == 0 {
		if !ttf.Init() {
			fmt.eprintfln("shell: TTF_Init failed: %s", sdl.GetError())
			delete(path)
			s.cell_w = DEBUG_CELL_SIZE
			s.cell_h = DEBUG_CELL_SIZE
			return false
		}
	}
	c_path := strings.clone_to_cstring(path)
	defer delete(c_path)
	size := f32(pt_size if pt_size > 0 else 20)
	font := ttf.OpenFont(c_path, size)
	if font == nil {
		fmt.eprintfln("shell: TTF_OpenFont(%s) failed: %s", path, sdl.GetError())
		delete(path)
		s.cell_w = DEBUG_CELL_SIZE
		s.cell_h = DEBUG_CELL_SIZE
		return false
	}
	s.font = font
	s.font_path = path
	load_styled_fonts(s, path, size)
	if s.font_bold != nil {
		fmt.eprintfln("volt: bold face loaded beside %s", filepath.base(path))
	}
	height := f32(ttf.GetFontHeight(font))
	if height <= 0 {
		height = size
	}
	// Prefer measure of advance for 'M'; fall back to a monospace estimate.
	minx: i32 = 0
	maxx: i32 = 0
	miny: i32 = 0
	maxy: i32 = 0
	advance: i32 = 0
	if ttf.GetGlyphMetrics(font, u32('M'), &minx, &maxx, &miny, &maxy, &advance) && advance > 0 {
		s.cell_w = f32(advance)
	} else {
		s.cell_w = height * 0.6
	}
	s.cell_h = height * (line_height if line_height > 0 else 1.0)
	s.line_gap = max(s.cell_h - height, 0)
	apply_ligatures(s, s.ligatures)
	load_emoji_font(s, emoji_request, emoji_pt_size, size)
	load_icon_fonts(s, size)
	return true
}

// Opens Bold / Italic / BoldItalic siblings of `regular_path`, or a Regular copy with
// synthetic italic when no Italic file exists. Bold never uses SetFontStyle faux-bold.
@(private)
load_styled_fonts :: proc(s: ^Shell, regular_path: string, size: f32) {
	s.font_bold = open_styled_face(regular_path, size, {.Bold}, false)
	s.font_italic = open_styled_face(regular_path, size, {.Italic}, true)
	s.font_bold_italic = open_styled_face(regular_path, size, {.Bold, .Italic}, true)
}

@(private)
open_styled_face :: proc(regular_path: string, size: f32, style: Text_Style, allow_synthetic_italic: bool) -> ^ttf.Font {
	if style == {} {
		return nil
	}
	path := styled_font_path(regular_path, style, context.temp_allocator)
	if path != "" && path != regular_path {
		c_path := strings.clone_to_cstring(path, context.temp_allocator)
		font := ttf.OpenFont(c_path, size)
		if font != nil {
			ttf.SetFontKerning(font, false)
			return font
		}
	}
	// No real face: italic may faux-slant a separate Regular open; bold stays Regular (no paint).
	if allow_synthetic_italic && .Italic in style && .Bold not_in style {
		c_path := strings.clone_to_cstring(regular_path, context.temp_allocator)
		font := ttf.OpenFont(c_path, size)
		if font != nil {
			ttf.SetFontKerning(font, false)
			ttf.SetFontStyle(font, {.ITALIC})
			return font
		}
	}
	return nil
}

// Font for theme text style; Regular when the styled face was not loaded.
font_for_style :: proc(s: ^Shell, style: Text_Style) -> ^ttf.Font {
	if .Bold in style && .Italic in style && s.font_bold_italic != nil {
		return s.font_bold_italic
	}
	if .Bold in style && .Italic not_in style && s.font_bold != nil {
		return s.font_bold
	}
	if .Italic in style && .Bold not_in style && s.font_italic != nil {
		return s.font_italic
	}
	if .Bold in style && .Italic in style {
		if s.font_bold != nil {
			return s.font_bold
		}
		if s.font_italic != nil {
			return s.font_italic
		}
	}
	return s.font
}

// Ligature preference. FreeType kerning stays OFF (pair kerning vs cell grid). When enabled,
// ASCII runs use HB-shaped RenderText_Blended (liga/calt) fitted to N*cell_w.
apply_ligatures :: proc(s: ^Shell, enabled: bool) {
	changed := s.ligatures != enabled
	s.ligatures = enabled
	if s.font == nil {
		return
	}
	ttf.SetFontKerning(s.font, false)
	if s.font_bold != nil {
		ttf.SetFontKerning(s.font_bold, false)
	}
	if s.font_italic != nil {
		ttf.SetFontKerning(s.font_italic, false)
	}
	if s.font_bold_italic != nil {
		ttf.SetFontKerning(s.font_bold_italic, false)
	}
	if changed {
		atlas_invalidate(s)
	}
}

// True when buffer/UI ASCII text uses shaped liga/calt runs (HarfBuzz via SDL_ttf).
text_ligatures_active :: proc(s: ^Shell) -> bool {
	return s.ligatures && s.font != nil
}

// True when SDL_ttf reports FreeType kerning enabled on the UI font (should stay false).
font_kerning_enabled :: proc(s: ^Shell) -> bool {
	if s.font == nil {
		return false
	}
	return ttf.GetFontKerning(s.font)
}

// Opens the emoji font and chains it behind the main font. Failure is non-fatal.
@(private)
load_emoji_font :: proc(s: ^Shell, request: string, pt_size: int, fallback_size: f32) {
	if strings.trim_space(request) == "" {
		return
	}
	path := resolve_emoji_font_path(request)
	if path == "" {
		return
	}
	defer delete(path)
	c_path := strings.clone_to_cstring(path)
	defer delete(c_path)
	emoji := ttf.OpenFont(c_path, f32(pt_size) if pt_size > 0 else fallback_size)
	if emoji == nil {
		return
	}
	if !ttf.AddFallbackFont(s.font, emoji) {
		ttf.CloseFont(emoji)
		return
	}
	s.emoji_font = emoji
}

// Same order as Rust BUNDLED_ICON_FONT_FILES (NFM first, Font Awesome among assets).
@(private)
BUNDLED_ICON_FONT_FILES :: [?]string {
	"NFM.ttf",
	"all-the-icons.ttf",
	"file-icons.ttf",
	"fontawesome.ttf",
	"material-design-icons.ttf",
	"octicons.ttf",
	"weathericons.ttf",
}

// Rust SYSTEM_ICON_FONT_CANDIDATES — last-resort after assets (misc technical brackets etc.).
@(private)
SYSTEM_ICON_FONT_CANDIDATES :: [?]string {
	`C:\Windows\Fonts\seguisym.ttf`,
	`C:\Windows\Fonts\eufont.ttf`,
}

// Chains assets/font icon fonts as SDL_ttf fallbacks of the primary UI font.
// Then system symbol fonts (Rust parity) for glyphs assets lack (U+23AA, U+22EF, …).
@(private)
load_icon_fonts :: proc(s: ^Shell, size: f32) {
	if s.font == nil {
		return
	}
	if s.icon_fonts.allocator.procedure == nil {
		s.icon_fonts.allocator = context.allocator
	}
	dir := settings.fonts_dir(context.allocator)
	if dir != "" {
		defer delete(dir)
		for name in BUNDLED_ICON_FONT_FILES {
			path, join_err := filepath.join({dir, name}, context.temp_allocator)
			if join_err != nil || !os.exists(path) {
				continue
			}
			append_icon_font(s, path, size)
		}
	}
	for path in SYSTEM_ICON_FONT_CANDIDATES {
		if os.exists(path) {
			append_icon_font(s, path, size)
		}
	}
}

@(private)
append_icon_font :: proc(s: ^Shell, path: string, size: f32) {
	c_path := strings.clone_to_cstring(path, context.temp_allocator)
	font := ttf.OpenFont(c_path, size)
	if font == nil {
		return
	}
	// Rust `normalized_raster_pixel_size`: scale so icon line height matches the primary UI font.
	if s.font != nil {
		primary_h := ttf.GetFontHeight(s.font)
		icon_h := ttf.GetFontHeight(font)
		if primary_h > 0 && icon_h > 0 && abs(icon_h - primary_h) > 1 {
			ttf.CloseFont(font)
			adjusted := size * f32(primary_h) / f32(icon_h)
			font = ttf.OpenFont(c_path, max(adjusted, 1))
			if font == nil {
				return
			}
		}
	}
	if !ttf.AddFallbackFont(s.font, font) {
		ttf.CloseFont(font)
		return
	}
	append(&s.icon_fonts, font)
}

icon_font_count :: proc(s: ^Shell) -> int {
	return len(s.icon_fonts)
}

// True when a font we will actually paint with has a glyph for `ch`.
covers_glyph :: proc(s: ^Shell, ch: rune) -> bool {
	prefer_icon := is_private_use_rune(ch) || is_symbol_like_rune(ch)
	if prefer_icon {
		for font in s.icon_fonts {
			if font != nil && ttf.FontHasGlyph(font, u32(ch)) {
				return true
			}
		}
		return s.emoji_font != nil && ttf.FontHasGlyph(s.emoji_font, u32(ch))
	}
	if s.font != nil && ttf.FontHasGlyph(s.font, u32(ch)) {
		return true
	}
	for font in s.icon_fonts {
		if font != nil && ttf.FontHasGlyph(font, u32(ch)) {
			return true
		}
	}
	return s.emoji_font != nil && ttf.FontHasGlyph(s.emoji_font, u32(ch))
}

// Private Use / symbol-like ranges — prefer bundled icon fonts even when the UI font
// claims a glyph (Berkeley often maps PUA to empty .notdef). Matches Rust FontRole.
@(private)
is_private_use_rune :: proc(ch: rune) -> bool {
	c := u32(ch)
	return (c >= 0xE000 && c <= 0xF8FF) ||
		(c >= 0xF0000 && c <= 0xFFFFD) ||
		(c >= 0x100000 && c <= 0x10FFFD)
}

@(private)
is_symbol_like_rune :: proc(ch: rune) -> bool {
	c := u32(ch)
	return (c >= 0x2190 && c <= 0x21FF) ||
		(c >= 0x2200 && c <= 0x22FF) || // Math ops (⋯ U+22EF)
		(c >= 0x2300 && c <= 0x23FF) ||
		(c >= 0x2500 && c <= 0x257F) ||
		(c >= 0x2580 && c <= 0x259F) ||
		(c >= 0x25A0 && c <= 0x25FF) ||
		(c >= 0x2600 && c <= 0x27BF) ||
		(c >= 0x2B00 && c <= 0x2BFF)
}

@(private)
is_emoji_rune :: proc(ch: rune) -> bool {
	c := u32(ch)
	return (c >= 0x1F000 && c <= 0x1FAFF) ||
		(c >= 0x2600 && c <= 0x27BF) ||
		(c >= 0xFE00 && c <= 0xFE0F)
}

// Font that covers `ch`. Icon fonts win for PUA/symbol-like (Rust font_role_for_char).
// Never paint PUA/symbol via primary — Berkeley often "has" empty .notdef tofu boxes.
@(private)
font_for_rune :: proc(s: ^Shell, ch: rune) -> ^ttf.Font {
	prefer_icon := is_private_use_rune(ch) || is_symbol_like_rune(ch)
	if is_emoji_rune(ch) && s.emoji_font != nil && ttf.FontHasGlyph(s.emoji_font, u32(ch)) {
		return s.emoji_font
	}
	if prefer_icon {
		for font in s.icon_fonts {
			if font != nil && ttf.FontHasGlyph(font, u32(ch)) {
				return font
			}
		}
		return nil
	}
	if s.font != nil && ttf.FontHasGlyph(s.font, u32(ch)) {
		return s.font
	}
	for font in s.icon_fonts {
		if font != nil && ttf.FontHasGlyph(font, u32(ch)) {
			return font
		}
	}
	if s.emoji_font != nil && ttf.FontHasGlyph(s.emoji_font, u32(ch)) {
		return s.emoji_font
	}
	return nil
}

// True when `ch` should paint from a bundled icon/emoji font (not the primary atlas path).
prefers_icon_glyph :: proc(ch: rune) -> bool {
	return is_private_use_rune(ch) || is_symbol_like_rune(ch) || is_emoji_rune(ch)
}

// Draws one cell-aligned glyph, picking the icon font when the UI font lacks the codepoint.
// Used by the terminal so powerline / FA / nerd symbols resolve like Rust FontSet.
draw_cell_glyph :: proc(s: ^Shell, x, y: f32, ch: rune, color := DEFAULT_FOREGROUND) {
	if ch == 0 || ch == ' ' || ch < 0x20 || ch == 0x7f {
		return
	}
	font := font_for_rune(s, ch)
	if font == nil {
		return
	}
	buf, n := utf8.encode_rune(ch)
	text := string(buf[:n])
	if font == s.font {
		draw_text_ttf(s, x, y, text, color)
		return
	}
	draw_text_with_font(s, font, x, y, text, color)
}

cell_size :: proc(s: ^Shell) -> f32 {
	return s.cell_w if s.cell_w > 0 else DEBUG_CELL_SIZE
}

line_height :: proc(s: ^Shell) -> f32 {
	return s.cell_h if s.cell_h > 0 else DEBUG_CELL_SIZE
}

// Monotonic milliseconds (SDL_GetTicks). Used for leader/ambiguous key-sequence timeouts.
ticks_ms :: proc() -> u64 {
	return u64(sdl.GetTicks())
}

// Drains pending SDL events into `events` (text and key chords the editor understands).
// Text in the appended events is owned by the caller; release with input.destroy_events.
// Returns false once the shell should stop.
TRACE_INPUT :: #config(VOLT_TRACE_INPUT, false)

poll :: proc(s: ^Shell, events: ^[dynamic]input.Event) -> bool {
	if !s.running {
		return false
	}

	clear(&s.mouse)
	append(&s.mouse, ..s.mouse_injected[:])
	clear(&s.mouse_injected)
	event: sdl.Event
	for sdl.PollEvent(&event) {
		when TRACE_INPUT {
			#partial switch event.type {
			case .KEY_DOWN:
				fmt.eprintfln("KEY_DOWN key=%x scancode=%v mod=%v", u32(event.key.key), event.key.scancode, event.key.mod)
			case .TEXT_INPUT:
				fmt.eprintfln("TEXT %q", string(event.text.text))
			}
		}
		#partial switch event.type {
		case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
			if button, ok := mouse_button(event.button.button); ok {
				append(&s.mouse, input.Mouse{
					kind   = .Down if event.type == .MOUSE_BUTTON_DOWN else .Up,
					x      = event.button.x,
					y      = event.button.y,
					button = button,
					clicks = int(event.button.clicks),
					mods   = mouse_mods(),
				})
			}
		case .MOUSE_MOTION:
			append(&s.mouse, input.Mouse{kind = .Move, x = event.motion.x, y = event.motion.y, mods = mouse_mods()})
		case .MOUSE_WHEEL:
			steps := event.wheel.y
			if event.wheel.direction == .FLIPPED {
				steps = -steps
			}
			append(&s.mouse, input.Mouse{kind = .Wheel, x = event.wheel.mouse_x, y = event.wheel.mouse_y, wheel = steps, mods = mouse_mods()})
		case .QUIT, .WINDOW_CLOSE_REQUESTED:
			s.running = false
		case .TEXT_INPUT:
			append(events, input.Text{text = strings.clone(string(event.text.text))})
		case .KEY_DOWN:
			if chord, ok := chord_from_key(event.key); ok {
				// Held Backspace, arrows, ctrl+d … repeat; Escape and F-keys (toggles) do not.
				if event.key.repeat && (chord.key == input.KEY_ESCAPE || chord.key >= input.KEY_F1 && chord.key <= input.KEY_F1 + 11) {
					continue
				}
				append(events, chord)
			}
		}
	}
	free_injected(s)
	return s.running
}

// Clears the back buffer. When `opacity` < 1 (Rust Surface mode), clear to a
// fully transparent frame so later pane fills are the only opacity layer —
// never pre-tint the clear or chrome stacks darker than configured.
begin_frame :: proc(s: ^Shell, background := DEFAULT_BACKGROUND, opacity: f32 = 1) {
	atlas_begin_frame(s)
	_ = sdl.SetRenderDrawBlendMode(s.renderer, sdl.BLENDMODE_BLEND)
	if opacity < 1 {
		sdl.SetRenderDrawColor(s.renderer, background.r, background.g, background.b, 0)
	} else {
		sdl.SetRenderDrawColor(s.renderer, background.r, background.g, background.b, background.a)
	}
	sdl.RenderClear(s.renderer)
}

// Fills a pixel rectangle with `color`.
fill_rect :: proc(s: ^Shell, x, y, w, h: f32, color: Color) {
	if color.a < 255 {
		_ = sdl.SetRenderDrawBlendMode(s.renderer, sdl.BLENDMODE_BLEND)
	}
	sdl.SetRenderDrawColor(s.renderer, color.r, color.g, color.b, color.a)
	rect := sdl.FRect{x, y, w, h}
	sdl.RenderFillRect(s.renderer, &rect)
}

// Axis-aligned rounded rect. `radius` clamped to half the shorter side.
// Cap rows fill the full circle chord (not split left/right), so thin bars
// (insert caret) keep a solid tip instead of a 1px center gap when mid_w <= 0.
fill_rounded_rect :: proc(s: ^Shell, x, y, w, h: f32, radius: int, color: Color) {
	if w <= 0 || h <= 0 {
		return
	}
	r := f32(radius)
	if r <= 0 {
		fill_rect(s, x, y, w, h, color)
		return
	}
	r = min(r, min(w, h) * 0.5)
	if r <= 0 {
		fill_rect(s, x, y, w, h, color)
		return
	}
	// Body: full-width band between the corner caps.
	if h > 2 * r {
		fill_rect(s, x, y + r, w, h - 2 * r, color)
	}
	// Cap rows: one chord per scanline so the center stays filled on capsules.
	rr := r * r
	n := max(int(math.ceil(r)), 1)
	for i in 0 ..< n {
		dist_y := r - (f32(i) + 0.5)
		dx := r if dist_y <= 0 else math.sqrt(max(rr - dist_y * dist_y, 0))
		chord := max(w - 2 * r + 2 * dx, 0)
		if chord <= 0 {
			continue
		}
		xi := x + r - dx
		fill_rect(s, xi, y + f32(i), chord, 1, color)
		fill_rect(s, xi, y + h - f32(i) - 1, chord, 1, color)
	}
}

// Like fill_rounded_rect but only the top edge is rounded (ACP/plugin header bands).
fill_top_rounded_rect :: proc(s: ^Shell, x, y, w, h: f32, radius: int, color: Color) {
	if w <= 0 || h <= 0 {
		return
	}
	r := f32(radius)
	if r <= 0 {
		fill_rect(s, x, y, w, h, color)
		return
	}
	r = min(r, min(w * 0.5, h))
	if r <= 0 {
		fill_rect(s, x, y, w, h, color)
		return
	}
	if h > r {
		fill_rect(s, x, y + r, w, h - r, color)
	}
	rr := r * r
	n := max(int(math.ceil(r)), 1)
	for i in 0 ..< n {
		dist_y := r - (f32(i) + 0.5)
		dx := r if dist_y <= 0 else math.sqrt(max(rr - dist_y * dist_y, 0))
		chord := max(w - 2 * r + 2 * dx, 0)
		if chord <= 0 {
			continue
		}
		fill_rect(s, x + r - dx, y + f32(i), chord, 1, color)
	}
}

// The platform window handle that child views such as web pages attach to;
// nil where SDL does not expose one.
// Windows: HWND. macOS: NSWindow*. Linux: prefers X11 Window number pointer; Wayland surface next.
native_window :: proc(s: ^Shell) -> rawptr {
	if s.window == nil {
		return nil
	}
	props := sdl.GetWindowProperties(s.window)
	when ODIN_OS == .Windows {
		return sdl.GetPointerProperty(props, sdl.PROP_WINDOW_WIN32_HWND_POINTER, nil)
	} else when ODIN_OS == .Darwin {
		return sdl.GetPointerProperty(props, sdl.PROP_WINDOW_COCOA_WINDOW_POINTER, nil)
	} else {
		if x11 := sdl.GetPointerProperty(props, sdl.PROP_WINDOW_X11_WINDOW_NUMBER, nil); x11 != nil {
			return x11
		}
		return sdl.GetPointerProperty(props, sdl.PROP_WINDOW_WAYLAND_SURFACE_POINTER, nil)
	}
}

// Size in pixels of the render output.
output_size :: proc(s: ^Shell) -> (w, h: f32) {
	if s.view_set {
		return f32(s.view.w), f32(s.view.h)
	}
	return window_output_size(s)
}

// Size of the whole render target, ignoring any viewport.
window_output_size :: proc(s: ^Shell) -> (w, h: f32) {
	pw, ph: i32
	if sdl.GetCurrentRenderOutputSize(s.renderer, &pw, &ph) {
		return f32(pw), f32(ph)
	}
	return f32(DEFAULT_OPTIONS.width), f32(DEFAULT_OPTIONS.height)
}

// Tab stop used when expanding controls before rasterize. Matches app `TAB_WIDTH`.
DRAW_TAB_WIDTH :: 4

// Expands tabs to spaces and C0/DEL to caret notation so TTF never paints tofu for controls.
// Callers that already expanded (buffer `draw_line_expanded`) pass a clean string and get it back.
expand_line_for_draw :: proc(line: string, allocator := context.temp_allocator) -> string {
	if !line_needs_control_expand(line) {
		return line
	}
	b := strings.builder_make(allocator)
	col := 0
	for r in line {
		switch {
		case r == '\t':
			width := DRAW_TAB_WIDTH - (col % DRAW_TAB_WIDTH)
			for _ in 0 ..< width {
				strings.write_byte(&b, ' ')
			}
			col += width
		case r < 0x20:
			strings.write_byte(&b, '^')
			strings.write_rune(&b, rune(u32(r) + 0x40))
			col += 2
		case r == 0x7f:
			strings.write_string(&b, "^?")
			col += 2
		case:
			strings.write_rune(&b, r)
			col += 1
		}
	}
	return strings.to_string(b)
}

@(private)
line_needs_control_expand :: proc(line: string) -> bool {
	for r in line {
		if r == '\t' || r < 0x20 || r == 0x7f {
			return true
		}
	}
	return false
}

// Draws one line of text with the UI font (TTF) or SDL debug text as fallback.
// Tabs/controls are expanded first (same rule as buffer paint) so overlays cannot tofu.
// Icon/PUA runes are painted per cell (sized + centered); other glyphs use the atlas at
// one codepoint per cell_w so syntax runs and the block caret share the same grid.
draw_text :: proc(s: ^Shell, x, y: f32, line: string, color := DEFAULT_FOREGROUND, style := Text_Style{}) {
	if len(line) == 0 {
		return
	}
	drawn := expand_line_for_draw(line)
	if len(drawn) == 0 {
		return
	}
	if s.font != nil {
		if line_needs_icon_glyphs(drawn) {
			draw_text_mixed(s, x, y, drawn, color, style)
			return
		}
		draw_text_ttf(s, x, y, drawn, color, style)
		return
	}
	c_line := strings.clone_to_cstring(drawn)
	defer delete(c_line)
	sdl.SetRenderDrawColor(s.renderer, color.r, color.g, color.b, color.a)
	sdl.RenderDebugText(s.renderer, x, y, c_line)
}

@(private)
line_needs_icon_glyphs :: proc(line: string) -> bool {
	for ch in line {
		if prefers_icon_glyph(ch) {
			return true
		}
	}
	return false
}

// Mixes atlas runs with cell-fitted icon glyphs so statusline / oil / autocomplete icons
// stay one cell wide and vertically centered (Rust `rasterize_icon_glyph_for_cell`).
@(private)
draw_text_mixed :: proc(s: ^Shell, x, y: f32, line: string, color: Color, style := Text_Style{}) {
	cw := cell_size(s)
	run := strings.builder_make(context.temp_allocator)
	run_x := x
	col := 0
	flush :: proc(s: ^Shell, b: ^strings.Builder, run_x, y: f32, color: Color, style: Text_Style) {
		if strings.builder_len(b^) == 0 {
			return
		}
		draw_text_ttf(s, run_x, y, strings.to_string(b^), color, style)
		strings.builder_reset(b)
	}
	i := 0
	for i < len(line) {
		r, size := utf8.decode_rune_in_string(line[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			size = 1
		}
		if prefers_icon_glyph(r) {
			flush(s, &run, run_x, y, color, style)
			draw_cell_glyph(s, x + f32(col) * cw, y, r, color)
			col += 1
			run_x = x + f32(col) * cw
			i += size
			continue
		}
		strings.write_string(&run, line[i:i + size])
		col += 1
		i += size
	}
	flush(s, &run, run_x, y, color, style)
}

// Renders `line` with an explicit TTF font (icon/emoji fallbacks). Uncached; cell-sized draws.
draw_text_with_font :: proc(s: ^Shell, font: ^ttf.Font, x, y: f32, line: string, color := DEFAULT_FOREGROUND) {
	if font == nil || len(line) == 0 {
		return
	}
	fg := sdl.Color{color.r, color.g, color.b, color.a}
	surface: ^sdl.Surface
	// Single codepoint: RenderGlyph_Blended (more reliable for PUA/nerd icons than text runs).
	r, size := utf8.decode_rune_in_string(line)
	if size == len(line) && r != utf8.RUNE_ERROR {
		surface = ttf.RenderGlyph_Blended(font, u32(r), fg)
	} else {
		bytes, length := ttf.ExpandString(line)
		surface = ttf.RenderText_Blended(font, bytes, length, fg)
	}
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
	dst_h := f32(surface.h)
	cw := cell_size(s)
	ch := line_height(s)
	// Fit into one editor cell (Rust icon width-fit, then height clamp).
	if cw > 0 && dst_w > cw {
		scale := cw / dst_w
		dst_w = cw
		dst_h *= scale
	}
	if ch > 0 && dst_h > ch {
		scale := ch / dst_h
		dst_h = ch
		dst_w *= scale
	}
	ox := max((cw - dst_w) * 0.5, 0) if cw > 0 else 0
	oy := max((ch - dst_h) * 0.5, 0) if ch > 0 else 0
	dst := sdl.FRect{x + ox, y + oy, dst_w, dst_h}
	_ = sdl.RenderTexture(s.renderer, texture, nil, &dst)
}

// Like `draw_text`, with a color as 0xRRGGBBAA.
draw_text_colored :: proc(s: ^Shell, x, y: f32, line: string, rgba: u32) {
	draw_text(s, x, y, line, color_from_rgba(rgba))
}

present :: proc(s: ^Shell) -> bool {
	ok := sdl.RenderPresent(s.renderer)
	frame_stats_present(s)
	return ok && s.running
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
	clear_font(s)
	atlas_destroy(s)
	image_cache_destroy(s)
	sdl.DestroyRenderer(s.renderer)
	sdl.DestroyWindow(s.window)
	if ttf.WasInit() != 0 {
		ttf.Quit()
	}
	sdl.Quit()
	free_injected(s)
	delete(s.injected)
	delete(s.mouse)
	delete(s.mouse_injected)
	s^ = {}
	return true
}

@(private)
clear_font :: proc(s: ^Shell) {
	// Detach fallbacks before closing any font — CloseFont(primary) must not see live fallbacks.
	if s.font != nil {
		ttf.ClearFallbackFonts(s.font)
	}
	if s.emoji_font != nil {
		ttf.CloseFont(s.emoji_font)
		s.emoji_font = nil
	}
	for font in s.icon_fonts {
		if font != nil {
			ttf.CloseFont(font)
		}
	}
	delete(s.icon_fonts)
	s.icon_fonts = {}
	if s.font_bold != nil {
		ttf.CloseFont(s.font_bold)
		s.font_bold = nil
	}
	if s.font_italic != nil {
		ttf.CloseFont(s.font_italic)
		s.font_italic = nil
	}
	if s.font_bold_italic != nil {
		ttf.CloseFont(s.font_bold_italic)
		s.font_bold_italic = nil
	}
	if s.font != nil {
		ttf.CloseFont(s.font)
		s.font = nil
	}
	delete(s.font_path)
	s.font_path = ""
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
	case sdl.K_PAGEUP:
		chord.key = input.KEY_PAGEUP
	case sdl.K_PAGEDOWN:
		chord.key = input.KEY_PAGEDOWN
	case sdl.K_F1 ..= sdl.K_F12:
		chord.key = input.KEY_F1 + rune(key.key - sdl.K_F1)
	case sdl.K_BACKSPACE, sdl.K_TAB, sdl.K_RETURN, sdl.K_ESCAPE, sdl.K_DELETE:
		chord.key = rune(key.key)
	case 0x20 ..= 0x7e: // sdl.K_SPACE is 0x20; matches parse_chord("space") → ' '
		// Unmodified / Shift-only printables (letters, Space, …) arrive as TEXT_INPUT —
		// same as Rust `keydown_chord`. KEY_DOWN here would race TEXT and break leaders.
		if key.mod & (sdl.KMOD_CTRL | sdl.KMOD_ALT) == {} {
			return {}, false
		}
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
	case input.KEY_PAGEUP:
		return sdl.K_PAGEUP
	case input.KEY_PAGEDOWN:
		return sdl.K_PAGEDOWN
	case input.KEY_F1 ..= input.KEY_F12:
		return sdl.K_F1 + sdl.Keycode(key - input.KEY_F1)
	}
	return sdl.Keycode(key)
}

// --- Clipboard ------------------------------------------------------------------------------

// Writes `text` to the system clipboard. False when SDL refuses (no video subsystem).
clipboard_set :: proc(text: string) -> bool {
	ctext := strings.clone_to_cstring(text, context.temp_allocator)
	return sdl.SetClipboardText(ctext)
}

// The system clipboard's text ("" when empty or not text), allocated with `allocator`.
clipboard_get :: proc(allocator := context.allocator) -> string {
	if !sdl.HasClipboardText() {
		return ""
	}
	raw := sdl.GetClipboardText()
	if raw == nil {
		return ""
	}
	defer sdl.free(raw)
	return strings.clone(string(cstring(raw)), allocator)
}


// --- Viewports ------------------------------------------------------------------------------

// Restricts drawing to the rectangle (x, y, w, h) of the window: coordinates become relative to
// its top-left, everything outside is clipped, and `output_size` reports (w, h). Panes draw
// through this so buffer drawing code stays window-agnostic.
set_viewport :: proc(s: ^Shell, x, y, w, h: f32) {
	s.view = {i32(x), i32(y), max(i32(w), 1), max(i32(h), 1)}
	s.view_set = true
	if s.renderer != nil {
		sdl.SetRenderViewport(s.renderer, &s.view)
	}
}

// Back to drawing on the whole window.
reset_viewport :: proc(s: ^Shell) {
	s.view_set = false
	if s.renderer != nil {
		sdl.SetRenderViewport(s.renderer, nil)
	}
}

// Clips drawing to a rectangle (viewport coordinates) until `clear_clip`.
set_clip :: proc(s: ^Shell, x, y, w, h: f32) {
	if s.renderer == nil {
		return
	}
	rect := sdl.Rect{i32(x), i32(y), max(i32(w), 1), max(i32(h), 1)}
	sdl.SetRenderClipRect(s.renderer, &rect)
}

clear_clip :: proc(s: ^Shell) {
	if s.renderer != nil {
		sdl.SetRenderClipRect(s.renderer, nil)
	}
}

// Mouse events gathered by the last poll (window pixels; the window is not high-DPI).
mouse_events :: proc(s: ^Shell) -> []input.Mouse {
	return s.mouse[:]
}

// Queues a mouse event for the next poll, as if the user had used the mouse (Plays).
inject_mouse :: proc(s: ^Shell, m: input.Mouse) {
	append(&s.mouse_injected, m)
}

@(private)
mouse_button :: proc(b: u8) -> (input.Mouse_Button, bool) {
	switch b {
	case sdl.BUTTON_LEFT:
		return .Left, true
	case sdl.BUTTON_MIDDLE:
		return .Middle, true
	case sdl.BUTTON_RIGHT:
		return .Right, true
	}
	return .Left, false
}

@(private)
mouse_mods :: proc() -> input.Modifiers {
	state := sdl.GetModState()
	mods: input.Modifiers
	if state & sdl.KMOD_CTRL != {} {
		mods += {.Ctrl}
	}
	if state & sdl.KMOD_SHIFT != {} {
		mods += {.Shift}
	}
	if state & sdl.KMOD_ALT != {} {
		mods += {.Alt}
	}
	return mods
}
