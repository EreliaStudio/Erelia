extends RefCounted

const BACKGROUND := Color("#141e2d")
const SURFACE := Color("#202b3a")
const BORDER := Color("#526072")
const TEXT := Color("#edf0f5")
const MUTED := Color("#aab4c1")
const ACCENT := Color("#365d88")
const ACTIVE := Color("#78c8ff")
const ACTIVE_DARK := Color("#24415f")
const PANEL_DEEP := Color("#0f1724")
const PANEL_RAISED := Color("#1a2636")
const DANGER := Color("#ff8f8f")


static func create_menu() -> Theme:
	var result := Theme.new()
	result.default_font_size = 16
	result.set_color("font_color", "Label", TEXT)
	result.set_color("font_color", "Button", TEXT)
	result.set_color("font_hover_color", "Button", Color.WHITE)
	result.set_color("font_pressed_color", "Button", Color.WHITE)
	result.set_color("font_focus_color", "Button", Color.WHITE)
	result.set_color("font_disabled_color", "Button", Color(0.62, 0.70, 0.80, 0.42))
	result.set_color("font_color", "CheckBox", TEXT)
	result.set_color("font_hover_color", "CheckBox", Color.WHITE)
	result.set_color("font_pressed_color", "CheckBox", TEXT)
	result.set_color("font_focus_color", "CheckBox", Color.WHITE)
	result.set_color("font_disabled_color", "CheckBox", MUTED.darkened(0.25))
	result.set_color("default_color", "RichTextLabel", TEXT)
	result.set_color("font_color", "LineEdit", TEXT)
	result.set_color("font_placeholder_color", "LineEdit", MUTED.darkened(0.15))
	result.set_color("caret_color", "LineEdit", ACTIVE)
	result.set_stylebox("panel", "PanelContainer", _surface_style(Color("#0e1c2e"), Color("#294966"), 16, 22, 1))
	result.set_stylebox("normal", "Button", _surface_style(Color("#14273c"), Color("#3a6488"), 10, 12, 1))
	result.set_stylebox("hover", "Button", _surface_style(Color("#1b3b58"), Color("#7fd8ff"), 10, 12, 1))
	result.set_stylebox("pressed", "Button", _surface_style(Color("#0f2a40"), Color("#7fd8ff"), 10, 12, 1))
	result.set_stylebox("disabled", "Button", _surface_style(Color("#0c1826"), Color("#20374d"), 10, 12, 1))
	var focus := _surface_style(Color.TRANSPARENT, ACTIVE, 10, 12, 2)
	focus.draw_center = false
	result.set_stylebox("focus", "Button", focus)
	result.set_stylebox("normal", "LineEdit", _surface_style(Color("#091522"), Color("#284765"), 9, 12, 1))
	result.set_stylebox("focus", "LineEdit", _surface_style(Color("#0b1a2b"), Color("#7fd8ff"), 9, 12, 1))
	result.set_stylebox("read_only", "LineEdit", _surface_style(Color("#0b1624"), Color("#20374d"), 9, 12, 1))
	result.set_stylebox("panel", "ItemList", _surface_style(Color("#0a1523"), Color("#284765"), 10, 8, 1))
	result.set_stylebox("focus", "ItemList", _surface_style(Color.TRANSPARENT, Color("#7fd8ff"), 10, 8, 1))
	result.set_stylebox("selected", "ItemList", _surface_style(Color("#1a4768"), Color("#69caff"), 8, 8, 1))
	result.set_stylebox("selected_focus", "ItemList", _surface_style(Color("#1d5278"), Color("#8ce0ff"), 8, 8, 1))
	result.set_stylebox("hovered", "ItemList", _surface_style(Color("#15324d"), Color("#3e759f"), 8, 8, 1))
	result.set_stylebox("scroll", "VScrollBar", _surface_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 0, 0))
	result.set_stylebox("grabber", "VScrollBar", _surface_style(Color("#2d587b"), Color(0, 0, 0, 0), 4, 0, 0))
	result.set_stylebox("grabber_highlight", "VScrollBar", _surface_style(Color("#4b8bb5"), Color(0, 0, 0, 0), 4, 0, 0))
	result.set_stylebox("grabber_pressed", "VScrollBar", _surface_style(Color("#7fd8ff"), Color(0, 0, 0, 0), 4, 0, 0))
	result.add_type("PrimaryButton")
	result.set_type_variation("PrimaryButton", "Button")
	result.set_color("font_color", "PrimaryButton", Color("#04121f"))
	result.set_color("font_hover_color", "PrimaryButton", Color("#04121f"))
	result.set_color("font_pressed_color", "PrimaryButton", Color("#04121f"))
	result.set_color("font_focus_color", "PrimaryButton", Color("#04121f"))
	result.set_color("font_disabled_color", "PrimaryButton", Color(0.16, 0.25, 0.33, 0.55))
	result.set_stylebox("normal", "PrimaryButton", _surface_style(Color("#42b8f2"), Color("#9be5ff"), 10, 12, 1))
	result.set_stylebox("hover", "PrimaryButton", _surface_style(Color("#70d2ff"), Color.WHITE, 10, 12, 1))
	result.set_stylebox("pressed", "PrimaryButton", _surface_style(Color("#2792cf"), Color("#b9efff"), 10, 12, 1))
	result.set_stylebox("disabled", "PrimaryButton", _surface_style(Color("#183448"), Color("#2b4d66"), 10, 12, 1))
	result.add_type("SecondaryButton")
	result.set_type_variation("SecondaryButton", "Button")
	result.set_stylebox("normal", "SecondaryButton", _surface_style(Color("#112439"), Color("#3b688c"), 10, 12, 1))
	result.set_stylebox("hover", "SecondaryButton", _surface_style(Color("#193a57"), Color("#8ce0ff"), 10, 12, 1))
	result.set_stylebox("pressed", "SecondaryButton", _surface_style(Color("#0d2c44"), Color("#8ce0ff"), 10, 12, 1))
	result.set_stylebox("disabled", "SecondaryButton", _surface_style(Color("#0c1826"), Color("#20374d"), 10, 12, 1))
	result.add_type("GhostButton")
	result.set_type_variation("GhostButton", "Button")
	result.set_color("font_color", "GhostButton", MUTED)
	result.set_color("font_hover_color", "GhostButton", Color.WHITE)
	result.set_color("font_pressed_color", "GhostButton", Color.WHITE)
	result.set_color("font_focus_color", "GhostButton", Color.WHITE)
	result.set_stylebox("normal", "GhostButton", _surface_style(Color.TRANSPARENT, Color.TRANSPARENT, 10, 12, 0))
	result.set_stylebox("hover", "GhostButton", _surface_style(Color(0.50, 0.78, 1.0, 0.09), Color(0.50, 0.78, 1.0, 0.20), 10, 12, 1))
	result.set_stylebox("pressed", "GhostButton", _surface_style(Color(0.50, 0.78, 1.0, 0.14), Color(0.50, 0.78, 1.0, 0.20), 10, 12, 1))
	result.set_stylebox("disabled", "GhostButton", _surface_style(Color.TRANSPARENT, Color.TRANSPARENT, 10, 12, 0))
	result.add_type("DangerButton")
	result.set_type_variation("DangerButton", "Button")
	result.set_color("font_color", "DangerButton", Color("#ffd7db"))
	result.set_color("font_hover_color", "DangerButton", Color.WHITE)
	result.set_color("font_pressed_color", "DangerButton", Color.WHITE)
	result.set_stylebox("normal", "DangerButton", _surface_style(Color("#3a1c25"), Color("#8a4654"), 10, 12, 1))
	result.set_stylebox("hover", "DangerButton", _surface_style(Color("#5a2431"), DANGER, 10, 12, 1))
	result.set_stylebox("pressed", "DangerButton", _surface_style(Color("#7a2d3c"), DANGER, 10, 12, 1))
	result.set_stylebox("disabled", "DangerButton", _surface_style(Color("#1a1318"), Color("#402832"), 10, 12, 1))
	return result


