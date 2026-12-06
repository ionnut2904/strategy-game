# -*- coding: utf-8 -*-
"""
Theme palette generator for the Conquest Globe UI pass.

Derives every UI token from the 5 base anchors (Ocean Blue, Jungle Green,
Cherry Rose, Shadow Grey, Alice Blue) plus Command Gold, then:
  1. rewrites the token block in new-game-project/ui/ui_theme.gd
  2. transforms new-game-project/ui/theme/game_theme.tres (colors only,
     structure preserved) from a pristine baseline copy
  3. prints an old-vs-new table with WCAG contrast checks

Idempotent: the .tres transform always reads new-game-project/theme_baseline.tres
(the pristine copy made on first run), so re-running after retuning is safe.
"""
import re
import shutil
from pathlib import Path

ROOT = Path(r"E:\Projects\idk-demo")
PROJ = ROOT / "new-game-project"
TRES_SRC = PROJ / "ui" / "theme" / "game_theme.tres"   # read-only input
BASELINE = ROOT / "theme_baseline.tres"                # pristine copy (root is writable)
OUT_BLOCK = ROOT / "out_tokens_block.txt"              # new const block for ui_theme.gd
OUT_TRES = ROOT / "out_game_theme.tres"                # transformed theme, to be applied via file tools

# ---------------------------------------------------------------- helpers
def hx(s):
    return tuple(int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4))

def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))

def lighten(c, a):
    return tuple(min(1.0, x + a) for x in c)

def darken(c, a):
    return tuple(max(0.0, x - a) for x in c)

