extends RefCounted
class_name UITheme

## Standardized Grand Strategy UI Theme & Design Tokens.
## Provides shared color constants, spacing/typography tokens, and a reusable
## Godot Theme resource with semantic type variations across all screens.

# --- Core Color Palette ---
const COLOR_BG_DEEP := Color(0.035, 0.055, 0.095, 0.94)
const COLOR_BG_PANEL := Color(0.06, 0.095, 0.165, 0.88)
const COLOR_BG_CARD := Color(0.085, 0.13, 0.22, 0.78)
const COLOR_BG_DANGER := Color(0.16, 0.065, 0.08, 0.90)
const COLOR_BG_BACKDROP := Color(0.02, 0.03, 0.06, 0.72)
const COLOR_ANCHOR_SLATE := Color(0.035, 0.045, 0.07, 0.94)

const COLOR_BORDER_SUBTLE := Color(0.22, 0.36, 0.58, 0.45)
const COLOR_BORDER_ACCENT := Color(0.28, 0.56, 0.95, 0.75)
const COLOR_BORDER_GOLD := Color(0.95, 0.78, 0.22, 0.92)
const COLOR_BORDER_GOLD_SOFT := Color(0.95, 0.78, 0.22, 0.35)
const COLOR_BORDER_GOLD_HIGHLIGHT := Color(1.0, 0.95, 0.65, 0.95)
const COLOR_BORDER_DANGER := Color(0.92, 0.32, 0.35, 0.75)

# --- Interactive Control Colors ---
const COLOR_BTN_NORMAL := Color(0.10, 0.16, 0.28, 0.88)
const COLOR_BTN_HOVER := Color(0.15, 0.24, 0.42, 0.95)
const COLOR_BTN_PRESSED := Color(0.08, 0.13, 0.23, 0.98)
const COLOR_BTN_DISABLED := Color(0.05, 0.07, 0.11, 0.45)

const COLOR_ACCENT_NORMAL := Color(0.14, 0.38, 0.78, 0.95)
const COLOR_ACCENT_HOVER := Color(0.20, 0.48, 0.92, 1.0)
const COLOR_ACCENT_PRESSED := Color(0.10, 0.28, 0.60, 1.0)

const COLOR_DANGER_NORMAL := Color(0.45, 0.14, 0.18, 0.90)
const COLOR_DANGER_HOVER := Color(0.62, 0.20, 0.24, 0.96)
const COLOR_DANGER_PRESSED := Color(0.35, 0.10, 0.14, 1.0)

const COLOR_SLOT_NORMAL := Color(0.06, 0.10, 0.17, 0.65)
const COLOR_SLOT_HOVER := Color(0.11, 0.18, 0.30, 0.85)
const COLOR_SLOT_ACTIVE := Color(0.12, 0.28, 0.56, 0.95)

# --- Typography Colors ---
const COLOR_TEXT_PRIMARY := Color(0.93, 0.96, 1.0, 1.0)
const COLOR_TEXT_SECONDARY := Color(0.66, 0.75, 0.88, 1.0)
const COLOR_TEXT_MUTED := Color(0.46, 0.54, 0.66, 1.0)
const COLOR_TEXT_GOLD := Color(1.0, 0.86, 0.28, 1.0)
const COLOR_TEXT_SUCCESS := Color(0.32, 0.92, 0.54, 1.0)
const COLOR_TEXT_DANGER := Color(0.96, 0.40, 0.42, 1.0)
const COLOR_TEXT_DISABLED := Color(0.45, 0.50, 0.58, 0.65)

# --- Typography Scale ---
const FONT_TITLE := 24
const FONT_HEADING := 18
const FONT_SUBHEADING := 15
const FONT_BODY := 13
const FONT_SMALL := 11
const FONT_TINY := 10

# --- Radii & Spacing ---
const RADIUS_SM := 6
const RADIUS_MD := 10
const RADIUS_LG := 14
const RADIUS_PILL := 28

const THEME_PATH := "res://ui/theme/game_theme.tres"


