package nerd_font_symbols

// Full Nerd Font / Codicon / Seti / FA / MD / … symbol catalog, ported from
// `user/nerd_font_symbols` so host code and User Library plugins share the same glyphs.
// Each family lives in its own file in this package (`cod.odin`, `fa.odin`, …).
// Regenerate with `_generate.py` after catalog changes.

Icon_Category :: enum {
	Cod,
	Dev,
	Fa,
	Fae,
	Iec,
	Logos,
	Md,
	Oct,
	Ple,
	Pom,
	Seti,
	Weather,
}

Icon_Symbol :: struct {
	name:     string,
	glyph:    string,
	category: Icon_Category,
}

icon_category_id :: proc(c: Icon_Category) -> string {
	switch c {
	case .Cod:
		return "cod"
	case .Dev:
		return "dev"
	case .Fa:
		return "fa"
	case .Fae:
		return "fae"
	case .Iec:
		return "iec"
	case .Logos:
		return "logos"
	case .Md:
		return "md"
	case .Oct:
		return "oct"
	case .Ple:
		return "ple"
	case .Pom:
		return "pom"
	case .Seti:
		return "seti"
	case .Weather:
		return "weather"
	}
	return ""
}

icon_category_label :: proc(c: Icon_Category) -> string {
	switch c {
	case .Cod:
		return "Codicons"
	case .Dev:
		return "Devicons"
	case .Fa:
		return "Font Awesome"
	case .Fae:
		return "Font Awesome Extension"
	case .Iec:
		return "IEC Power Symbols"
	case .Logos:
		return "Font Logos"
	case .Md:
		return "Material Design"
	case .Oct:
		return "Octicons"
	case .Ple:
		return "Powerline Extra"
	case .Pom:
		return "Pomicons"
	case .Seti:
		return "Seti"
	case .Weather:
		return "Weather"
	}
	return ""
}
