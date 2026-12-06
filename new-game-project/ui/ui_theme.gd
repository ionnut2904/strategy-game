extends RefCounted
class_name UITheme

## Modern Grand Strategy UI Theme & Design Tokens — "Deep Command" pass.
## Six anchors: Ocean Blue #2589bd, Jungle Green #0dab76, Cherry Rose #9f2042,
## Shadow Grey #232528, Alice Blue #eaf6ff, Command Gold #f2c738.
## Surfaces form a cool navy elevation ladder (backdrop < deep < panel < card)
## lifted off the scene with drop shadows; semantic ramps brighten their anchor
## so every label keeps WCAG AA contrast on its actual background.
## One stylebox factory (with optional shadow), semantic type variations
## shared across all screens.

# --- Base Palette (anchors — exact brand colors) ---
const COLOR_OCEAN_BLUE := Color(0.145, 0.537, 0.741, 1.0) # #2589BD — brand / primary accent
const COLOR_JUNGLE_GREEN := Color(0.051, 0.671, 0.463, 1.0) # #0DAB76 — success / growth
const COLOR_CHERRY_ROSE := Color(0.624, 0.125, 0.259, 1.0) # #9F2042 — danger / war
const COLOR_SHADOW_GREY := Color(0.137, 0.145, 0.157, 1.0) # #232528 — neutral dark
const COLOR_ALICE_BLUE := Color(0.918, 0.965, 1.000, 1.0) # #EAF6FF — light foreground
const COLOR_GOLD := Color(0.949, 0.780, 0.220, 1.0) # #F2C738 — command gold (faction / command points)

# --- Elevation & Glass (drop shadows lift surfaces; sheen fakes the glass edge) ---
const COLOR_DROP_SHADOW := Color(0.0, 0.015, 0.04, 0.50) # navy-black, panels / modals
const COLOR_SHADOW_SOFT := Color(0.0, 0.015, 0.04, 0.32) # lighter hover shadow
const COLOR_GLASS_SHEEN := Color(0.918, 0.965, 1.0, 0.13) # alice top-edge highlight (panels)
const COLOR_GLASS_SHEEN_STRONG := Color(0.918, 0.965, 1.0, 0.22) # brighter sheen (buttons / CTA)

# --- Derived Surface Tokens (translucent cool navy: frosted glass over the scene) ---
const COLOR_BG_BACKDROP := Color(0.031, 0.051, 0.075, 0.72) # #080D13 — fullscreen modal scrim
const COLOR_BG_DEEP := Color(0.078, 0.118, 0.161, 0.86) # #141E29 — inputs / popups / tooltips / toast / capsule
const COLOR_BG_PANEL := Color(0.122, 0.173, 0.224, 0.62) # #1F2C39 — frosted glass / top bar / modal
const COLOR_BG_CARD := Color(0.161, 0.220, 0.271, 0.68) # #293845 — nested card / pill surface
const COLOR_BG_DANGER := Color(0.169, 0.039, 0.055, 0.86) # #2B0A0E — danger surface
const COLOR_ANCHOR_SLATE := Color(0.078, 0.118, 0.161, 0.96) # #141E29 — globe label outline

# --- Border Tokens (used only where they communicate structure/affordance) ---
const COLOR_BORDER_SUBTLE := Color(0.243, 0.333, 0.404, 0.35) # #3E5567 — faint hairline / separator
const COLOR_BORDER_ACCENT := Color(0.145, 0.537, 0.741, 0.85) # #2589BD — accent border
const COLOR_BORDER_GOLD := Color(0.949, 0.780, 0.220, 0.92) # #F2C738 — gold border
const COLOR_BORDER_GOLD_SOFT := Color(0.949, 0.780, 0.220, 0.35) # #F2C738 — soft gold border
const COLOR_BORDER_GOLD_HIGHLIGHT := Color(0.932, 0.882, 0.649, 0.95) # #EEE1A5 — bright gold highlight
const COLOR_BORDER_DANGER := Color(0.624, 0.125, 0.259, 0.80) # #9F2042 — danger border

# --- Interactive Control Colors ---
const COLOR_BTN_NORMAL := Color(0.122, 0.173, 0.224, 0.55) # #1F2C39 — glass button rest
const COLOR_BTN_HOVER := Color(0.161, 0.220, 0.271, 0.72) # #293845 — glass button hover
const COLOR_BTN_PRESSED := Color(0.094, 0.141, 0.188, 0.88) # #182430 — button pressed
const COLOR_BTN_DISABLED := Color(0.137, 0.145, 0.157, 0.45) # #232528 — button disabled

