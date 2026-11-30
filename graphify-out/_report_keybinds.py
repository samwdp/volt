# -*- coding: utf-8 -*-
import json
from collections import Counter, defaultdict
from pathlib import Path

d = json.loads(
    Path(r"P:/volt/odinrewrite/graphify-out/keybind_diff.json").read_text(encoding="utf-8")
)
out_path = Path(r"P:/volt/odinrewrite/graphify-out/keybind_report.txt")


def nc(c: str) -> str:
    parts = []
    for p in c.split():
        pl = p.lower()
        if pl in ("space", "leader"):
            parts.append("Space")
            continue
        if pl.startswith("ctrl+"):
            parts.append("Ctrl+" + p.split("+", 1)[1])
            continue
        if pl.startswith("shift+"):
            parts.append("Shift+" + p.split("+", 1)[1])
            continue
        if pl.startswith("alt+"):
            parts.append("Alt+" + p.split("+", 1)[1])
            continue
        if pl == "escape":
            parts.append("Escape")
            continue
        if pl == "enter":
            parts.append("Enter")
            continue
        if pl == "tab":
            parts.append("Tab")
            continue
        if pl == "backspace":
            parts.append("Backspace")
            continue
        if pl in ("down", "up", "left", "right"):
            parts.append(pl.capitalize())
            continue
        if len(pl) > 1 and pl[0] == "f" and pl[1:].isdigit():
            parts.append("F" + pl[1:])
            continue
        parts.append(p)
    return " ".join(parts)


def ns(s: str) -> str:
    return {"Acp_Dock": "AcpDock", "Workspace_Dock": "WorkspaceDock"}.get(s, s)


ALIASES = {
    "vim.move-line-start": "vim.line-start",
    "vim.move-line-end": "vim.line-end",
    "vim.move-word-forward": "vim.word-next",
    "vim.move-word-backward": "vim.word-prev",
    "vim.move-word-end": "vim.word-end",
    "vim.goto-first-line": "vim.buffer-top",
    "vim.goto-last-line": "vim.buffer-bottom",
    "vim.enter-insert-mode": "vim.enter-insert",
    "vim.append-after-cursor": "vim.append",
    "vim.open-line-below": "vim.open-below",
    "vim.enter-visual-mode": "vim.enter-visual",
    "vim.enter-normal-mode": "vim.enter-normal",
    "git.status-open": "git.status",
    "picker.open-buffers": "picker.buffers",
    "picker.open-commands": "picker.commands",
    "terminal.open": "terminal.popup",
}

odin_idx = defaultdict(list)
for b in d["odin_bindings"]:
    odin_idx[(nc(b["chord"]), ns(b["scope"]), b["mode"])].append(b)
odin_chord = defaultdict(list)
for b in d["odin_bindings"]:
    odin_chord[nc(b["chord"])].append(b)

odin_cmds = set(d["odin_commands"])
for b in d["odin_bindings"]:
    odin_cmds.add(b["cmd"])

results = []
for r in d["rust_bindings"]:
    rchord = nc(r["chord"])
    rscope = ns(r["scope"])
    rmode = r["mode"]
    key = (rchord, rscope, rmode)
    matches = odin_idx.get(key, [])
    alias = ALIASES.get(r["cmd"])
    status = "missing"
    odin_hit = None
    note = ""
    if matches:
        exact = [m for m in matches if m["cmd"] == r["cmd"]]
        alias_m = [m for m in matches if alias and m["cmd"] == alias]
        if exact:
            status = "exact"
            odin_hit = exact[0]
        elif alias_m:
            status = "partial"
            odin_hit = alias_m[0]
            note = f"renamed->{alias_m[0]['cmd']}"
        else:
            status = "wrong_target"
            odin_hit = matches[0]
            note = f"Odin->{matches[0]['cmd']}"
    else:
        same_scope = [m for m in odin_chord.get(rchord, []) if ns(m["scope"]) == rscope]
        if same_scope:
            same_cmd = [
                m
                for m in same_scope
                if m["cmd"] == r["cmd"] or (alias and m["cmd"] == alias)
            ]
            if same_cmd:
                status = "partial"
                odin_hit = same_cmd[0]
                note = f"mode differ Odin {odin_hit['mode']} vs Rust {rmode}"
            else:
                status = "wrong_target"
                odin_hit = same_scope[0]
                note = f"same chord+scope Odin->{odin_hit['cmd']} mode={odin_hit['mode']}"
        else:
            status = "missing"
    cmd_gap = (r["cmd"] not in odin_cmds) and (not alias or alias not in odin_cmds)
    results.append(
        {
            **r,
            "rchord": rchord,
            "rscope": rscope,
            "status": status,
            "odin": odin_hit,
            "note": note,
            "cmd_gap": cmd_gap,
        }
    )

