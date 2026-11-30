# -*- coding: utf-8 -*-
"""Extract and diff Rust oracle vs Odin keybindings (robust)."""
from __future__ import annotations

import json
import re
from collections import Counter, defaultdict
from pathlib import Path

root = Path(r"P:/volt/odinrewrite")


def line_of(text: str, pos: int) -> int:
    return text[:pos].count("\n") + 1


def resolve_consts(text: str) -> dict[str, str]:
    consts: dict[str, str] = {}
    for m in re.finditer(
        r"(?:pub\s+)?const\s+(\w+)\s*:\s*&str\s*=\s*\"([^\"]+)\"\s*;",
        text,
    ):
        consts[m.group(1)] = m.group(2)
    return consts


def expand_chord(raw: str) -> str:
    raw = raw.strip()
    # <leader>xyz -> Space x y z (char-by-char after leader) OR Space + rest as tokens
    if raw.startswith("<leader>"):
        rest = raw[len("<leader>") :]
        # rainbow uses <leader>rp meaning Space r p
        if rest and " " not in rest and len(rest) <= 4:
            return "Space " + " ".join(rest)
        return "Space " + rest
    if raw.startswith("S-F") or raw.startswith("S-f"):
        return "Shift+F" + raw.split("F", 1)[-1].split("f", 1)[-1]
    if raw.lower().startswith("s-"):
        return "Shift+" + raw[2:]
    return raw


def extract_new_calls(text: str, rel: str, consts: dict[str, str]) -> list[dict]:
    """Parse PluginKeyBinding::new( chord, cmd, scope ).with_vim_mode(...)"""
    bindings = []
    for m in re.finditer(r"PluginKeyBinding::new(?:_many)?\s*\(", text):
        start = m.end()
        # find matching paren
        depth = 1
        i = start
        while i < len(text) and depth:
            if text[i] == "(":
                depth += 1
            elif text[i] == ")":
                depth -= 1
            i += 1
        args = text[start : i - 1]
        # trailing .with_vim_mode(PluginVimMode::X)
        mode = "Any"
        trail = text[i : i + 80]
        mm = re.match(r"\s*\.with_vim_mode\(\s*PluginVimMode::(\w+)\s*\)", trail)
        if mm:
            mode = mm.group(1)

        # first arg: string or CONST
        am = re.match(
            r"\s*(?:\"([^\"]+)\"|([A-Z][A-Z0-9_]*))\s*,",
            args,
            re.S,
        )
        if not am:
            continue
        chord = am.group(1) or consts.get(am.group(2), am.group(2) or "")
        if not chord or chord.isupper() and chord not in consts.values() and '"' not in args[:40]:
            # unresolved const from another module - skip if looks like ident only
            if am.group(2) and am.group(2) not in consts:
                # try common known
                pass
        chord = expand_chord(chord)
        rest = args[am.end() :]
        # command: "cmd" or &[...]
        cmds: list[str] = []
        cm = re.match(r"\s*\"([^\"]+)\"\s*,", rest, re.S)
        if cm:
            cmds = [cm.group(1)]
            rest2 = rest[cm.end() :]
        else:
            arr = re.match(r"\s*&\[([^\]]+)\]\s*,", rest, re.S)
            if not arr:
                continue
            cmds = re.findall(r"\"([^\"]+)\"", arr.group(1))
            rest2 = rest[arr.end() :]
        sm = re.search(r"PluginKeymapScope::(\w+)", rest2)
        if not sm:
            continue
        scope = sm.group(1)
        for cmd in cmds:
            bindings.append(
                {
                    "chord": chord,
                    "cmd": cmd,
                    "scope": scope,
                    "mode": mode,
                    "file": rel,
                    "line": line_of(text, m.start()),
                    "via": "PluginKeyBinding",
                }
            )
    return bindings


