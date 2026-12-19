extends Control

const TOP := Color("#06101d")
const BOTTOM := Color("#0b1d30")
const GRID := Color(0.42, 0.72, 0.95, 0.055)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	queue_redraw()


func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var bands := 64
	for index in range(bands):
		var t := float(index) / float(bands - 1)
		draw_rect(
			Rect2(0.0, size.y * float(index) / float(bands), size.x, size.y / float(bands) + 1.0),
			TOP.lerp(BOTTOM, t)
		)
	_glow(Vector2(size.x * 0.80, size.y * 0.16), minf(size.x, size.y) * 0.72, Color("#1b7fae"), 0.20)
	_glow(Vector2(size.x * 0.05, size.y * 0.94), minf(size.x, size.y) * 0.55, Color("#0d6775"), 0.12)
	_glow(Vector2(size.x * 0.55, size.y * 0.52), minf(size.x, size.y) * 0.80, Color("#123f68"), 0.08)
	var step := 64.0
	var x := step
	while x < size.x:
		draw_line(Vector2(x, 0.0), Vector2(x, size.y), GRID, 1.0)
		x += step
	var y := step
	while y < size.y:
		draw_line(Vector2(0.0, y), Vector2(size.x, y), GRID, 1.0)
		y += step
	draw_line(Vector2(0.0, size.y - 1.0), Vector2(size.x, size.y - 1.0), Color(0.45, 0.82, 1.0, 0.10), 1.0)


func _glow(center: Vector2, radius: float, color: Color, alpha: float) -> void:
	var rings := 28
	for index in range(rings):
		var t := float(index) / float(rings)
		var ring_radius := radius * (1.0 - t)
		draw_circle(center, ring_radius, Color(color.r, color.g, color.b, alpha * (1.0 - t) * 0.16))