static func create_studio() -> Theme:
	var result := create()
	result.set_color("font_color", "Label", TEXT)
	result.set_color("font_color", "Button", TEXT)
	result.set_color("font_hover_color", "Button", Color.WHITE)
	result.set_color("font_pressed_color", "Button", PANEL_DEEP)
	result.set_color("font_focus_color", "Button", Color.WHITE)
	result.set_color("font_disabled_color", "Button", MUTED.darkened(0.35))
	result.set_stylebox("panel", "PanelContainer", _surface(PANEL_RAISED, BORDER))
	result.set_stylebox("normal", "Button", _surface(SURFACE, BORDER))
	result.set_stylebox("hover", "Button", _surface(ACTIVE_DARK, ACTIVE))
	result.set_stylebox("pressed", "Button", _surface(ACTIVE, ACTIVE))
	result.set_stylebox("disabled", "Button", _surface(PANEL_DEEP, BORDER.darkened(0.35)))
	var focus := _surface(Color.TRANSPARENT, ACTIVE)
	focus.draw_center = false
	result.set_stylebox("focus", "Button", focus)
	result.add_type("PrimaryButton")
	result.set_type_variation("PrimaryButton", "Button")
	result.set_stylebox("normal", "PrimaryButton", _surface(ACTIVE.darkened(0.25), ACTIVE))
	result.set_stylebox("hover", "PrimaryButton", _surface(ACTIVE, Color.WHITE))
	result.set_stylebox("pressed", "PrimaryButton", _surface(ACTIVE.darkened(0.4), ACTIVE))
	result.add_type("DangerButton")
	result.set_type_variation("DangerButton", "Button")
	result.set_stylebox("normal", "DangerButton", _surface(Color("#3a2028"), Color("#8a4654")))
	result.set_stylebox("hover", "DangerButton", _surface(Color("#5b2632"), DANGER))
	result.set_stylebox("pressed", "DangerButton", _surface(Color("#7a2d3c"), DANGER))
	return result


