# -*- coding: utf-8 -*-
"""Verification pass for the UI palette overhaul (read-only)."""
import re
from pathlib import Path

ROOT = Path(r"E:\Projects\idk-demo")
PROJ = ROOT / "new-game-project"

def key4(c):
    return tuple(round(x + 1e-9, 3) for x in c)

# 1. token block transcription check: generated block vs ui_theme.gd
gen = (ROOT / "out_tokens_block.txt").read_text(encoding="utf-8")
gd = (PROJ / "ui" / "ui_theme.gd").read_text(encoding="utf-8")
pat = re.compile(r"const (COLOR_\w+) := Color\(([-\d.,\s]+)\)")
gen_pairs = {m.group(1): key4(tuple(float(x) for x in m.group(2).split(","))) for m in pat.finditer(gen)}
gd_pairs = {m.group(1): key4(tuple(float(x) for x in m.group(2).split(","))) for m in pat.finditer(gd)}
missing = set(gen_pairs) - set(gd_pairs)
extra = set(gd_pairs) - set(gen_pairs)
mismatch = {k for k in set(gen_pairs) & set(gd_pairs) if gen_pairs[k] != gd_pairs[k]}
print("1) token block: %d generated, %d in ui_theme.gd" % (len(gen_pairs), len(gd_pairs)))
print("   missing:", sorted(missing) or "none")
print("   extra:", sorted(extra) or "none")
print("   value mismatch:", sorted(mismatch) or "none")

# 2. .tres sync: every literal must be a known token value or approved special
tres = (PROJ / "ui" / "theme" / "game_theme.tres").read_text(encoding="utf-8")
known = set(gd_pairs.values())
known.add((0, 0, 0, 0))                                   # transparent styleboxes
acc_hover = gd_pairs["COLOR_ACCENT_HOVER"]
known.add((acc_hover[0], acc_hover[1], acc_hover[2], 0.45))  # LineEdit selection @ 0.45
bad = []
for m in re.finditer(r"Color\(([-\d.,\s]+)\)", tres):
    k = key4(tuple(float(x) for x in m.group(1).split(",")))
    if k not in known:
        bad.append(m.group(0))
print("2) tres literals: %d distinct off-token: %s" % (len(set(bad)), sorted(set(bad)) or "none"))

# 3. leftover hardcoded colors in UI scripts (ui/*.gd) — list all Color( occurrences
print("3) remaining Color( in ui/*.gd:")
for f in sorted((PROJ / "ui").glob("*.gd")):
    for i, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
        if "Color(" in line and "UITheme.COLOR" not in line and "faction[\"color\"]" not in line:
            print("   %s:%d: %s" % (f.name, i, line.strip()[:110]))

# 4. leftover feedback literals anywhere in project scripts
print("4) old feedback literals remaining:")
old_lits = ["Color(1.0, 0.3, 0.3)", "Color(0.2, 0.6, 1.0)", "Color(0.4, 0.7, 1.0)",
            "Color(1.0, 0.8, 0.2)", "Color(0.2, 1.0, 0.4)", "Color(0.2, 0.9, 1.0)",
            "Color(1.0, 0.7, 0.3)", "Color(0.10, 0.14, 0.22)", "Color.GREEN", "Color.RED",
            "Color(0.32, 0.92, 0.54", "Color(0.02, 0.03, 0.06", "Color(0.84, 0.89, 0.96"]
found = False
for f in PROJ.rglob("*.gd"):
    if ".godot" in f.parts:
        continue
    t = f.read_text(encoding="utf-8", errors="replace")
    for lit in old_lits:
        if lit in t:
            found = True
            for i, line in enumerate(t.splitlines(), 1):
                if lit in line:
                    print("   %s:%d: %s" % (f.relative_to(PROJ), i, line.strip()[:110]))
for f in [PROJ / "scenes" / "main.tscn"]:
    t = f.read_text(encoding="utf-8", errors="replace")
    for lit in old_lits:
        if lit in t:
            found = True
            print("   main.tscn: %s" % lit)
if not found:
    print("   none")

# 5. line endings of edited files
print("5) line endings:")
for rel in ["ui/ui_theme.gd", "ui/hud.gd", "scenes/main.gd", "scenes/main.tscn",
            "ui/theme/game_theme.tres", "state/rules/ai_decision_rule.gd",
            "state/multiplayer_manager.gd", "ui/pentagon_badge.gd", "ui/multiplayer_lobby_ui.gd"]:
    b = (PROJ / rel).read_bytes()
    crlf = b.count(b"\r\n")
    lf = b.count(b"\n") - crlf
    print("   %-38s CRLF=%d LF=%d %s" % (rel, crlf, lf, "MIXED!" if crlf and lf else ""))
print("VERIFY DONE")