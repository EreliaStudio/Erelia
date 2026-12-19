extends Control

signal drag_started
signal uv_changed(vertex_index: int, uv: Vector2)
signal drag_finished(vertex_index: int)

var _vertices: Array = []
var _drag_index := -1


func _ready() -> void:
	custom_minimum_size = Vector2(210, 210)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	resized.connect(queue_redraw)


func set_vertices(vertices: Array) -> void:
	_vertices = vertices.duplicate(true)
	_drag_index = -1
	queue_redraw()


func vertex_count() -> int:
	return _vertices.size()


func _square() -> Rect2:
	var side := maxf(40.0, minf(size.x, size.y) - 16.0)
	return Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))


func _point_for(uv: Vector2) -> Vector2:
	var area := _square()
	return Vector2(area.position.x + uv.x * area.size.x, area.position.y + (1.0 - uv.y) * area.size.y)


func _uv_for(point: Vector2) -> Vector2:
	var area := _square()
	return Vector2(clampf((point.x - area.position.x) / maxf(1.0, area.size.x), 0.0, 1.0),
		clampf(1.0 - (point.y - area.position.y) / maxf(1.0, area.size.y), 0.0, 1.0))


func _draw() -> void:
	var area := _square()
	var cell := area.size / 8.0
	for y in range(8):
		for x in range(8):
			var color := Color("#3b4759") if (x + y) % 2 == 0 else Color("#273241")
			draw_rect(Rect2(area.position + Vector2(x, y) * cell, cell), color)
	draw_rect(area, Color("#78c8ff"), false, 2.0)
	if _vertices.size() < 3:
		return
	var points := PackedVector2Array()
	for vertex in _vertices:
		var uv: Array = vertex["uv"]
		points.append(_point_for(Vector2(float(uv[0]), float(uv[1]))))
	for i in range(points.size()):
		draw_line(points[i], points[(i + 1) % points.size()], Color("#ffd166"), 2.0)
	var font := ThemeDB.fallback_font
	for i in range(points.size()):
		var point := points[i]
		draw_circle(point, 9.0, Color("#111820"))
		draw_circle(point, 6.5, Color("#78c8ff") if i == _drag_index else Color("#ffd166"))
		if font != null:
			draw_string(font, point + Vector2(10, -10), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)


func _nearest(point: Vector2) -> int:
	var best := -1
	var best_distance := 16.0
	for i in range(_vertices.size()):
		var uv: Array = _vertices[i]["uv"]
		var handle := _point_for(Vector2(float(uv[0]), float(uv[1])))
		var distance := handle.distance_to(point)
		if distance <= best_distance:
			best_distance = distance
			best = i
	return best


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				var index := _nearest(button.position)
				if index >= 0:
					_drag_index = index
					grab_focus()
					drag_started.emit()
					queue_redraw()
					accept_event()
			elif _drag_index >= 0:
				var finished := _drag_index
				_drag_index = -1
				queue_redraw()
				drag_finished.emit(finished)
				accept_event()
		return
	if event is InputEventMouseMotion and _drag_index >= 0:
		var motion := event as InputEventMouseMotion
		var uv := _uv_for(motion.position)
		var uv_value: Array = _vertices[_drag_index]["uv"]
		uv_value[0] = uv.x
		uv_value[1] = uv.y
		_vertices[_drag_index]["uv"] = uv_value
		queue_redraw()
		uv_changed.emit(_drag_index, uv)
		accept_event()
