from pathlib import Path
import re

src_dir = Path(r"P:\volt\odinrewrite\user\nerd_font_symbols")
dst_dir = Path(r"P:\volt\odinrewrite\odin\libs\editor\nerd_font_symbols")
dst_dir.mkdir(parents=True, exist_ok=True)

const_re = re.compile(r'^pub const ([A-Z][A-Z0-9_]+): &str = "(.*)";\s*$', re.M)
families = [
    ("cod", "Cod", "Codicons"),
    ("dev", "Dev", "Devicons"),
    ("fa", "Fa", "Font Awesome"),
    ("fae", "Fae", "Font Awesome Extension"),
    ("iec", "Iec", "IEC Power Symbols"),
    ("logos", "Logos", "Font Logos"),
    ("md", "Md", "Material Design"),
    ("oct", "Oct", "Octicons"),
    ("ple", "Ple", "Powerline Extra"),
    ("pom", "Pom", "Pomicons"),
    ("seti", "Seti", "Seti"),
    ("weather", "Weather", "Weather"),
]

(dst_dir / "nerd_font_symbols.odin").write_text(
    """package nerd_font_symbols

// Full Nerd Font / Codicon / Seti / FA / MD / … symbol catalog, ported from
// `user/nerd_font_symbols` so host code and User Library plugins share the same glyphs.
// Each family lives in its own file in this package (`cod.odin`, `fa.odin`, …).
// Regenerate with `_generate.py` after catalog changes.

Icon_Category :: enum {
\tCod,
\tDev,
\tFa,
\tFae,
\tIec,
\tLogos,
\tMd,
\tOct,
\tPle,
\tPom,
\tSeti,
\tWeather,
}

Icon_Symbol :: struct {
\tname:     string,
\tglyph:    string,
\tcategory: Icon_Category,
}

icon_category_id :: proc(c: Icon_Category) -> string {
\tswitch c {
\tcase .Cod:
\t\treturn "cod"
\tcase .Dev:
\t\treturn "dev"
\tcase .Fa:
\t\treturn "fa"
\tcase .Fae:
\t\treturn "fae"
\tcase .Iec:
\t\treturn "iec"
\tcase .Logos:
\t\treturn "logos"
\tcase .Md:
\t\treturn "md"
\tcase .Oct:
\t\treturn "oct"
\tcase .Ple:
\t\treturn "ple"
\tcase .Pom:
\t\treturn "pom"
\tcase .Seti:
\t\treturn "seti"
\tcase .Weather:
\t\treturn "weather"
\t}
\treturn ""
}

icon_category_label :: proc(c: Icon_Category) -> string {
\tswitch c {
\tcase .Cod:
\t\treturn "Codicons"
\tcase .Dev:
\t\treturn "Devicons"
\tcase .Fa:
\t\treturn "Font Awesome"
\tcase .Fae:
\t\treturn "Font Awesome Extension"
\tcase .Iec:
\t\treturn "IEC Power Symbols"
\tcase .Logos:
\t\treturn "Font Logos"
\tcase .Md:
\t\treturn "Material Design"
\tcase .Oct:
\t\treturn "Octicons"
\tcase .Ple:
\t\treturn "Powerline Extra"
\tcase .Pom:
\t\treturn "Pomicons"
\tcase .Seti:
\t\treturn "Seti"
\tcase .Weather:
\t\treturn "Weather"
\t}
\treturn ""
}
""",
    encoding="utf-8",
)

total = 0
catalog_lines = [
    "package nerd_font_symbols",
    "",
    "// Runtime symbol table for the icon picker. Generated; do not edit by hand.",
    "",
    "ICON_SYMBOLS := [?]Icon_Symbol{",
]

for fam, category, _label in families:
    rs = (src_dir / f"{fam}.rs").read_text(encoding="utf-8")
    consts = const_re.findall(rs)
    lines = [
        "package nerd_font_symbols",
        "",
        f"// {fam} — generated from user/nerd_font_symbols/{fam}.rs. Do not edit by hand;",
        f"// re-run libs/editor/nerd_font_symbols/_generate.py after catalog changes.",
        "",
    ]
    for name, glyph in consts:
        g = glyph.replace("\\", "\\\\").replace('"', '\\"')
        lines.append(f'{name} :: "{g}"')
        catalog_lines.append(f'\t{{name = "{name}", glyph = {name}, category = .{category}}},')
    (dst_dir / f"{fam}.odin").write_text("\n".join(lines) + "\n", encoding="utf-8")
    total += len(consts)
    print(f"{fam}: {len(consts)}")

catalog_lines.append("}")
catalog_lines.append("")
(dst_dir / "catalog.odin").write_text("\n".join(catalog_lines) + "\n", encoding="utf-8")
print("total", total)
print("wrote catalog.odin")
