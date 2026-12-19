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
