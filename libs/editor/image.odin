package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:model"
import "libs:syntax"

IMAGE_ZOOM_STEP :: f32(1.25)
IMAGE_ZOOM_MIN :: f32(0.1)
IMAGE_ZOOM_MAX :: f32(8.0)

// True when `path` should open as an Image Buffer (raster or SVG).
image_format_for_path :: proc(path: string) -> (model.Image_Format, bool) {
	ext := strings.trim_prefix(strings.to_lower(filepath.ext(path), context.temp_allocator), ".")
	switch ext {
	case "svg":
		return .Svg, true
	case "png", "jpg", "jpeg", "gif", "webp", "ico", "bmp", "tif", "tiff":
		return .Raster, true
	}
	return .None, false
}

// Opens `path` as an Image Buffer (or refocuses an existing path Buffer).
open_image_file :: proc(e: ^Editor, path: string, format: model.Image_Format) -> bool {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return false
	}
	if existing := model.find_path_buffer(workspace, path); existing != nil {
		return model.focus_buffer(workspace, existing.id)
	}
	if !os.exists(path) {
		return false
	}
	id := model.create_buffer(&e.model, workspace, filepath.base(path), .Image)
	b := model.find_buffer(workspace, id)
	b.path = strings.clone(path, e.model.allocator)
	b.image_format = format
	b.image_mode = .Rendered
	b.image_zoom = 1
	b.line_wrap = false
	if format == .Svg {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil {
			_ = model.remove_buffer(&e.model, workspace, id, model.NO_BUFFER)
			return false
		}
		buffer.load(&b.text, string(data))
		b.saved_gen = b.text.edit_gen
		if language, found := syntax.language_for_path(&e.syntax, path); found {
			b.language = language
		}
	} else {
		// Status line for empty-text fallbacks; paint path draws the texture.
		buffer.load(&b.text, fmt.tprintf("image: %s", filepath.base(path)))
		b.saved_gen = b.text.edit_gen
	}
	reset_vim_pending(e)
	return model.focus_buffer(workspace, id)
}

image_zoom_in :: proc(e: ^Editor) -> bool {
	return image_adjust_zoom(e, IMAGE_ZOOM_STEP)
}

image_zoom_out :: proc(e: ^Editor) -> bool {
	return image_adjust_zoom(e, 1 / IMAGE_ZOOM_STEP)
}

image_zoom_reset :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .Image || b.image_mode != .Rendered {
		return false
	}
	if abs_f32(b.image_zoom - 1) < 0.0001 {
		return false
	}
	b.image_zoom = 1
	return true
}

// SVG rendered ↔ source. On a calculator Buffer, runs evaluate (shared Ctrl+c Ctrl+c chord).
image_toggle_mode :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b != nil && b.kind == .Image && b.image_format == .Svg {
		switch b.image_mode {
		case .Rendered:
			b.image_mode = .Source
			b.line_wrap = true
		case .Source:
			b.image_mode = .Rendered
			b.line_wrap = false
		}
		return true
	}
	if b != nil && (b.kind == .Calculator || b.kind == .Calculator_Output) {
		calculator_evaluate(e)
	}
	return false
}

@(private)
image_adjust_zoom :: proc(e: ^Editor, factor: f32) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .Image || b.image_mode != .Rendered {
		return false
	}
	next := clamp(b.image_zoom * factor, IMAGE_ZOOM_MIN, IMAGE_ZOOM_MAX)
	if abs_f32(next - b.image_zoom) < 0.0001 {
		return false
	}
	b.image_zoom = next
	return true
}

@(private)
abs_f32 :: proc(v: f32) -> f32 {
	return -v if v < 0 else v
}