const COLOR_ACCENT_NORMAL := Color(0.145, 0.537, 0.741, 0.97) # #2589BD — accent rest
const COLOR_ACCENT_HOVER := Color(0.255, 0.647, 0.851, 1.0) # #41A5D9 — accent hover
const COLOR_ACCENT_PRESSED := Color(0.106, 0.388, 0.545, 1.0) # #1B638B — accent pressed / depth edge

const COLOR_DANGER_NORMAL := Color(0.624, 0.125, 0.259, 0.92) # #9F2042 — danger rest
const COLOR_DANGER_HOVER := Color(0.724, 0.225, 0.359, 0.96) # #B83A5C — danger hover
const COLOR_DANGER_PRESSED := Color(0.502, 0.130, 0.234, 1.0) # #80213B — danger pressed

const COLOR_SLOT_NORMAL := Color(0.122, 0.173, 0.224, 0.65) # #1F2C39 — slot rest
const COLOR_SLOT_HOVER := Color(0.161, 0.220, 0.271, 0.85) # #293845 — slot hover
const COLOR_SLOT_ACTIVE := Color(0.145, 0.537, 0.741, 0.95) # #2589BD — slot active

# --- Typography Colors (Alice Blue stepped toward steel; ramps brightened for dark UIs) ---
const COLOR_TEXT_PRIMARY := Color(0.918, 0.965, 1.000, 1.0) # #EAF6FF — primary text
const COLOR_TEXT_SECONDARY := Color(0.685, 0.784, 0.843, 1.0) # #AFC8D7 — secondary text
const COLOR_TEXT_MUTED := Color(0.561, 0.687, 0.760, 1.0) # #8FAFC2 — muted / placeholder text
const COLOR_TEXT_DISABLED := Color(0.561, 0.687, 0.760, 0.65) # #8FAFC2 @ 0.65 — disabled text
const COLOR_TEXT_GOLD := Color(1.000, 0.880, 0.320, 1.0) # #FFE052 — gold text (command points)
const COLOR_TEXT_SUCCESS := Color(0.191, 0.811, 0.603, 1.0) # #31CF9A — success text
const COLOR_TEXT_DANGER := Color(0.954, 0.455, 0.589, 1.0) # #F67798 — danger text
const COLOR_TEXT_ON_DANGER := Color(0.918, 0.965, 1.000, 1.0) # #EAF6FF — text on DangerButton fill

# --- Floating Combat / Feedback Colors (brightened anchor mixes for dark-map contrast) ---
const COLOR_FEEDBACK_LOSS := Color(0.982, 0.543, 0.552, 1.0) # #FA8B8D — float: damage / losses
const COLOR_FEEDBACK_GAIN := Color(0.311, 0.759, 0.624, 1.0) # #4FC29F — float: troops gained
const COLOR_FEEDBACK_REINFORCE := Color(0.392, 0.674, 0.824, 1.0) # #64ACD2 — float: fortify / defend
const COLOR_FEEDBACK_TECH := Color(0.263, 0.757, 0.776, 1.0) # #43C1C6 — float: radar / tech
const COLOR_FEEDBACK_BUILD := Color(0.949, 0.780, 0.220, 1.0) # #F2C738 — float: construction
const COLOR_FEEDBACK_SUPPLY := Color(0.851, 0.584, 0.231, 1.0) # #D9953B — float: supply / logistics
const COLOR_FACTION_FALLBACK := Color(0.120, 0.243, 0.312, 1.0) # #1E3E50 — unknown-faction badge fill

# --- Misc Tokens ---
const COLOR_SCROLL_TRACK := Color(0.078, 0.118, 0.161, 0.35) # #141E29 @ 0.35 — scrollbar track

# --- Typography Scale ---
const FONT_TITLE := 26
const FONT_HEADING := 18
const FONT_SUBHEADING := 15
const FONT_BODY := 13
const FONT_SMALL := 11
const FONT_TINY := 10

# --- Radii & Spacing ---
const RADIUS_SM := 8
const RADIUS_MD := 12
const RADIUS_LG := 16
const RADIUS_PILL := 28

const THEME_PATH := "res://ui/theme/game_theme.tres"


