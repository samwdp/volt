package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "libs:buffer"
import "libs:model"
import win "core:sys/windows"

// True when `path` should open as a Pdf Buffer.
is_pdf_path :: proc(path: string) -> bool {
	ext := strings.trim_prefix(strings.to_lower(filepath.ext(path), context.temp_allocator), ".")
	return ext == "pdf"
}

// Opens `path` as a lean Pdf Buffer: text stub + external-open command.
// Page preview (pdftocairo) is intentionally not wired yet.
open_pdf_file :: proc(e: ^Editor, path: string) -> bool {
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
	id := model.create_buffer(&e.model, workspace, filepath.base(path), .Pdf)
	b := model.find_buffer(workspace, id)
	b.path = strings.clone(path, e.model.allocator)
	b.pdf_page = 1
	b.pdf_page_count = 1
	b.line_wrap = true
	stub := fmt.tprintf(
		"PDF: %s\n\n" +
		"Native page preview is not built yet (planned: pdftocairo PNG blit).\n" +
		"Open in the system viewer: pdf.open-external  (or oil g o on the file).\n" +
		"Commands pdf.next-page / pdf.previous-page are stubs until preview lands.\n",
		path,
	)
	buffer.load(&b.text, stub)
	b.saved_gen = b.text.edit_gen
	reset_vim_pending(e)
	return model.focus_buffer(workspace, id)
}

// Opens the focused Pdf (or path-backed) Buffer with the OS association.
pdf_open_external :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || len(b.path) == 0 {
		log_message(e, "pdf.open-external: no path on focused Buffer")
		return false
	}
	return open_path_external(e, b.path)
}

pdf_next_page :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .Pdf {
		return false
	}
	// Stub: no renderer yet; keep page cursor in range for a future preview path.
	if b.pdf_page_count < 1 {
		b.pdf_page_count = 1
	}
	if b.pdf_page >= b.pdf_page_count {
		log_message(e, "pdf.next-page: preview not available (pdftocairo later)")
		return false
	}
	b.pdf_page += 1
	log_message(e, fmt.tprintf("pdf: page %d/%d (preview stub)", b.pdf_page, b.pdf_page_count))
	return true
}

pdf_previous_page :: proc(e: ^Editor) -> bool {
	b := model.focused_buffer(&e.model)
	if b == nil || b.kind != .Pdf {
		return false
	}
	if b.pdf_page <= 1 {
		log_message(e, "pdf.previous-page: preview not available (pdftocairo later)")
		return false
	}
	b.pdf_page -= 1
	log_message(e, fmt.tprintf("pdf: page %d/%d (preview stub)", b.pdf_page, b.pdf_page_count))
	return true
}

// OS default handler for an absolute path (Explorer / xdg-open / open). Shared with oil.
open_path_external :: proc(e: ^Editor, path: string) -> bool {
	when ODIN_OS == .Windows {
		native, _ := strings.replace_all(path, "/", "\\", context.temp_allocator)
		result := win.ShellExecuteW(
			nil,
			win.utf8_to_wstring("open"),
			win.utf8_to_wstring(native),
			nil,
			nil,
			win.SW_SHOWNORMAL,
		)
		if uintptr(rawptr(result)) <= 32 {
			log_message(e, fmt.tprintf("cannot open %s externally", native))
			return false
		}
		return true
	} else {
		if !oil_open_external_unix(path) {
			log_message(e, fmt.tprintf("cannot open %s externally", path))
			return false
		}
		return true
	}
}
