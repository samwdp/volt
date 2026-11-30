package sdk

// Icon glyphs for User Library packages live in the host catalog:
//
//	import nfs "libs:editor/nerd_font_symbols"
//	// nfs.FA_CHECK, nfs.COD_TERMINAL, nfs.SETI_RUST, …
//
// That package is the full port of Rust `user/nerd_font_symbols` (~10k constants across
// cod/dev/fa/fae/iec/logos/md/oct/ple/pom/seti/weather). Oil helpers that pick a glyph for a
// path stay on `libs:editor` (`oil_file_icon`, `oil_directory_icon`, `language_icon`).
