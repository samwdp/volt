package user

import "sdk"

// The `browser` Builtin Plugin: Browser Buffers named `*browser: <url>*`. The page is a WebView2
// view over the Pane (the Buffer text shows its URL and title, and is all there is without
// WebView2). Open/navigate share the bookmark picker as a URL prompt — type a host or URL and
// press Enter (`space o b` new Buffer, `space o n` change the focused one; click the header
// URL/title rows also opens navigate). In a Browser Buffer, `i`/`a`/`o` (Insert) hands the
// keyboard to the page; Esc in the page hands it back.

@(private)
browser_specs := [?]Command_Spec {
	{"browser.open", "Open a bookmark or typed URL in a new browser Buffer", "browser_open"},
	{"browser.navigate", "Point the focused browser Buffer at a bookmark or typed URL", "browser_navigate"},
	{"browser.back", "Go back in the focused browser Buffer's history", "browser_back"},
	{"browser.forward", "Go forward in the focused browser Buffer's history", "browser_forward"},
	{"browser.reload", "Reload the focused browser Buffer's page", "browser_reload"},
	{"browser.focus", "Give the focused browser Buffer's page the keyboard (Esc returns)", "browser_focus"},
	{"browser.bookmark-add", "Bookmark the focused browser Buffer's page under its title", "browser_bookmark_add"},
	{"browser.open-buffer", "Open the focused File Buffer as a file URL in a browser Buffer", "browser_open_buffer"},
	{"browser.url", "Open the URL on the cursor line in a browser Buffer", "browser_url"},
}

@(private)
browser_actions: [len(browser_specs)]sdk.Action

@(private)
browser_commands: [len(browser_specs)]sdk.Command

@(private)
build_browser_package :: proc "contextless" () -> sdk.Package {
	fill_commands(browser_specs[:], browser_commands[:], browser_actions[:])
	return sdk.make_package("browser", "Builtin: browser Buffers (WebView2 pages)", true, browser_commands[:])
}