static func make_stylebox(
	bg: Color,
	border: Color = COLOR_BORDER_SUBTLE,
	border_width: int = 1,
	radius: int = RADIUS_MD,
	pad_x: int = -1,
	pad_y: int = -1
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	sb.anti_aliasing_size = 1.0
	if pad_x >= 0:
		sb.content_margin_left = pad_x
		sb.content_margin_right = pad_x
	if pad_y >= 0:
		sb.content_margin_top = pad_y
		sb.content_margin_bottom = pad_y
	return sb


static func build_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = FONT_BODY

	# --- PanelContainer (Base + Variations) ---
	var glass_panel := make_stylebox(COLOR_BG_PANEL, COLOR_BORDER_SUBTLE, 2, RADIUS_MD, 12, 10)
	glass_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	glass_panel.shadow_size = 6
	theme.set_stylebox("panel", "PanelContainer", glass_panel)

	theme.set_type_variation("GlassPanel", "PanelContainer")
	theme.set_stylebox("panel", "GlassPanel", glass_panel)

	var modal_panel := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_ACCENT, 2, RADIUS_LG, 22, 18)
	modal_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	modal_panel.shadow_size = 14
	theme.set_type_variation("ModalPanel", "PanelContainer")
	theme.set_stylebox("panel", "ModalPanel", modal_panel)

	var card_panel := make_stylebox(COLOR_BG_CARD, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 10, 8)
	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", card_panel)

	var card_gold := make_stylebox(Color(0.08, 0.13, 0.22, 0.85), COLOR_BORDER_GOLD_SOFT, 2, RADIUS_SM, 10, 8)
	theme.set_type_variation("GoldCardPanel", "PanelContainer")
	theme.set_stylebox("panel", "GoldCardPanel", card_gold)

	var danger_panel := make_stylebox(COLOR_BG_DANGER, COLOR_BORDER_DANGER, 2, RADIUS_MD, 12, 10)
	danger_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	danger_panel.shadow_size = 6
	theme.set_type_variation("DangerPanel", "PanelContainer")
	theme.set_stylebox("panel", "DangerPanel", danger_panel)

	var capsule_panel := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_ACCENT, 2, RADIUS_PILL, 20, 6)
	capsule_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	capsule_panel.shadow_size = 10
	theme.set_type_variation("CapsulePanel", "PanelContainer")
	theme.set_stylebox("panel", "CapsulePanel", capsule_panel)

	var top_bar_panel := make_stylebox(Color(0.045, 0.07, 0.13, 0.90), COLOR_BORDER_SUBTLE, 0, 0, 16, 8)
	top_bar_panel.border_width_bottom = 2
	top_bar_panel.border_color = COLOR_BORDER_ACCENT
	theme.set_type_variation("TopBarPanel", "PanelContainer")
	theme.set_stylebox("panel", "TopBarPanel", top_bar_panel)

	var toast_panel := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_GOLD, 1, RADIUS_SM, 12, 8)
	toast_panel.border_width_left = 3
	toast_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	toast_panel.shadow_size = 8
	theme.set_type_variation("ToastPanel", "PanelContainer")
	theme.set_stylebox("panel", "ToastPanel", toast_panel)

	var pill_panel := make_stylebox(Color(0.05, 0.08, 0.14, 0.85), COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 10, 4)
	theme.set_type_variation("PillPanel", "PanelContainer")
	theme.set_stylebox("panel", "PillPanel", pill_panel)

	# --- Label (Base + Variations) ---
	theme.set_color("font_color", "Label", COLOR_TEXT_PRIMARY)
	theme.set_font_size("font_size", "Label", FONT_BODY)

	theme.set_type_variation("TitleLabel", "Label")
	theme.set_font_size("font_size", "TitleLabel", FONT_TITLE)
	theme.set_color("font_color", "TitleLabel", COLOR_TEXT_PRIMARY)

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
	var btn_normal := make_stylebox(COLOR_BTN_NORMAL, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 12, 6)
	var btn_hover := make_stylebox(COLOR_BTN_HOVER, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 12, 6)
	var btn_pressed := make_stylebox(COLOR_BTN_PRESSED, COLOR_BORDER_GOLD, 1, RADIUS_SM, 12, 6)
	var btn_disabled := make_stylebox(COLOR_BTN_DISABLED, Color(0.18, 0.22, 0.30, 0.25), 1, RADIUS_SM, 12, 6)
	var btn_focus := make_stylebox(Color(0, 0, 0, 0), COLOR_BORDER_ACCENT, 1, RADIUS_SM, 12, 6)

	_apply_button_styles(theme, "Button", btn_normal, btn_hover, btn_pressed, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "Button", FONT_BODY)

	# AccentButton (Primary CTA)
	var acc_norm := make_stylebox(COLOR_ACCENT_NORMAL, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 14, 7)
	acc_norm.border_width_bottom = 2
	var acc_hov := make_stylebox(COLOR_ACCENT_HOVER, Color(0.45, 0.72, 1.0, 0.95), 1, RADIUS_SM, 14, 7)
	acc_hov.border_width_bottom = 2
	var acc_pres := make_stylebox(COLOR_ACCENT_PRESSED, COLOR_BORDER_GOLD, 1, RADIUS_SM, 14, 7)
	theme.set_type_variation("AccentButton", "Button")
	_apply_button_styles(theme, "AccentButton", acc_norm, acc_hov, acc_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, Color.WHITE, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# DangerButton
	var dng_norm := make_stylebox(COLOR_DANGER_NORMAL, COLOR_BORDER_DANGER, 1, RADIUS_SM, 12, 6)
	var dng_hov := make_stylebox(COLOR_DANGER_HOVER, Color(1.0, 0.45, 0.48, 0.95), 1, RADIUS_SM, 12, 6)
	var dng_pres := make_stylebox(COLOR_DANGER_PRESSED, COLOR_BORDER_DANGER, 1, RADIUS_SM, 12, 6)
	theme.set_type_variation("DangerButton", "Button")
	_apply_button_styles(theme, "DangerButton", dng_norm, dng_hov, dng_pres, btn_disabled, btn_focus,
		Color(1.0, 0.85, 0.85), Color.WHITE, Color.WHITE, COLOR_TEXT_DISABLED)

	# SlotButton & SlotActiveButton
	var slot_norm := make_stylebox(COLOR_SLOT_NORMAL, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 6, 4)
	var slot_hov := make_stylebox(COLOR_SLOT_HOVER, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 6, 4)
	var slot_pres := make_stylebox(COLOR_SLOT_ACTIVE, COLOR_BORDER_GOLD, 2, RADIUS_SM, 6, 4)
	theme.set_type_variation("SlotButton", "Button")
	_apply_button_styles(theme, "SlotButton", slot_norm, slot_hov, slot_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	var slot_act := make_stylebox(COLOR_SLOT_ACTIVE, COLOR_BORDER_GOLD, 2, RADIUS_SM, 6, 4)
	var slot_act_hov := make_stylebox(Color(0.16, 0.34, 0.66, 0.98), COLOR_BORDER_GOLD_HIGHLIGHT, 2, RADIUS_SM, 6, 4)
	theme.set_type_variation("SlotActiveButton", "Button")
	_apply_button_styles(theme, "SlotActiveButton", slot_act, slot_act_hov, slot_act, btn_disabled, btn_focus,
		COLOR_TEXT_GOLD, COLOR_TEXT_GOLD, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# IconButton (Compact HUD icon controls)
	var ico_norm := make_stylebox(COLOR_SLOT_NORMAL, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 6, 4)
	var ico_hov := make_stylebox(COLOR_BTN_HOVER, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 6, 4)
	var ico_pres := make_stylebox(COLOR_BTN_PRESSED, COLOR_BORDER_GOLD, 1, RADIUS_SM, 6, 4)
	theme.set_type_variation("IconButton", "Button")
	_apply_button_styles(theme, "IconButton", ico_norm, ico_hov, ico_pres, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, Color.WHITE, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)

	# --- OptionButton ---
	_apply_button_styles(theme, "OptionButton", btn_normal, btn_hover, btn_pressed, btn_disabled, btn_focus,
		COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "OptionButton", FONT_BODY)

	# --- CheckButton & CheckBox ---
	var chk_norm := make_stylebox(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, RADIUS_SM, 6, 4)
	var chk_hov := make_stylebox(Color(0.12, 0.18, 0.30, 0.45), COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 6, 4)
	for ctrl_type in ["CheckButton", "CheckBox"]:
		_apply_button_styles(theme, ctrl_type, chk_norm, chk_hov, chk_hov, chk_norm, btn_focus,
			COLOR_TEXT_PRIMARY, COLOR_TEXT_PRIMARY, COLOR_TEXT_GOLD, COLOR_TEXT_DISABLED)
		theme.set_font_size("font_size", ctrl_type, FONT_BODY)

	# --- LineEdit ---
	var le_norm := make_stylebox(Color(0.03, 0.05, 0.09, 0.92), COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 10, 6)
	var le_focus := make_stylebox(Color(0.04, 0.07, 0.12, 0.96), COLOR_BORDER_ACCENT, 2, RADIUS_SM, 10, 6)
	var le_ro := make_stylebox(COLOR_BTN_DISABLED, COLOR_BORDER_SUBTLE, 1, RADIUS_SM, 10, 6)
	theme.set_stylebox("normal", "LineEdit", le_norm)
	theme.set_stylebox("focus", "LineEdit", le_focus)
	theme.set_stylebox("read_only", "LineEdit", le_ro)
	theme.set_color("font_color", "LineEdit", COLOR_TEXT_PRIMARY)
	theme.set_color("font_placeholder_color", "LineEdit", COLOR_TEXT_MUTED)
	theme.set_color("caret_color", "LineEdit", COLOR_TEXT_GOLD)
	theme.set_color("selection_color", "LineEdit", Color(0.2, 0.45, 0.85, 0.45))

	# --- PopupMenu (used by OptionButton dropdowns) ---
	var pop_bg := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_ACCENT, 1, RADIUS_SM, 6, 6)
	var pop_hov := make_stylebox(COLOR_ACCENT_NORMAL, COLOR_BORDER_ACCENT, 0, 4, 8, 4)
	theme.set_stylebox("panel", "PopupMenu", pop_bg)
	theme.set_stylebox("hover", "PopupMenu", pop_hov)
	theme.set_color("font_color", "PopupMenu", COLOR_TEXT_PRIMARY)
	theme.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	theme.set_color("font_disabled_color", "PopupMenu", COLOR_TEXT_DISABLED)
	theme.set_font_size("font_size", "PopupMenu", FONT_BODY)

	# --- HSlider ---
	var slider_track := make_stylebox(Color(0.12, 0.18, 0.30, 0.9), COLOR_BORDER_SUBTLE, 1, 4, 0, 0)
	slider_track.content_margin_top = 4
	slider_track.content_margin_bottom = 4
	var slider_fill := make_stylebox(COLOR_ACCENT_HOVER, COLOR_BORDER_ACCENT, 0, 4, 0, 0)
	var slider_area := make_stylebox(COLOR_ACCENT_NORMAL, COLOR_BORDER_ACCENT, 0, 4, 0, 0)
	theme.set_stylebox("slider", "HSlider", slider_track)
	theme.set_stylebox("grabber_area", "HSlider", slider_area)
	theme.set_stylebox("grabber_area_highlight", "HSlider", slider_fill)

	# --- Separators ---
	var hsep := StyleBoxLine.new()
	hsep.color = Color(0.24, 0.38, 0.60, 0.45)
	hsep.thickness = 1
	theme.set_stylebox("separator", "HSeparator", hsep)

	var vsep := StyleBoxLine.new()
	vsep.color = Color(0.24, 0.38, 0.60, 0.45)
	vsep.thickness = 1
	vsep.vertical = true
	theme.set_stylebox("separator", "VSeparator", vsep)

	# --- ScrollBars ---
	var sb_track := make_stylebox(Color(0.03, 0.05, 0.09, 0.55), Color(0, 0, 0, 0), 0, 4)
	sb_track.content_margin_left = 4
	sb_track.content_margin_right = 4
	var sb_grab := make_stylebox(Color(0.22, 0.36, 0.58, 0.65), Color(0, 0, 0, 0), 0, 4)
	var sb_grab_hov := make_stylebox(Color(0.32, 0.54, 0.88, 0.85), Color(0, 0, 0, 0), 0, 4)
	for sb_type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", sb_type, sb_track)
		theme.set_stylebox("grabber", sb_type, sb_grab)
		theme.set_stylebox("grabber_highlight", sb_type, sb_grab_hov)
		theme.set_stylebox("grabber_pressed", sb_type, sb_grab_hov)

	# --- Tooltip ---
	var tip_panel := make_stylebox(COLOR_BG_DEEP, COLOR_BORDER_GOLD, 1, RADIUS_SM, 10, 6)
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