def extract_helpers(text: str, rel: str) -> list[dict]:
    bindings = []
    # leader/normal/visual with possible multiline
    for helper, mode in (
        ("leader_binding", "Normal"),
        ("normal_binding", "Normal"),
        ("visual_binding", "Visual"),
    ):
        for m in re.finditer(
            rf"{helper}\s*\(\s*\"([^\"]+)\"\s*,\s*\"([^\"]+)\"\s*,\s*PluginKeymapScope::(\w+)",
            text,
            re.S,
        ):
            chord, cmd, scope = m.groups()
            if helper == "leader_binding":
                chord = f"Space {chord}"
            bindings.append(
                {
                    "chord": chord,
                    "cmd": cmd,
                    "scope": scope,
                    "mode": mode,
                    "file": rel,
                    "line": line_of(text, m.start()),
                    "via": helper,
                }
            )
    for helper, mode in (
        ("normal_binding_commands", "Normal"),
        ("visual_binding_commands", "Visual"),
    ):
        for m in re.finditer(
            rf"{helper}\s*\(\s*\"([^\"]+)\"\s*,\s*&\[([^\]]+)\]\s*,\s*PluginKeymapScope::(\w+)",
            text,
            re.S,
        ):
            chord, cmds_raw, scope = m.groups()
            for cmd in re.findall(r"\"([^\"]+)\"", cmds_raw):
                bindings.append(
                    {
                        "chord": chord,
                        "cmd": cmd,
                        "scope": scope,
                        "mode": mode,
                        "file": rel,
                        "line": line_of(text, m.start()),
                        "via": helper,
                    }
                )
    return bindings


def extract_oil_defaults() -> list[dict]:
    """Oil chords come from OilKeybindings::default in sdk, mapped to logical actions."""
    sdk = root / "user" / "sdk" / "src" / "lib.rs"
    text = sdk.read_text(encoding="utf-8")
    block = re.search(
        r"impl Default for OilKeybindings \{.*?fn default.*?Self \{([^}]+)\}",
        text,
        re.S,
    )
    if not block:
        return []
    fields = dict(re.findall(r"(\w+):\s*\"([^\"]+)\"", block.group(1)))
    # Map to oil action command ids used by oil package / hooks
    field_cmd = {
        "open_entry": "oil.open-entry",
        "open_vertical_split": "oil.open-vertical-split",
        "open_horizontal_split": "oil.open-horizontal-split",
        "open_new_pane": "oil.open-new-pane",
        "preview_entry": "oil.preview-entry",
        "refresh": "oil.refresh",
        "close": "oil.close",
        "prefix": "oil.prefix",
        "open_parent": "oil.open-parent",
        "open_workspace_root": "oil.open-workspace-root",
        "set_root": "oil.set-root",
        "show_help": "oil.show-help",
        "cycle_sort": "oil.cycle-sort",
        "toggle_hidden": "oil.toggle-hidden",
        "toggle_trash": "oil.toggle-trash",
        "open_external": "oil.open-external",
        "set_tab_local_root": "oil.set-tab-local-root",
        "create_git_worktree": "oil.create-git-worktree",  # after prefix g
    }
    bindings = []
    base_line = line_of(text, block.start())
    for field, chord in fields.items():
        cmd = field_cmd.get(field)
        if not cmd:
            continue
        # prefix chords: create_git_worktree is g then wn -> "g wn"
        if field == "create_git_worktree":
            chord = f"{fields.get('prefix', 'g')} {chord}"
        elif field in (
            "show_help",
            "cycle_sort",
            "toggle_hidden",
            "toggle_trash",
            "open_external",
            "set_tab_local_root",
        ):
            # these fire after prefix pending
            chord = f"{fields.get('prefix', 'g')} {chord}"
        bindings.append(
            {
                "chord": chord,
                "cmd": cmd,
                "scope": "OilBuffer",  # oil buffer local (not PluginKeymapScope)
                "mode": "Normal",
                "file": "user/sdk/src/lib.rs",
                "line": base_line,
                "via": "OilKeybindings::default",
            }
        )
    # Also vim normal `-` / `_` open oil from vim package already captured
    return bindings