lines = []
lines.append(f"counts {Counter(x['status'] for x in results)}")
lines.append(f"rust={len(results)} odin_bindings={len(d['odin_bindings'])} odin_cmds={len(odin_cmds)}")


def fmt(x):
    o = ""
    if x["odin"]:
        o = f" | odin {x['odin']['cmd']}@{x['odin']['file']}:{x['odin']['line']}"
    gap = " CMD_GAP" if x["cmd_gap"] else ""
    note = f" ({x['note']})" if x["note"] else ""
    return (
        f"  {x['status']:13} {x['rchord']!r:24} {x['cmd']:40} "
        f"{x['rscope']}/{x['mode']} @{x['file']}:{x['line']}{o}{gap}{note}"
    )


def section(title, items):
    lines.append("")
    lines.append(f"=== {title} ({len(items)}) ===")
    for x in sorted(items, key=lambda z: (z["rchord"], z["cmd"], z["rscope"], z["mode"])):
        lines.append(fmt(x))


section(
    "LEADER Space",
    [r for r in results if r["rchord"].startswith("Space ")],
)
section(
    "Ctrl+",
    [r for r in results if r["rchord"].startswith("Ctrl+")],
)

for pkg in [
    "oil",
    "git",
    "workspace",
    "browser",
    "terminal",
    "picker",
    "pane",
    "help",
    "compile",
    "snippet",
    "multicursor",
    "acp",
    "vim",
    "buffer",
    "rainbow",
    "show-paren",
    "quickfix",
]:
    items = [r for r in results if pkg in r["cmd"] or (pkg + ".") in r["cmd"] or pkg in r["file"]]
    # dedupe filter tighter for vim file which is huge - keep all
    section(pkg, items)

# Status buckets for inventory
section("1 MISSING", [r for r in results if r["status"] == "missing"])
section("2 WRONG TARGET", [r for r in results if r["status"] == "wrong_target"])
section("3 EXACT", [r for r in results if r["status"] == "exact"])
section("4 PARTIAL (rename/mode)", [r for r in results if r["status"] == "partial"])
section(
    "CMD_GAP (Rust binding cmd has no Odin command)",
    [r for r in results if r["cmd_gap"]],
)

lines.append("")
lines.append("=== ODIN REGISTERED COMMAND IDS ===")
for c in sorted(odin_cmds):
    lines.append(f"  {c}")

# Odin-only
rust_keys = set()
for r in d["rust_bindings"]:
    rust_keys.add((nc(r["chord"]), ns(r["scope"]), r["mode"], r["cmd"]))
    if r["cmd"] in ALIASES:
        rust_keys.add((nc(r["chord"]), ns(r["scope"]), r["mode"], ALIASES[r["cmd"]]))

lines.append("")
lines.append("=== ODIN-ONLY / EXTRA bindings ===")
for b in d["odin_bindings"]:
    # check any mode match for exact cmd
    found = False
    for mode in (b["mode"], "Any", "Normal", "Insert", "Visual"):
        if (nc(b["chord"]), ns(b["scope"]), mode, b["cmd"]) in rust_keys:
            found = True
            break
    # alias reverse
    rev = {v: k for k, v in ALIASES.items()}
    if b["cmd"] in rev:
        for mode in (b["mode"], "Any", "Normal", "Insert", "Visual"):
            if (nc(b["chord"]), ns(b["scope"]), mode, rev[b["cmd"]]) in rust_keys:
                found = True
                break
    if not found:
        lines.append(
            f"  EXTRA {nc(b['chord'])!r:24} {b['cmd']:40} "
            f"{b['scope']}/{b['mode']} @{b['file']}:{b['line']}"
        )

# Also dump raw rust bindings per file for audit
lines.append("")
lines.append("=== RUST BINDING FILES COUNTS ===")
fc = Counter(r["file"] for r in results)
for f, n in sorted(fc.items()):
    lines.append(f"  {n:4} {f}")

out_path.write_text("\n".join(lines), encoding="utf-8")
print(f"wrote {out_path} lines={len(lines)}")
print("counts", Counter(x["status"] for x in results))

# Also need to verify oil/browser/terminal/snippets/multicursor/compile rust extraction
print("files with bindings:", sorted(fc.keys()))