static func create() -> Theme:
	var result := Theme.new()
	result.default_font_size = 16
	result.set_color("font_color", "Label", TEXT)
	result.set_color("font_color", "Button", TEXT)
	result.set_color("font_hover_color", "Button", TEXT)
	result.set_color("font_pressed_color", "Button", TEXT)
	result.set_color("font_focus_color", "Button", TEXT)
	result.set_color("font_disabled_color", "Button", MUTED.darkened(0.25))
	result.set_stylebox("panel", "PanelContainer", _surface(BACKGROUND, BORDER))
	result.set_stylebox("normal", "Button", _surface(SURFACE, BORDER))
	result.set_stylebox("hover", "Button", _surface(ACCENT, BORDER.lightened(0.3)))
	result.set_stylebox("pressed", "Button", _surface(ACCENT.darkened(0.2), BORDER))
	result.set_stylebox("disabled", "Button", _surface(BACKGROUND.lightened(0.05), BORDER.darkened(0.3)))
	var focus := _surface(Color.TRANSPARENT, Color("#87aed7"))
	focus.draw_center = false
	result.set_stylebox("focus", "Button", focus)
	result.add_type("PrimaryButton")
	result.set_type_variation("PrimaryButton", "Button")
	result.set_stylebox("normal", "PrimaryButton", _surface(ACCENT, BORDER.lightened(0.2)))
	return result


static func _surface(fill: Color, outline: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = outline
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


static func _surface_style(fill: Color, outline: Color, radius: int, margin: int, border: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = outline
	style.set_border_width_all(border)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(margin)
	style.content_margin_right = float(margin)
	style.content_margin_top = float(maxi(4, margin - 4))
	style.content_margin_bottom = float(maxi(4, margin - 4))
	return style