def extract_rust() -> list[dict]:
    bindings: list[dict] = []
    for f in (root / "user").rglob("*.rs"):
        if "sdk" in f.parts:
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        rel = str(f.relative_to(root)).replace("\\", "/")
        consts = resolve_consts(text)
        bindings.extend(extract_new_calls(text, rel, consts))
        bindings.extend(extract_helpers(text, rel))
    bindings.extend(extract_oil_defaults())

    # Dedup helpers double-count with PluginKeyBinding inside helper defs? helpers are calls.
    # But PluginKeyBinding::new inside helper function bodies are definitions not bindings —
    # filter out lines inside fn normal_binding / visual_binding / leader_binding
    filtered = []
    for b in bindings:
        if b["via"] == "PluginKeyBinding" and b["file"] == "user/vim.rs":
            # drop the helper function definitions themselves (they use generic params)
            if b["chord"] in ("chord",) or b["cmd"] in ("command_name",):
                continue
        filtered.append(b)

    seen = set()
    uniq = []
    for b in filtered:
        k = (b["chord"], b["cmd"], b["scope"], b["mode"], b["file"])
        if k in seen:
            continue
        seen.add(k)
        uniq.append(b)
    return uniq


def extract_odin() -> tuple[list[dict], set[str]]:
    bindings: list[dict] = []
    cmds: set[str] = set()
    for f in (root / "odin" / "user").rglob("*.odin"):
        if "sdk" in f.parts:
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        rel = str(f.relative_to(root)).replace("\\", "/")
        for m in re.finditer(
            r'\{chord\s*=\s*"([^"]+)"\s*,\s*command\s*=\s*"([^"]+)"\s*,\s*'
            r"scope\s*=\s*\.(\w+)\s*,\s*vim_mode\s*=\s*\.(\w+)\}",
            text,
        ):
            chord, cmd, scope, mode = m.groups()
            bindings.append(
                {
                    "chord": expand_chord(chord) if chord.startswith("<") else chord,
                    "cmd": cmd,
                    "scope": scope,
                    "mode": mode,
                    "file": rel,
                    "line": line_of(text, m.start()),
                }
            )
            cmds.add(cmd)
        for m in re.finditer(r'sdk\.command\(\s*"([^"]+)"', text):
            cmds.add(m.group(1))
        for m in re.finditer(r'\{\s*"([^"]+)"\s*,\s*"[^"]+"\s*,\s*"[^"]+"\s*\}', text):
            cid = m.group(1)
            if "." in cid or cid == "help":
                cmds.add(cid)
        for m in re.finditer(r'command\(\s*"([^"]+)"', text):
            cmds.add(m.group(1))
        # also id = "x" with title nearby in Command structs
        for m in re.finditer(
            r'\{id\s*=\s*"([^"]+)"\s*,\s*(?:title|name|description)',
            text,
        ):
            cmds.add(m.group(1))
    return bindings, cmds


def norm_chord(c: str) -> str:
    c = expand_chord(c.strip())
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


def norm_scope(s: str) -> str:
    return {
        "Acp_Dock": "AcpDock",
        "Workspace_Dock": "WorkspaceDock",
        "OilBuffer": "OilBuffer",
    }.get(s, s)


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
    "picker.submit": "picker.select",
    "picker.cancel": "picker.close",
    "popup.next": "picker.next",
    "popup.previous": "picker.prev",
    "S-F5": "Shift+F5",
}


def classify(rust, odin, odin_cmds):
    odin_idx = defaultdict(list)
    for b in odin:
        odin_idx[(norm_chord(b["chord"]), norm_scope(b["scope"]), b["mode"])].append(b)
    odin_chord = defaultdict(list)
    for b in odin:
        odin_chord[norm_chord(b["chord"])].append(b)

    results = []
    for r in rust:
        rchord = norm_chord(r["chord"])
        rscope = norm_scope(r["scope"])
        rmode = r["mode"]
        matches = odin_idx.get((rchord, rscope, rmode), [])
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
            same_scope = [
                m for m in odin_chord.get(rchord, []) if norm_scope(m["scope"]) == rscope
            ]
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
                    note = (
                        f"same chord+scope Odin->{odin_hit['cmd']} mode={odin_hit['mode']}"
                    )
            else:
                status = "missing"
        cmd_gap = (r["cmd"] not in odin_cmds) and (
            not alias or alias not in odin_cmds
        )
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
    return results


