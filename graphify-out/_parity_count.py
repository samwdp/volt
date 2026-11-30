from pathlib import Path
import re

root = Path(r"P:/volt/odinrewrite")

# Vim/user keybinds + commands from Rust user/vim.rs style chord = "..." command = "..."
rust_cmds = set()
rust_chords = []
for p in (root / "user").rglob("*.rs"):
    t = p.read_text(encoding="utf-8", errors="ignore")
    for m in re.finditer(r'PluginCommand::new\(\s*"([^"]+)"', t):
        rust_cmds.add(m.group(1))
    for m in re.finditer(r'hook_command\(\s*"([^"]+)"', t):
        rust_cmds.add(m.group(1))
    for m in re.finditer(r'command:\s*"([^"]+)"', t):
        rust_cmds.add(m.group(1))
    for m in re.finditer(r'command\s*=\s*"([^"]+)"', t):
        rust_cmds.add(m.group(1))
    rust_chords += re.findall(r'(?:chord|keys?)\s*:\s*"([^"]+)"', t)
    rust_chords += re.findall(r'leader_binding\(\s*"([^"]+)"\s*,\s*"([^"]+)"', t)

odin_cmds = set()
odin_stubs = set()
odin_chords = []
for p in (root / "odin" / "user").rglob("*.odin"):
    t = p.read_text(encoding="utf-8", errors="ignore")
    for m in re.finditer(r'sdk\.command\(\s*"([^"]+)"', t):
        odin_cmds.add(m.group(1))
    for m in re.finditer(r'\{\s*"([^"]+)"\s*,\s*"[^"]*"\s*,\s*"[^"]*"\s*\}', t):
        odin_cmds.add(m.group(1))
    for m in re.finditer(r'stub:\s*([^"]+)"', t):
        odin_stubs.add(m.group(1))
        odin_cmds.add(m.group(1))
    for m in re.finditer(r'chord\s*=\s*"([^"]+)"', t):
        odin_chords.append(m.group(1))
    for m in re.finditer(r'command\s*=\s*"([^"]+)"', t):
        odin_cmds.add(m.group(1))

only_rust = sorted(rust_cmds - odin_cmds)
only_odin = sorted(odin_cmds - rust_cmds)
print(f"rust_commands_approx={len(rust_cmds)}")
print(f"odin_commands_approx={len(odin_cmds)}")
print(f"odin_stubs={len(odin_stubs)}")
print(f"rust_chord_mentions={len(rust_chords)}")
print(f"odin_chord_bindings={len(odin_chords)}")
print(f"commands_only_in_rust={len(only_rust)}")
print("--- stubs ---")
for s in sorted(odin_stubs):
    print(s)
print("--- only_rust sample (40) ---")
for c in only_rust[:40]:
    print(c)
print(f"... total only_rust {len(only_rust)}")

# user package files
print("--- rust user packages ---")
print(sorted(p.stem for p in (root / "user").glob("*.rs") if p.stem not in ("lib", "build", "config")))
print("--- odin user packages ---")
print(sorted(p.stem for p in (root / "odin" / "user").glob("*.odin")))
