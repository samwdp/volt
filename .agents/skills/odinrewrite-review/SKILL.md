---
name: odinrewrite-review
description: >
  Gate Odinrewrite subagent landings before PARITY_AUDIT marks them done.
  Trigger: subagent finished a feature/package; "review landing"; rewrite
  quality check; after image/pdf/db/dotnet/issues/UI polish landings.
---

# Odinrewrite landing review

Parent-thread gate. Subagent "done" is not audit-done until this passes.

## When

After any subagent (or large parallel edit) lands Odinrewrite work under `odin/`. Before updating `PARITY_AUDIT.md` to **Done** / closing the todo.

## Steps

1. **Diff scope** — list files touched for this landing only (`git diff` / glob). Ignore unrelated WIP.
2. **Build** — `odin/build.ps1 build` green. Run the landing’s plays if present.
3. **Rewrite bar** (exhaust every item; fail on any red):
   - **Seam**: uses Odin Buffer / Action / picker / process / settings — not Rust hook soup or `EmitHook`-only theater.
   - **Shape**: fewer kinds/layers than Rust when Rust sprawled (count Buffer_Kinds, packages, section trees). Sprawl without a user-visible win → fail.
   - **Clone smell**: verbatim Rust names/control-flow copied without an Odin reason → fail or demand rewrite.
   - **Improvement note**: if Odin deliberately differs, one line in `PARITY_AUDIT.md` saying why (better-than-Rust).
   - **Honesty**: stubs labeled stub; no “full” in audit for half paths.
4. **Wire** — commands in `user/*.odin` resolve to Actions; keybinds exist for primary flows (or audit says command-palette-only).
5. **Verdict** — write to chat (and optionally `observations/_inbox/`):
   - `PASS` — mark audit/todo done.
   - `FIX` — concrete edits; do not mark done; fix on parent or resume subagent with the FIX list.
   - `REJECT` — revert or quarantine; do not leave half-Rust in tree.

## Completion

Landing is complete only when verdict is **PASS** and audit text matches reality.

## Non-goals

Not a full PR review. Not Rust feature completeness. Capability can lag; structure must stay Odin-native.