def main():
    rust = extract_rust()
    odin, odin_cmds = extract_odin()
    results = classify(rust, odin, odin_cmds)

    report = {
        "rust_count": len(rust),
        "odin_binding_count": len(odin),
        "odin_commands": sorted(odin_cmds),
        "status_counts": dict(Counter(r["status"] for r in results)),
        "results": results,
        "odin_bindings": odin,
        "rust_bindings": rust,
    }
    out = root / "graphify-out" / "keybind_diff.json"
    out.write_text(json.dumps(report, indent=2), encoding="utf-8")

    # text report
    lines = []
    lines.append(
        f"rust={len(rust)} odin_bindings={len(odin)} odin_cmds={len(odin_cmds)} "
        f"status={report['status_counts']}"
    )

    def fmt(x):
        o = ""
        if x["odin"]:
            o = f" | odin {x['odin']['cmd']}@{x['odin']['file']}:{x['odin']['line']}"
        gap = " CMD_GAP" if x["cmd_gap"] else ""
        note = f" ({x['note']})" if x["note"] else ""
        return (
            f"  {x['status']:13} {x['rchord']!r:24} {x['cmd']:42} "
            f"{x['rscope']}/{x['mode']} @{x['file']}:{x['line']}{o}{gap}{note}"
        )

    def section(title, items):
        lines.append("")
        lines.append(f"=== {title} ({len(items)}) ===")
        for x in sorted(
            items, key=lambda z: (z["rchord"], z["cmd"], z["rscope"], z["mode"])
        ):
            lines.append(fmt(x))

    section("LEADER Space", [r for r in results if r["rchord"].startswith("Space ")])
    section("Ctrl+", [r for r in results if "Ctrl+" in r["rchord"]])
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
        "rainbow",
        "show-paren",
        "quickfix",
        "buffer",
        "lsp",
        "image",
        "hover",
        "interactive",
        "dotnet",
        "db",
        "dap",
        "pdf",
        "issues",
    ]:
        items = [
            r
            for r in results
            if pkg in r["cmd"]
            or pkg in r["file"]
            or (pkg == "compile" and "recompile" in r["cmd"])
        ]
        section(pkg, items)

    section("1 MISSING", [r for r in results if r["status"] == "missing"])
    section("2 WRONG TARGET", [r for r in results if r["status"] == "wrong_target"])
    section("3 EXACT", [r for r in results if r["status"] == "exact"])
    section("4 PARTIAL", [r for r in results if r["status"] == "partial"])
    section("CMD_GAP", [r for r in results if r["cmd_gap"]])

    lines.append("")
    lines.append("=== ODIN COMMAND IDS ===")
    for c in sorted(odin_cmds):
        lines.append(f"  {c}")

    lines.append("")
    lines.append("=== ODIN-ONLY EXTRA ===")
    rust_keys = set()
    for r in rust:
        rust_keys.add(
            (norm_chord(r["chord"]), norm_scope(r["scope"]), r["mode"], r["cmd"])
        )
        if r["cmd"] in ALIASES:
            rust_keys.add(
                (
                    norm_chord(r["chord"]),
                    norm_scope(r["scope"]),
                    r["mode"],
                    ALIASES[r["cmd"]],
                )
            )
    rev = {v: k for k, v in ALIASES.items()}
    for b in odin:
        found = False
        for mode in (b["mode"], "Any", "Normal", "Insert", "Visual"):
            if (
                norm_chord(b["chord"]),
                norm_scope(b["scope"]),
                mode,
                b["cmd"],
            ) in rust_keys:
                found = True
                break
            if b["cmd"] in rev and (
                norm_chord(b["chord"]),
                norm_scope(b["scope"]),
                mode,
                rev[b["cmd"]],
            ) in rust_keys:
                found = True
                break
        if not found:
            lines.append(
                f"  EXTRA {norm_chord(b['chord'])!r:24} {b['cmd']:42} "
                f"{b['scope']}/{b['mode']} @{b['file']}:{b['line']}"
            )

    lines.append("")
    lines.append("=== RUST FILES ===")
    for f, n in sorted(Counter(r["file"] for r in results).items()):
        lines.append(f"  {n:4} {f}")

    txt = root / "graphify-out" / "keybind_report.txt"
    txt.write_text("\n".join(lines), encoding="utf-8")
    print(lines[0])
    print("files", sorted(Counter(r["file"] for r in results)))
    print("wrote", out, txt)


if __name__ == "__main__":
    main()
