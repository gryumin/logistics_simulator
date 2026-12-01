class_name UITheme
extends RefCounted

## Centralized dark-cartographic UI Theme and reusable styled panel/badge builders.

const BG_DARK := Color("#0B1120")
const BG_PANEL := Color("#111827EB")
const BG_CARD := Color("#1E293BE0")
const BG_INPUT := Color("#0F172A")
const BORDER_SUBTLE := Color("#334155")
const BORDER_ACCENT := Color("#38BDF8")
const TEXT_PRIMARY := Color("#F1F5F9")
const TEXT_MUTED := Color("#94A3B8")
const ACCENT_BLUE := Color("#0EA5E9")
const ACCENT_TEAL := Color("#14B8A6")
const ACCENT_AMBER := Color("#F59E0B")
const ACCENT_RED := Color("#EF4444")


static func build_theme() -> Theme:
	var theme := Theme.new()

	# Base font colors
	theme.set_color("font_color", "Label", TEXT_PRIMARY)
	theme.set_color("default_color", "RichTextLabel", TEXT_PRIMARY)
	theme.set_color("font_color", "CheckBox", TEXT_PRIMARY)

	# PanelContainer
	theme.set_stylebox("panel", "PanelContainer", make_box(BG_PANEL, BORDER_SUBTLE, 8, 1, 10))

	# Buttons
	var btn_normal := make_box(Color("#1E293B"), BORDER_SUBTLE, 6, 1, 8, 5)
	var btn_hover := make_box(Color("#273549"), Color("#64748B"), 6, 1, 8, 5)
	var btn_pressed := make_box(Color("#0284C7"), ACCENT_BLUE, 6, 1, 8, 5)
	var btn_disabled := make_box(Color("#161F30"), Color("#1E293B"), 6, 1, 8, 5)

	theme.set_stylebox("normal", "Button", btn_normal)
	theme.set_stylebox("hover", "Button", btn_hover)
	theme.set_stylebox("pressed", "Button", btn_pressed)
	theme.set_stylebox("focus", "Button", btn_hover)
	theme.set_stylebox("disabled", "Button", btn_disabled)
	theme.set_color("font_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", Color.WHITE)
	theme.set_color("font_disabled_color", "Button", Color("#64748B"))

	# CheckBox (subtle dark row instead of full-width blue fill when checked)
	var chk_idle := make_box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 0, 4, 3)
	var chk_hover := make_box(Color("#1E293B88"), BORDER_SUBTLE, 4, 1, 4, 3)
	theme.set_stylebox("normal", "CheckBox", chk_idle)
	theme.set_stylebox("pressed", "CheckBox", chk_idle)
	theme.set_stylebox("hover", "CheckBox", chk_hover)
	theme.set_stylebox("hover_pressed", "CheckBox", chk_hover)
	theme.set_stylebox("focus", "CheckBox", chk_idle)
	theme.set_color("font_pressed_color", "CheckBox", TEXT_PRIMARY)
	theme.set_color("font_hover_pressed_color", "CheckBox", Color.WHITE)

	# OptionButton & LineEdit
	theme.set_stylebox("normal", "OptionButton", btn_normal)
	theme.set_stylebox("hover", "OptionButton", btn_hover)
	theme.set_stylebox("pressed", "OptionButton", btn_pressed)
	theme.set_stylebox("normal", "LineEdit", make_box(BG_INPUT, BORDER_SUBTLE, 5, 1, 8, 4))
	theme.set_stylebox("focus", "LineEdit", make_box(BG_INPUT, BORDER_ACCENT, 5, 1, 8, 4))

	# TabContainer
	theme.set_stylebox("panel", "TabContainer", make_box(Color("#0F172A66"), BORDER_SUBTLE, 6, 1, 8))
	theme.set_stylebox("tab_selected", "TabContainer", make_box(Color("#1E293B"), BORDER_ACCENT, 5, 1, 10, 5))
	theme.set_stylebox("tab_unselected", "TabContainer", make_box(Color("#0F172A"), BORDER_SUBTLE, 5, 1, 10, 5))
	theme.set_stylebox("tab_hovered", "TabContainer", make_box(Color("#1A2438"), Color("#64748B"), 5, 1, 10, 5))
	theme.set_color("font_selected_color", "TabContainer", Color.WHITE)
	theme.set_color("font_unselected_color", "TabContainer", TEXT_MUTED)

	# ProgressBar
	theme.set_stylebox("background", "ProgressBar", make_box(Color("#0F172A"), BORDER_SUBTLE, 4, 1, 0, 0))
	theme.set_stylebox("fill", "ProgressBar", make_box(ACCENT_TEAL, ACCENT_TEAL, 4, 0, 0, 0))

	# PopupMenu
	theme.set_stylebox("panel", "PopupMenu", make_box(Color("#111827FA"), BORDER_SUBTLE, 6, 1, 6, 6))
	theme.set_stylebox("hover", "PopupMenu", make_box(Color("#1E3A5F"), Color("#1E3A5F"), 4, 0, 6, 4))

	return theme


static func make_box(
	bg: Color,
	border: Color,
	radius: int = 6,
	border_w: int = 1,
	pad_x: int = 8,
	pad_y: int = -1
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	var py := pad_x if pad_y < 0 else pad_y
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = py
	sb.content_margin_bottom = py
	return sb


static func style_primary_button(btn: Button, bg: Color = Color("#0284C7")) -> void:
	btn.add_theme_stylebox_override("normal", make_box(bg, bg.lightened(0.18), 6, 1, 12, 7))
	btn.add_theme_stylebox_override("hover", make_box(bg.lightened(0.12), bg.lightened(0.30), 6, 1, 12, 7))
	btn.add_theme_stylebox_override("pressed", make_box(bg.darkened(0.15), bg, 6, 1, 12, 7))


static func make_panel(bg: Color = BG_PANEL, radius: int = 8, pad: int = 10) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_STOP
	pc.add_theme_stylebox_override("panel", make_box(bg, BORDER_SUBTLE, radius, 1, pad, pad))
	return pc


static func make_card() -> PanelContainer:
	return make_panel(BG_CARD, 6, 8)
