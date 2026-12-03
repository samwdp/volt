package user

import "sdk"

// Lean PDF package: open externally + page-nav stubs. No pdftocairo blit yet.

@(private)
pdf_specs := [?]Command_Spec {
	{"pdf.open-external", "Open the focused PDF with the system viewer", "pdf_open_external"},
	{"pdf.next-page", "Next PDF page (stub until preview lands)", "pdf_next_page"},
	{"pdf.previous-page", "Previous PDF page (stub until preview lands)", "pdf_previous_page"},
}

@(private)
pdf_actions: [len(pdf_specs)]sdk.Action

@(private)
pdf_commands: [len(pdf_specs)]sdk.Command

@(private)
build_pdf_package :: proc "contextless" () -> sdk.Package {
	fill_commands(pdf_specs[:], pdf_commands[:], pdf_actions[:])
	// No PageDown/PageUp binds: they would steal buffer paging on the text stub.
	// Bind them when a real page blit lands.
	return sdk.make_package(
		"pdf",
		"Builtin: PDF Buffer (external open + page stubs)",
		true,
		pdf_commands[:],
	)
}
