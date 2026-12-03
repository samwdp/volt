package plays

import "core:testing"
import "libs:app"
import "libs:editor"
import "libs:play"

// Clicking a toast dismisses that notification (MVP; action hooks later).
@(test)
play_toast_click_dismisses :: proc(t: ^testing.T) {
	p, ok := play.open()
	testing.expect(t, ok, "Play should open through the User Library")
	defer play.close(&p)

	editor.notify_simple(&p.app.editor, "play-toast", .Info, "Click me", "body line")
	play.frames(&p, 1)
	testing.expect(t, editor.notification_has_key(&p.app.editor, "play-toast"), "toast shown")

	x, y, hit := app.toast_point(p.app, "play-toast")
	testing.expect(t, hit, "toast card recorded on paint")
	testing.expect(t, play.click_at(&p, x, y), "click toast")
	testing.expect(t, !editor.notification_has_key(&p.app.editor, "play-toast"), "toast dismissed")
}
