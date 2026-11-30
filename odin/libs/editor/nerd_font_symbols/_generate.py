from pathlib import Path
import re

src_dir = Path(r"P:\volt\odinrewrite\user\nerd_font_symbols")
dst_dir = Path(r"P:\volt\odinrewrite\odin\libs\editor\nerd_font_symbols")
dst_dir.mkdir(parents=True, exist_ok=True)

const_re = re.compile(r'^pub const ([A-Z][A-Z0-9_]+): &str = "(.*)";\s*$', re.M)
families = ["cod","dev","fa","fae","iec","logos","md","oct","ple","pom","seti","weather"]

(dst_dir / "nerd_font_symbols.odin").write_text(
    """package nerd_font_symbols

// Full Nerd Font / Codicon / Seti / FA / MD / … symbol catalog, ported from
// `user/nerd_font_symbols` so host code and User Library plugins share the same glyphs.
// Each family lives in its own file in this package (`cod.odin`, `fa.odin`, …).
// Regenerate with `_generate.py` after catalog changes.
""",
    encoding="utf-8",
)

total = 0
for fam in families:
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
    (dst_dir / f"{fam}.odin").write_text("\n".join(lines) + "\n", encoding="utf-8")
    total += len(consts)
    print(f"{fam}: {len(consts)}")

print("total", total)
