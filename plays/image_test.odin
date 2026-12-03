package plays

import "core:os"
import "core:testing"
import "libs:editor"
import "libs:model"
import "libs:play"

// Minimal 1×1 PNG (red pixel).
@(private)
TINY_PNG :: [?]u8 {
	0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
	0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
	0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
	0x00, 0x00, 0x03, 0x00, 0x01, 0x00, 0x05, 0xFE, 0x02, 0xFE, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
	0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
}

@(test)
play_image_open_and_zoom :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "image")
	play.assert_command_registered(t, &p, "image.zoom-in")
	play.assert_command_registered(t, &p, "image.zoom-out")
	play.assert_command_registered(t, &p, "image.zoom-reset")
	play.assert_command_registered(t, &p, "image.toggle-mode")

	png := TINY_PNG
	path, wrote := play.write_fixture_bytes("sample.png", png[:])
	testing.expect(t, wrote, "PNG fixture should write")
	if !wrote {
		return
	}
	defer {
		os.remove(path)
		delete(path)
	}

	testing.expect(t, editor.open_file(&p.app.editor, path), "open PNG as Image Buffer")
	play.frames(&p, 1)
	play.assert_focus_kind(t, &p, .Image)
	focused := editor.focused_buffer(&p.app.editor)
	testing.expect(t, focused != nil)
	if focused == nil {
		return
	}
	testing.expect_value(t, focused.image_format, model.Image_Format.Raster)
	testing.expect_value(t, focused.image_mode, model.Image_Mode.Rendered)
	testing.expect_value(t, focused.image_zoom, f32(1))

	testing.expect(t, play.run_command(&p, "image.zoom-in"), "zoom-in runs")
	testing.expect_value(t, focused.image_zoom, editor.IMAGE_ZOOM_STEP)
	testing.expect(t, play.run_command(&p, "image.zoom-out"), "zoom-out runs")
	testing.expect_value(t, focused.image_zoom, f32(1))
	testing.expect(t, play.run_command(&p, "image.zoom-in"), "zoom-in again")
	testing.expect(t, play.run_command(&p, "image.zoom-reset"), "zoom-reset runs")
	testing.expect_value(t, focused.image_zoom, f32(1))
}

@(test)
play_pdf_opens_stub_buffer :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open")
	if !ok {
		return
	}
	defer play.close(&p)

	play.assert_package_active(t, &p, "pdf")
	play.assert_command_registered(t, &p, "pdf.open-external")
	play.assert_command_registered(t, &p, "pdf.next-page")
	play.assert_command_registered(t, &p, "pdf.previous-page")

	path, wrote := play.write_fixture("sample.pdf", "%PDF-1.1\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n")
	testing.expect(t, wrote, "PDF fixture should write")
	if !wrote {
		return
	}
	defer {
		os.remove(path)
		delete(path)
	}

	testing.expect(t, editor.open_file(&p.app.editor, path), "open PDF as Pdf Buffer")
	play.frames(&p, 1)
	play.assert_focus_kind(t, &p, .Pdf)
	play.assert_buffer_contains(t, &p, "pdf.open-external")
	play.assert_buffer_contains(t, &p, "pdftocairo")
}