def lum(c):
    def ch(x):
        return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
    r, g, b = (ch(x) for x in c[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b

def contrast(c1, c2):
    l1, l2 = lum(c1), lum(c2)
    if l1 < l2:
        l1, l2 = l2, l1
    return (l1 + 0.05) / (l2 + 0.05)

def hexs(c4):
    return "#%02X%02X%02X" % tuple(max(0, min(255, round(x * 255))) for x in c4[:3])

def fmt_tres(x):
    """Godot .tres serialization: <=3 decimals, trailing zeros stripped."""
    s = ("%.3f" % x).rstrip("0").rstrip(".")
    return s if s else "0"

def fmt_tres4(c):
    return "Color(%s, %s, %s, %s)" % tuple(fmt_tres(x) for x in c)

def fmt_gd4(c):
    """House style in ui_theme.gd: rgb always 3 decimals, alpha 2 decimals (1.0 special)."""
    a = "1.0" if abs(c[3] - 1.0) < 1e-9 else "%.2f" % c[3]
    return "Color(%.3f, %.3f, %.3f, %s)" % (c[0], c[1], c[2], a)

def key4(c):
    return tuple(round(x + 1e-9, 3) for x in c)

# ---------------------------------------------------------------- anchors
OCEAN = hx("2589BD")
JUNGLE = hx("0DAB76")
CHERRY = hx("9F2042")
SHADOW = hx("232528")
ALICE = hx("EAF6FF")
GOLD = hx("F2C738")          # command gold: existing functional accent, now a named anchor

STEEL = mix(OCEAN, SHADOW, 0.45)   # mid steel-blue used by the text ramp

# ---------------------------------------------------------------- tokens
# (rgb, alpha, role, derivation comment)
T = {}
def tok(name, rgb, alpha, role, deriv):
    T[name] = ((rgb[0], rgb[1], rgb[2], alpha), role, deriv)

BG_DEEP_RGB = darken(mix(SHADOW, OCEAN, 0.15), 0.05)
BG_PANEL_RGB = lighten(mix(SHADOW, OCEAN, 0.12), 0.01)
BG_CARD_RGB = lighten(mix(SHADOW, OCEAN, 0.15), 0.045)

tok("COLOR_OCEAN_BLUE", OCEAN, 1.0, "base anchor — brand / primary accent", "#2589bd")
tok("COLOR_JUNGLE_GREEN", JUNGLE, 1.0, "base anchor — success / growth", "#0dab76")
tok("COLOR_CHERRY_ROSE", CHERRY, 1.0, "base anchor — danger / war", "#9f2042")
tok("COLOR_SHADOW_GREY", SHADOW, 1.0, "base anchor — neutral dark", "#232528")
tok("COLOR_ALICE_BLUE", ALICE, 1.0, "base anchor — light foreground", "#eaf6ff")
tok("COLOR_GOLD", GOLD, 1.0, "command gold anchor — faction / command highlight", "#f2c738")

tok("COLOR_BG_BACKDROP", darken(mix(SHADOW, OCEAN, 0.04), 0.08), 0.70,
    "fullscreen modal scrim", "Shadow Grey cast 4% Ocean Blue, darkened")
tok("COLOR_BG_DEEP", BG_DEEP_RGB, 0.96,
    "modal / popup / tooltip / input surface", "Shadow Grey cast 15% Ocean Blue, darkened")
tok("COLOR_BG_PANEL", BG_PANEL_RGB, 0.90,
    "panel / glass / top bar surface", "Shadow Grey cast 12% Ocean Blue, lifted")
tok("COLOR_BG_CARD", BG_CARD_RGB, 0.88,
    "nested card / pill surface", "Shadow Grey cast 15% Ocean Blue, lifted")
tok("COLOR_BG_DANGER", mix(darken(CHERRY, 0.42), SHADOW, 0.28), 0.92,
    "danger surface", "Cherry Rose darkened 42%, mixed 28% Shadow Grey")
tok("COLOR_ANCHOR_SLATE", BG_DEEP_RGB, 0.94,
    "label outlines on the globe", "BG_DEEP rgb @ 0.94")

tok("COLOR_BORDER_SUBTLE", lighten(mix(OCEAN, SHADOW, 0.35), 0.10), 0.50,
    "muted border / separator", "Ocean Blue mixed 35% Shadow Grey, lifted")
tok("COLOR_BORDER_ACCENT", OCEAN, 0.80, "accent border", "Ocean Blue @ 0.80")
tok("COLOR_BORDER_GOLD", GOLD, 0.92, "gold border", "Command Gold @ 0.92")
tok("COLOR_BORDER_GOLD_SOFT", GOLD, 0.35, "soft gold border", "Command Gold @ 0.35")
tok("COLOR_BORDER_GOLD_HIGHLIGHT", mix(GOLD, ALICE, 0.55), 0.95,
    "bright gold highlight", "Command Gold mixed 55% Alice Blue")
tok("COLOR_BORDER_DANGER", CHERRY, 0.75, "danger border", "Cherry Rose @ 0.75")

tok("COLOR_BTN_NORMAL", BG_PANEL_RGB, 0.88, "button rest", "BG_PANEL rgb @ 0.88")
tok("COLOR_BTN_HOVER", BG_CARD_RGB, 0.95, "button hover", "BG_CARD rgb @ 0.95")
tok("COLOR_BTN_PRESSED", darken(mix(SHADOW, OCEAN, 0.13), 0.02), 0.98,
    "button pressed", "Shadow Grey cast 13% Ocean Blue, darkened")
tok("COLOR_BTN_DISABLED", SHADOW, 0.45, "button disabled", "Shadow Grey @ 0.45")

tok("COLOR_ACCENT_NORMAL", OCEAN, 0.95, "accent button rest", "Ocean Blue @ 0.95")
tok("COLOR_ACCENT_HOVER", lighten(OCEAN, 0.11), 1.0, "accent button hover", "Ocean Blue lightened")
tok("COLOR_ACCENT_PRESSED", mix(OCEAN, SHADOW, 0.28), 1.0,
    "accent button pressed", "Ocean Blue mixed 28% Shadow Grey")

tok("COLOR_DANGER_NORMAL", CHERRY, 0.90, "danger button rest", "Cherry Rose @ 0.90")
tok("COLOR_DANGER_HOVER", lighten(CHERRY, 0.10), 0.96, "danger button hover", "Cherry Rose lightened")
tok("COLOR_DANGER_PRESSED", mix(CHERRY, SHADOW, 0.25), 1.0,
    "danger button pressed", "Cherry Rose mixed 25% Shadow Grey")

tok("COLOR_SLOT_NORMAL", BG_PANEL_RGB, 0.65, "slot button rest", "BG_PANEL rgb @ 0.65")
tok("COLOR_SLOT_HOVER", BG_CARD_RGB, 0.85, "slot button hover", "BG_CARD rgb @ 0.85")
tok("COLOR_SLOT_ACTIVE", OCEAN, 0.95, "slot active", "Ocean Blue @ 0.95")

tok("COLOR_TEXT_PRIMARY", ALICE, 1.0, "primary text", "Alice Blue")
tok("COLOR_TEXT_SECONDARY", mix(ALICE, STEEL, 0.30), 1.0,
    "secondary text", "Alice Blue mixed 30% steel")
tok("COLOR_TEXT_MUTED", mix(ALICE, STEEL, 0.46), 1.0,
    "muted / placeholder text", "Alice Blue mixed 46% steel")
tok("COLOR_TEXT_DISABLED", mix(ALICE, STEEL, 0.46), 0.65, "disabled text", "Muted rgb @ 0.65")
tok("COLOR_TEXT_GOLD", lighten(GOLD, 0.10), 1.0, "gold text (command points)", "Command Gold lightened")
tok("COLOR_TEXT_SUCCESS", lighten(JUNGLE, 0.14), 1.0, "success text", "Jungle Green lightened")
tok("COLOR_TEXT_DANGER", lighten(CHERRY, 0.33), 1.0, "danger text", "Cherry Rose lightened")
tok("COLOR_TEXT_ON_DANGER", mix(CHERRY, ALICE, 0.82), 1.0,
    "text on DangerButton fill", "Cherry Rose mixed 82% Alice Blue")

tok("COLOR_SCROLL_TRACK", BG_DEEP_RGB, 0.60, "scrollbar track", "BG_DEEP rgb @ 0.60")

tok("COLOR_FEEDBACK_LOSS", lighten(mix(CHERRY, GOLD, 0.18), 0.30), 1.0,
    "floating text: damage / losses", "Cherry Rose + Gold ember, lightened")
tok("COLOR_FEEDBACK_GAIN", mix(JUNGLE, ALICE, 0.30), 1.0,
    "floating text: troops / reinforcement", "Jungle Green mixed 30% Alice Blue")
tok("COLOR_FEEDBACK_REINFORCE", mix(OCEAN, ALICE, 0.32), 1.0,
    "floating text: fortify / defense", "Ocean Blue mixed 32% Alice Blue")
tok("COLOR_FEEDBACK_TECH", lighten(mix(OCEAN, JUNGLE, 0.45), 0.16), 1.0,
    "floating text: radar / tech", "Ocean+Jungle teal, lightened")
tok("COLOR_FEEDBACK_BUILD", GOLD, 1.0, "floating text: construction", "Command Gold")
tok("COLOR_FEEDBACK_SUPPLY", mix(GOLD, CHERRY, 0.30), 1.0,
    "floating text: supply / logistics", "Command Gold mixed 30% Cherry Rose")
tok("COLOR_FACTION_FALLBACK", darken(mix(SHADOW, OCEAN, 0.30), 0.02), 1.0,
    "unknown-faction badge fill", "Shadow Grey cast 30% Ocean Blue, darkened")

# ---------------------------------------------------------------- report
OLD = {  # exact old token values from ui_theme.gd v1 (rgb, alpha)
    "COLOR_OCEAN_BLUE": (0.145, 0.537, 0.741, 1.0),
    "COLOR_JUNGLE_GREEN": (0.051, 0.667, 0.463, 1.0),
    "COLOR_CHERRY_ROSE": (0.624, 0.125, 0.259, 1.0),
    "COLOR_SHADOW_GREY": (0.137, 0.145, 0.157, 1.0),
    "COLOR_ALICE_BLUE": (0.918, 0.965, 1.000, 1.0),
    "COLOR_BG_DEEP": (0.090, 0.155, 0.190, 0.96),
    "COLOR_BG_PANEL": (0.158, 0.198, 0.228, 0.90),
    "COLOR_BG_CARD": (0.200, 0.245, 0.280, 0.88),
    "COLOR_BG_DANGER": (0.190, 0.045, 0.075, 0.92),
    "COLOR_BG_BACKDROP": (0.055, 0.065, 0.080, 0.70),
    "COLOR_ANCHOR_SLATE": (0.090, 0.155, 0.190, 0.94),
    "COLOR_BORDER_SUBTLE": (0.290, 0.440, 0.610, 0.50),
    "COLOR_BORDER_ACCENT": (0.145, 0.537, 0.741, 0.80),
    "COLOR_BORDER_GOLD": (0.950, 0.780, 0.220, 0.92),
    "COLOR_BORDER_GOLD_SOFT": (0.950, 0.780, 0.220, 0.35),
    "COLOR_BORDER_GOLD_HIGHLIGHT": (1.0, 0.950, 0.650, 0.95),
    "COLOR_BORDER_DANGER": (0.624, 0.125, 0.259, 0.75),
    "COLOR_BTN_NORMAL": (0.158, 0.198, 0.228, 0.88),
    "COLOR_BTN_HOVER": (0.200, 0.245, 0.280, 0.95),
    "COLOR_BTN_PRESSED": (0.120, 0.155, 0.185, 0.98),
    "COLOR_BTN_DISABLED": (0.137, 0.145, 0.157, 0.45),
    "COLOR_ACCENT_NORMAL": (0.145, 0.537, 0.741, 0.95),
    "COLOR_ACCENT_HOVER": (0.250, 0.650, 0.840, 1.0),
    "COLOR_ACCENT_PRESSED": (0.100, 0.400, 0.600, 1.0),
    "COLOR_DANGER_NORMAL": (0.624, 0.125, 0.259, 0.90),
    "COLOR_DANGER_HOVER": (0.720, 0.220, 0.360, 0.96),
    "COLOR_DANGER_PRESSED": (0.500, 0.100, 0.210, 1.0),
    "COLOR_SLOT_NORMAL": (0.158, 0.198, 0.228, 0.65),
    "COLOR_SLOT_HOVER": (0.200, 0.245, 0.280, 0.85),
    "COLOR_SLOT_ACTIVE": (0.145, 0.537, 0.741, 0.95),
    "COLOR_TEXT_PRIMARY": (0.918, 0.965, 1.0, 1.0),
    "COLOR_TEXT_SECONDARY": (0.700, 0.780, 0.880, 1.0),
    "COLOR_TEXT_MUTED": (0.550, 0.630, 0.740, 1.0),
    "COLOR_TEXT_GOLD": (1.0, 0.86, 0.28, 1.0),
    "COLOR_TEXT_SUCCESS": (0.051, 0.667, 0.463, 1.0),
    "COLOR_TEXT_DANGER": (0.720, 0.220, 0.360, 1.0),
    "COLOR_TEXT_DISABLED": (0.550, 0.630, 0.740, 0.65),
}

print("=" * 100)
print("TOKEN TABLE  (old -> new)")
print("=" * 100)
for name, (c, role, deriv) in T.items():
    old = OLD.get(name)
    old_s = ("%s -> " % hexs(old)) if old else "        -> "
    chg = "" if (old and key4(old) == key4(c)) else "  *"
    print("%-32s %s %s a=%.2f  %-42s%s" % (name, old_s, hexs(c), c[3], role, chg))

print()
print("=" * 100)
print("CONTRAST CHECKS (WCAG)")
print("=" * 100)
PANEL = T["COLOR_BG_PANEL"][0]
DEEP = T["COLOR_BG_DEEP"][0]
MAP_DARK = (0.059, 0.090, 0.133, 1.0)  # approx dark map ocean
checks = [
    ("TEXT_PRIMARY on BG_DEEP", T["COLOR_TEXT_PRIMARY"][0], DEEP, 7.0),
    ("TEXT_SECONDARY on BG_PANEL", T["COLOR_TEXT_SECONDARY"][0], PANEL, 7.0),
    ("TEXT_MUTED on BG_PANEL", T["COLOR_TEXT_MUTED"][0], PANEL, 4.5),
    ("TEXT_GOLD on BG_PANEL", T["COLOR_TEXT_GOLD"][0], PANEL, 4.5),
    ("TEXT_SUCCESS on BG_PANEL", T["COLOR_TEXT_SUCCESS"][0], PANEL, 4.5),
    ("TEXT_DANGER on BG_PANEL", T["COLOR_TEXT_DANGER"][0], PANEL, 4.5),
    ("TEXT_ON_DANGER on DANGER_NORMAL", T["COLOR_TEXT_ON_DANGER"][0], T["COLOR_DANGER_NORMAL"][0], 4.5),
    ("FEEDBACK_LOSS on map", T["COLOR_FEEDBACK_LOSS"][0], MAP_DARK, 4.5),
    ("FEEDBACK_GAIN on map", T["COLOR_FEEDBACK_GAIN"][0], MAP_DARK, 4.5),
    ("FEEDBACK_REINFORCE on map", T["COLOR_FEEDBACK_REINFORCE"][0], MAP_DARK, 4.5),
    ("FEEDBACK_TECH on map", T["COLOR_FEEDBACK_TECH"][0], MAP_DARK, 4.5),
    ("FEEDBACK_BUILD on map", T["COLOR_FEEDBACK_BUILD"][0], MAP_DARK, 4.5),
    ("FEEDBACK_SUPPLY on map", T["COLOR_FEEDBACK_SUPPLY"][0], MAP_DARK, 4.5),
]
for label, fg, bg, need in checks:
    r = contrast(fg, bg)
    print("%-42s %5.2f:1  %s (need %.1f)" % (label, r, "PASS" if r >= need else "FAIL", need))

# ---------------------------------------------------------------- ui_theme.gd const block
ORDER = [
    ("# --- Base Palette (anchors) ---", [
        "COLOR_OCEAN_BLUE", "COLOR_JUNGLE_GREEN", "COLOR_CHERRY_ROSE",
        "COLOR_SHADOW_GREY", "COLOR_ALICE_BLUE", "COLOR_GOLD"]),
    ("# --- Derived Surface Tokens ---", [
        "COLOR_BG_BACKDROP", "COLOR_BG_DEEP", "COLOR_BG_PANEL", "COLOR_BG_CARD",
        "COLOR_BG_DANGER", "COLOR_ANCHOR_SLATE"]),
    ("# --- Border Tokens ---", [
        "COLOR_BORDER_SUBTLE", "COLOR_BORDER_ACCENT", "COLOR_BORDER_GOLD",
        "COLOR_BORDER_GOLD_SOFT", "COLOR_BORDER_GOLD_HIGHLIGHT", "COLOR_BORDER_DANGER"]),
    ("# --- Interactive Control Colors ---", [
        "COLOR_BTN_NORMAL", "COLOR_BTN_HOVER", "COLOR_BTN_PRESSED", "COLOR_BTN_DISABLED",
        "COLOR_ACCENT_NORMAL", "COLOR_ACCENT_HOVER", "COLOR_ACCENT_PRESSED",
        "COLOR_DANGER_NORMAL", "COLOR_DANGER_HOVER", "COLOR_DANGER_PRESSED",
        "COLOR_SLOT_NORMAL", "COLOR_SLOT_HOVER", "COLOR_SLOT_ACTIVE"]),
    ("# --- Typography Colors ---", [
        "COLOR_TEXT_PRIMARY", "COLOR_TEXT_SECONDARY", "COLOR_TEXT_MUTED",
        "COLOR_TEXT_DISABLED", "COLOR_TEXT_GOLD", "COLOR_TEXT_SUCCESS",
        "COLOR_TEXT_DANGER", "COLOR_TEXT_ON_DANGER"]),
    ("# --- Floating Combat / Feedback Colors ---", [
        "COLOR_FEEDBACK_LOSS", "COLOR_FEEDBACK_GAIN", "COLOR_FEEDBACK_REINFORCE",
        "COLOR_FEEDBACK_TECH", "COLOR_FEEDBACK_BUILD", "COLOR_FEEDBACK_SUPPLY",
        "COLOR_FACTION_FALLBACK"]),
    ("# --- Misc Tokens ---", [
        "COLOR_SCROLL_TRACK"]),
]

lines = []
for header, names in ORDER:
    lines.append(header)
    for n in names:
        c, role, deriv = T[n]
        lines.append("const %s := %-40s # %s — %s" % (n, fmt_gd4(c), hexs(c), role))
    lines.append("")
OUT_BLOCK.write_text("\n".join(lines), encoding="utf-8")
print("\ntoken block written:", OUT_BLOCK)

# ---------------------------------------------------------------- game_theme.tres transform
if not BASELINE.exists():
    shutil.copyfile(TRES_SRC, BASELINE)
    print("baseline saved:", BASELINE)

src = BASELINE.read_text(encoding="utf-8")

def newval(c):
    return T[c[3]][0] if c[3] in T else None

# old key (rounded 4-tuple) -> new 4-tuple
MAP = {}
for name, old in OLD.items():
    MAP[key4(old)] = key4(T[name][0])
MAP[key4((0, 0, 0, 0))] = (0, 0, 0, 0)
MAP[key4((1, 1, 1, 1))] = key4(T["COLOR_TEXT_PRIMARY"][0])            # white hovers -> Alice Blue
MAP[key4((1, 0.85, 0.85, 1))] = key4(T["COLOR_TEXT_ON_DANGER"][0])    # danger button text
MAP[key4((0.25, 0.65, 0.84, 0.45))] = key4(
    T["COLOR_ACCENT_HOVER"][0][:3] + (0.45,))                          # selection
MAP[key4((0.09, 0.155, 0.19, 0.6))] = key4(T["COLOR_SCROLL_TRACK"][0])  # scrollbar track drift

unmapped = {}
stats = {"changed": 0, "same": 0}

def repl(m):
    parts = [float(p) for p in m.group(1).split(",")]
    k = key4(tuple(parts))
    if k in MAP:
        nv = MAP[k]
        if key4(tuple(parts)) != nv:
            stats["changed"] += 1
        else:
            stats["same"] += 1
        return fmt_tres4(nv)
    unmapped[m.group(0)] = unmapped.get(m.group(0), 0) + 1
    return m.group(0)

out = re.sub(r"Color\(([-\d.,\s]+)\)", repl, src)
OUT_TRES.write_text(out, encoding="utf-8")
print("transformed theme written:", OUT_TRES)

print("tres transform: %d literals changed, %d already identical, %d unmapped"
      % (stats["changed"], stats["same"], len(unmapped)))
for lit, n in unmapped.items():
    print("  UNMAPPED x%d: %s" % (n, lit))

# verify every literal in the new tres resolves to a known new value
known = set()
for c, _, _ in T.values():
    known.add(key4(c))
known.update([(0, 0, 0, 0), key4((0.255, 0.647, 0.851, 0.45))])
bad = []
for m in re.finditer(r"Color\(([-\d.,\s]+)\)", out):
    k = key4(tuple(float(p) for p in m.group(1).split(",")))
    if k not in known:
        bad.append(m.group(0))
print("post-check: %d literal(s) in new tres not matching any token value" % len(bad))
for b in sorted(set(bad)):
    print("  OFF-TOKEN:", b)
print("DONE")