static func make_stylebox(
	bg: Color,
	border: Color = COLOR_BORDER_SUBTLE,
	border_width: int = 1,
	radius: int = RADIUS_MD,
	pad_x: int = -1,
	pad_y: int = -1,
	shadow_size: int = 0,
	shadow_offset: Vector2 = Vector2.ZERO,
	shadow_color: Color = COLOR_DROP_SHADOW
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	if pad_x >= 0:
		sb.content_margin_left = pad_x
		sb.content_margin_right = pad_x
	if pad_y >= 0:
		sb.content_margin_top = pad_y
		sb.content_margin_bottom = pad_y
	if shadow_size > 0:
		sb.shadow_size = shadow_size
		sb.shadow_offset = shadow_offset
		sb.shadow_color = shadow_color
	return sb


## Fakes a frosted-glass top edge: a 1px light highlight on the top border only.
## Panels stay borderless on the other sides so they read as glass, not boxes.
static func sheen_top(sb: StyleBoxFlat, color: Color = COLOR_GLASS_SHEEN) -> StyleBoxFlat:
	sb.border_width_top = 1
	sb.border_color = color
	return sb


static func build_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = FONT_BODY

	# --- PanelContainer (Base + Variations) — frosted glass: translucency + sheen + shadow, no boxed borders ---
	var glass_panel := make_stylebox(COLOR_BG_PANEL, COLOR_GLASS_SHEEN, 0, RADIUS_MD, 14, 10, 12, Vector2(0, 4))
	sheen_top(glass_panel)
	theme.set_stylebox("panel", "PanelContainer", glass_panel)
	theme.set_type_variation("GlassPanel", "PanelContainer")
	theme.set_stylebox("panel", "GlassPanel", glass_panel)

	var modal_panel := make_stylebox(COLOR_BG_PANEL, COLOR_GLASS_SHEEN, 0, RADIUS_LG, 24, 20, 26, Vector2(0, 10))
	sheen_top(modal_panel)
	theme.set_type_variation("ModalPanel", "PanelContainer")
	theme.set_stylebox("panel", "ModalPanel", modal_panel)

	var card_panel := make_stylebox(COLOR_BG_CARD, COLOR_GLASS_SHEEN, 0, RADIUS_SM, 12, 8, 8, Vector2(0, 3))
	sheen_top(card_panel)
	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", card_panel)

	var card_gold := make_stylebox(COLOR_BG_CARD, COLOR_BORDER_GOLD_SOFT, 1, RADIUS_SM, 12, 8, 8, Vector2(0, 3))
	theme.set_type_variation("GoldCardPanel", "PanelContainer")
	theme.set_stylebox("panel", "GoldCardPanel", card_gold)

	var danger_panel := make_stylebox(COLOR_BG_DANGER, COLOR_GLASS_SHEEN, 0, RADIUS_MD, 12, 10, 12, Vector2(0, 4))
	sheen_top(danger_panel)
	theme.set_type_variation("DangerPanel", "PanelContainer")
	theme.set_stylebox("panel", "DangerPanel", danger_panel)

	var capsule_panel := make_stylebox(COLOR_BG_DEEP, COLOR_GLASS_SHEEN, 0, RADIUS_PILL, 20, 6, 10, Vector2(0, 4))
	sheen_top(capsule_panel)
	theme.set_type_variation("CapsulePanel", "PanelContainer")
	theme.set_stylebox("panel", "CapsulePanel", capsule_panel)

	var top_bar_panel := make_stylebox(COLOR_BG_PANEL, COLOR_BORDER_ACCENT, 0, 0, 16, 8, 8, Vector2(0, 3))
	top_bar_panel.border_width_bottom = 2
	theme.set_type_variation("TopBarPanel", "PanelContainer")
	theme.set_stylebox("panel", "TopBarPanel", top_bar_panel)

	var toast_panel := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_GOLD, 0, RADIUS_SM, 12, 8, 8, Vector2(0, 3))
	toast_panel.border_width_left = 3
	theme.set_type_variation("ToastPanel", "PanelContainer")
	theme.set_stylebox("panel", "ToastPanel", toast_panel)

	var pill_panel := make_stylebox(COLOR_BG_CARD, COLOR_GLASS_SHEEN, 0, RADIUS_SM, 10, 4, 6, Vector2(0, 2), COLOR_SHADOW_SOFT)
	sheen_top(pill_panel)
	theme.set_type_variation("PillPanel", "PanelContainer")
	theme.set_stylebox("panel", "PillPanel", pill_panel)

	# --- Label (Base + Variations) ---
	theme.set_color("font_color", "Label", COLOR_TEXT_PRIMARY)
	theme.set_font_size("font_size", "Label", FONT_BODY)

	theme.set_type_variation("TitleLabel", "Label")
	theme.set_font_size("font_size", "TitleLabel", FONT_TITLE)
	theme.set_color("font_color", "TitleLabel", COLOR_TEXT_PRIMARY)

	theme.set_type_variation("HeadingLabel", "Label")
	theme.set_font_size("font_size", "HeadingLabel", FONT_HEADING)
	theme.set_color("font_color", "HeadingLabel", COLOR_TEXT_PRIMARY)

	theme.set_type_variation("SectionLabel", "Label")
	theme.set_font_size("font_size", "SectionLabel", FONT_SMALL)
	theme.set_color("font_color", "SectionLabel", COLOR_TEXT_SECONDARY)

	theme.set_type_variation("MutedLabel", "Label")
	theme.set_font_size("font_size", "MutedLabel", FONT_BODY)
	theme.set_color("font_color", "MutedLabel", COLOR_TEXT_SECONDARY)

	theme.set_type_variation("GoldLabel", "Label")
	theme.set_font_size("font_size", "GoldLabel", FONT_SUBHEADING)
	theme.set_color("font_color", "GoldLabel", COLOR_TEXT_GOLD)

	theme.set_type_variation("DangerLabel", "Label")
	theme.set_font_size("font_size", "DangerLabel", FONT_SMALL)
	theme.set_color("font_color", "DangerLabel", COLOR_TEXT_DANGER)

	# --- Button (Base + Variations) ---
	var btn_normal := make_stylebox(COLOR_BTN_NORMAL, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8)
	sheen_top(btn_normal)
	var btn_hover := make_stylebox(COLOR_BTN_HOVER, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8, 6, Vector2(0, 2), COLOR_SHADOW_SOFT)
	sheen_top(btn_hover)
	var btn_pressed := make_stylebox(COLOR_BTN_PRESSED, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8)
	sheen_top(btn_pressed)
	var btn_disabled := make_stylebox(COLOR_BTN_DISABLED, Color(0, 0, 0, 0), 0, RADIUS_SM, 14, 8)
	var btn_focus := make_stylebox(Color(0, 0, 0, 0), COLOR_BORDER_ACCENT, 1, RADIUS_SM, 14, 8)

	_apply_button_styles(theme, "Button", btn_normal, btn_hover, btn_pressed, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "Button", FONT_BODY)

	# AccentButton (Primary CTA) — darker bottom edge fakes depth
	var acc_norm := make_stylebox(COLOR_ACCENT_NORMAL, COLOR_ACCENT_PRESSED, 0, RADIUS_SM, 16, 9, 8, Vector2(0, 3))
	acc_norm.border_width_bottom = 3
	var acc_hov := make_stylebox(COLOR_ACCENT_HOVER, COLOR_ACCENT_PRESSED, 0, RADIUS_SM, 16, 9, 10, Vector2(0, 4))
	acc_hov.border_width_bottom = 3
	var acc_pres := make_stylebox(COLOR_ACCENT_PRESSED, COLOR_ACCENT_PRESSED, 0, RADIUS_SM, 16, 9)
	theme.set_type_variation("AccentButton", "Button")
	_apply_button_styles(theme, "AccentButton", acc_norm, acc_hov, acc_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# DangerButton
	var dng_norm := make_stylebox(COLOR_DANGER_NORMAL, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8)
	sheen_top(dng_norm)
	var dng_hov := make_stylebox(COLOR_DANGER_HOVER, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8, 6, Vector2(0, 2), COLOR_SHADOW_SOFT)
	sheen_top(dng_hov)
	var dng_pres := make_stylebox(COLOR_DANGER_PRESSED, COLOR_GLASS_SHEEN_STRONG, 0, RADIUS_SM, 14, 8)
	sheen_top(dng_pres)
	theme.set_type_variation("DangerButton", "Button")
	_apply_button_styles(theme, "DangerButton", dng_norm, dng_hov, dng_pres, btn_disabled, btn_focus,
		COLOR_TEXT_ON_DANGER, COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_DISABLED)

	# SlotButton & SlotActiveButton
	var slot_norm := make_stylebox(COLOR_SLOT_NORMAL, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 8, 5)
	var slot_hov := make_stylebox(COLOR_SLOT_HOVER, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 8, 5, 6, Vector2(0, 2), COLOR_SHADOW_SOFT)
	var slot_pres := make_stylebox(COLOR_SLOT_ACTIVE, COLOR_BORDER_GOLD, 2, RADIUS_SM, 8, 5)
	theme.set_type_variation("SlotButton", "Button")
	_apply_button_styles(theme, "SlotButton", slot_norm, slot_hov, slot_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	var slot_act := make_stylebox(COLOR_SLOT_ACTIVE, COLOR_BORDER_GOLD, 2, RADIUS_SM, 8, 5, 6, Vector2(0, 2))
	var slot_act_hov := make_stylebox(COLOR_ACCENT_HOVER, COLOR_BORDER_GOLD_HIGHLIGHT, 2, RADIUS_SM, 8, 5, 8, Vector2(0, 3))
	theme.set_type_variation("SlotActiveButton", "Button")
	_apply_button_styles(theme, "SlotActiveButton", slot_act, slot_act_hov, slot_act, btn_disabled, btn_focus,
		COLOR_TEXT_GOLD, COLOR_TEXT_GOLD, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# IconButton (Compact HUD icon controls)
	var ico_norm := make_stylebox(COLOR_SLOT_NORMAL, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 8, 5)
	var ico_hov := make_stylebox(COLOR_BTN_HOVER, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 8, 5, 6, Vector2(0, 2), COLOR_SHADOW_SOFT)
	var ico_pres := make_stylebox(COLOR_BTN_PRESSED, COLOR_BORDER_GOLD, 1, RADIUS_SM, 8, 5)
	theme.set_type_variation("IconButton", "Button")
	_apply_button_styles(theme, "IconButton", ico_norm, ico_hov, ico_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# --- OptionButton ---
	_apply_button_styles(theme, "OptionButton", btn_normal, btn_hover, btn_pressed, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "OptionButton", FONT_BODY)

	# --- CheckButton & CheckBox ---
	var chk_norm := make_stylebox(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, RADIUS_SM, 6, 4)
	var chk_hov := make_stylebox(COLOR_SLOT_HOVER, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 6, 4)
	for ctrl_type in ["CheckButton", "CheckBox"]:
		_apply_button_styles(theme, ctrl_type, chk_norm, chk_hov, chk_hov, chk_norm, btn_focus,
			COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
		theme.set_font_size("font_size", ctrl_type, FONT_BODY)

	# --- LineEdit ---
	var le_norm := make_stylebox(Color(COLOR_BG_DEEP.r, COLOR_BG_DEEP.g, COLOR_BG_DEEP.b, 0.95), COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 12, 7)
	var le_focus := make_stylebox(COLOR_BG_PANEL, COLOR_BORDER_ACCENT, 2, RADIUS_SM, 12, 7)
	var le_ro := make_stylebox(COLOR_BTN_DISABLED, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 12, 7)
	theme.set_stylebox("normal", "LineEdit", le_norm)
	theme.set_stylebox("focus", "LineEdit", le_focus)
	theme.set_stylebox("read_only", "LineEdit", le_ro)
	theme.set_color("font_color", "LineEdit", COLOR_TEXT_PRIMARY)
	theme.set_color("font_placeholder_color", "LineEdit", COLOR_TEXT_MUTED)
	theme.set_color("caret_color", "LineEdit", COLOR_TEXT_GOLD)
	theme.set_color("selection_color", "LineEdit", Color(COLOR_ACCENT_HOVER.r, COLOR_ACCENT_HOVER.g, COLOR_ACCENT_HOVER.b, 0.45))

	# --- PopupMenu (used by OptionButton dropdowns) ---
	var pop_bg := make_stylebox(Color(COLOR_BG_DEEP.r, COLOR_BG_DEEP.g, COLOR_BG_DEEP.b, 0.97), COLOR_BORDER_ACCENT, 1, RADIUS_SM, 6, 6, 12, Vector2(0, 4))
	var pop_hov := make_stylebox(COLOR_ACCENT_NORMAL, COLOR_BORDER_ACCENT, 0, 6, 8, 4)
	theme.set_stylebox("panel", "PopupMenu", pop_bg)
	theme.set_stylebox("hover", "PopupMenu", pop_hov)
	theme.set_color("font_color", "PopupMenu", COLOR_TEXT_PRIMARY)
	theme.set_color("font_hover_color", "PopupMenu", COLOR_TEXT_PRIMARY)
	theme.set_color("font_disabled_color", "PopupMenu", COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "PopupMenu", FONT_BODY)

	# --- HSlider ---
	var slider_track := make_stylebox(Color(COLOR_BG_DEEP.r, COLOR_BG_DEEP.g, COLOR_BG_DEEP.b, 0.9), Color(0, 0, 0, 0), 0, 6, 0, 0)
	slider_track.content_margin_top = 5
	slider_track.content_margin_bottom = 5
	var slider_fill := make_stylebox(COLOR_ACCENT_HOVER, Color(0, 0, 0, 0), 0, 6, 0, 0)
	var slider_area := make_stylebox(COLOR_ACCENT_NORMAL, Color(0, 0, 0, 0), 0, 6, 0, 0)
	theme.set_stylebox("slider", "HSlider", slider_track)
	theme.set_stylebox("grabber_area", "HSlider", slider_area)
	theme.set_stylebox("grabber_area_highlight", "HSlider", slider_fill)

	# --- Separators ---
	var hsep := StyleBoxLine.new()
	hsep.color = COLOR_BORDER_SUBTLE
	hsep.thickness = 1
	theme.set_stylebox("separator", "HSeparator", hsep)

	var vsep := StyleBoxLine.new()
	vsep.color = COLOR_BORDER_SUBTLE
	vsep.thickness = 1
	vsep.vertical = true
	theme.set_stylebox("separator", "VSeparator", vsep)

	# --- ScrollBars ---
	var sb_track := make_stylebox(COLOR_SCROLL_TRACK, Color(0, 0, 0, 0), 0, 4)
	sb_track.content_margin_left = 3
	sb_track.content_margin_right = 3
	var sb_grab := make_stylebox(Color(COLOR_BORDER_SUBTLE.r, COLOR_BORDER_SUBTLE.g, COLOR_BORDER_SUBTLE.b, 0.55), Color(0, 0, 0, 0), 0, 4)
	var sb_grab_hov := make_stylebox(COLOR_BORDER_ACCENT, Color(0, 0, 0, 0), 0, 4)
	for sb_type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", sb_type, sb_track)
		theme.set_stylebox("grabber", sb_type, sb_grab)
		theme.set_stylebox("grabber_highlight", sb_type, sb_grab_hov)
		theme.set_stylebox("grabber_pressed", sb_type, sb_grab_hov)

	# --- Tooltip ---
	var tip_panel := make_stylebox(Color(COLOR_BG_DEEP.r, COLOR_BG_DEEP.g, COLOR_BG_DEEP.b, 0.97), COLOR_BORDER_GOLD, 1, RADIUS_SM, 10, 6, 8, Vector2(0, 3))
	theme.set_stylebox("panel", "TooltipPanel", tip_panel)
	theme.set_color("font_color", "TooltipLabel", COLOR_TEXT_PRIMARY)
	theme.set_font_size("font_size", "TooltipLabel", FONT_SMALL)

	return theme


static func _apply_button_styles(
	theme: Theme,
	ctrl_type: String,
	normal_sb: StyleBox,
	hover_sb: StyleBox,
	pressed_sb: StyleBox,
	disabled_sb: StyleBox,
	focus_sb: StyleBox,
	col_normal: Color,
	col_hover: Color,
	col_pressed: Color,
	col_disabled: Color
) -> void:
	theme.set_stylebox("normal", ctrl_type, normal_sb)
	theme.set_stylebox("hover", ctrl_type, hover_sb)
	theme.set_stylebox("pressed", ctrl_type, pressed_sb)
	theme.set_stylebox("disabled", ctrl_type, disabled_sb)
	theme.set_stylebox("focus", ctrl_type, focus_sb)
	theme.set_color("font_color", ctrl_type, col_normal)
	theme.set_color("font_hover_color", ctrl_type, col_hover)
	theme.set_color("font_pressed_color", ctrl_type, col_pressed)
	theme.set_color("font_disabled_color", ctrl_type, col_disabled)
	theme.set_color("font_focus_color", ctrl_type, col_normal)