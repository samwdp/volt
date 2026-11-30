package shell

import "core:encoding/base64"
import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "libs:settings"
import sdl "vendor:sdl3"
import img "vendor:sdl3/image"

// Clipboard image for ACP paste: PNG bytes base64-encoded. Allocator owns the strings.
Clipboard_Image_Data :: struct {
	name:      string,
	mime_type: string,
	data_b64:  string,
}

// Reads an image from the system clipboard via SDL_image. False when none / encode fails.
clipboard_get_image :: proc(allocator := context.allocator) -> (Clipboard_Image_Data, bool) {
	surface := img.GetClipboardImage()
	if surface == nil {
		return {}, false
	}
	defer sdl.DestroySurface(surface)
	dst := sdl.IOFromDynamicMem()
	if dst == nil {
		return {}, false
	}
	if !img.SavePNG_IO(surface, dst, false) {
		_ = sdl.CloseIO(dst)
		return {}, false
	}
	size := sdl.GetIOSize(dst)
	if size <= 0 {
		_ = sdl.CloseIO(dst)
		return {}, false
	}
	_ = sdl.SeekIO(dst, 0, .SEEK_SET)
	bytes := make([]u8, int(size), context.temp_allocator)
	if sdl.ReadIO(dst, raw_data(bytes), uint(size)) != uint(size) {
		_ = sdl.CloseIO(dst)
		return {}, false
	}
	_ = sdl.CloseIO(dst)
	encoded, err := base64.encode(bytes, allocator = allocator)
	if err != nil {
		return {}, false
	}
	return Clipboard_Image_Data {
		name = strings.clone("Image", allocator),
		mime_type = strings.clone("image/png", allocator),
		data_b64 = encoded,
	}, true
}

// Rasterized SVG icons from `assets/` (Rust `load_acp_logo`): one texture per (asset, pixel side),
// cached until `close`. A missing or unreadable asset is cached as nil so it is not retried.
Image_Cache :: struct {
	textures: map[string]^sdl.Texture,
}

// Draws asset `relative` (for example `acp/agent.svg`) fit inside a `side` x `side` pixel slot
// at top-left (x, y). False when the asset cannot be loaded.
draw_asset_icon :: proc(s: ^Shell, relative: string, x, y, side: f32, tint := Color{255, 255, 255, 255}) -> bool {
	px := max(int(side), 1)
	texture := asset_icon_texture(s, relative, px)
	if texture == nil {
		return false
	}
	w, h: f32
	if !sdl.GetTextureSize(texture, &w, &h) || w <= 0 || h <= 0 {
		return false
	}
	scale := min(side / w, side / h)
	dw, dh := w * scale, h * scale
	dst := sdl.FRect{x + (side - dw) * 0.5, y + (side - dh) * 0.5, dw, dh}
	// Bundled icons are white; the tint recolors them for the theme.
	_ = sdl.SetTextureColorMod(texture, tint.r, tint.g, tint.b)
	_ = sdl.SetTextureAlphaMod(texture, tint.a)
	return sdl.RenderTexture(s.renderer, texture, nil, &dst)
}

@(private)
asset_icon_texture :: proc(s: ^Shell, relative: string, px: int) -> ^sdl.Texture {
	key := fmt.tprintf("%s|%d", relative, px)
	if texture, found := s.images.textures[key]; found {
		return texture
	}
	texture := load_svg_texture(s, relative, px)
	if s.images.textures == nil {
		s.images.textures = make(map[string]^sdl.Texture)
	}
	s.images.textures[strings.clone(key)] = texture
	return texture
}

@(private)
load_svg_texture :: proc(s: ^Shell, relative: string, px: int) -> ^sdl.Texture {
	assets := settings.assets_dir(context.temp_allocator)
	if assets == "" {
		return nil
	}
	path, _ := filepath.join({assets, relative}, context.temp_allocator)
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	stream := sdl.IOFromFile(cpath, "rb")
	if stream == nil {
		return nil
	}
	// Height 0 keeps the aspect ratio. LoadSizedSVG_IO leaves the stream open: closed here.
	surface := img.LoadSizedSVG_IO(stream, i32(px), 0)
	_ = sdl.CloseIO(stream)
	if surface == nil {
		return nil
	}
	defer sdl.DestroySurface(surface)
	texture := sdl.CreateTextureFromSurface(s.renderer, surface)
	if texture != nil {
		_ = sdl.SetTextureBlendMode(texture, sdl.BLENDMODE_BLEND)
	}
	return texture
}

@(private)
image_cache_destroy :: proc(s: ^Shell) {
	for key, texture in s.images.textures {
		if texture != nil {
			sdl.DestroyTexture(texture)
		}
		delete(key)
	}
	delete(s.images.textures)
	s.images = {}
}
