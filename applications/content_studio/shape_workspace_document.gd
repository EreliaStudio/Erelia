extends RefCounted

const Shape = preload("res://shared/voxel/shape.gd")
const HISTORY_LIMIT := 64
const MAX_POLYGONS := 128
const EPSILON := 0.000001

var data: Dictionary = {}
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []


func load_data(value: Dictionary) -> void:
	data = value.duplicate(true)
	_undo.clear()
	_redo.clear()


func snapshot() -> Dictionary:
	return data.duplicate(true)


func apply(candidate: Dictionary) -> void:
	_undo.append(data.duplicate(true))
	if _undo.size() > HISTORY_LIMIT:
		_undo.pop_front()
	_redo.clear()
	data = candidate.duplicate(true)


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo() -> bool:
	if _undo.is_empty():
		return false
	_redo.append(data.duplicate(true))
	data = _undo.pop_back()
	return true


func redo() -> bool:
	if _redo.is_empty():
		return false
	_undo.append(data.duplicate(true))
	data = _redo.pop_back()
	return true


func polygon_count() -> int:
	return (data.get("polygons", []) as Array).size()


static func _position(vertex: Dictionary) -> Vector3:
	var value: Array = vertex["position"]
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


static func _uv(vertex: Dictionary) -> Vector2:
	var value: Array = vertex["uv"]
	return Vector2(float(value[0]), float(value[1]))


static func _points3(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


static func _points2(value: Vector2) -> Array:
	return [value.x, value.y]


static func _signed_area(points: Array) -> float:
	var area := 0.0
	for i in range(points.size()):
		var a: Vector2 = points[i]
		var b: Vector2 = points[(i + 1) % points.size()]
		area += a.x * b.y - b.x * a.y
	return area * 0.5


func face_frame(face_index: int) -> Dictionary:
	var polygons: Array = data.get("polygons", [])
	if face_index < 0 or face_index >= polygons.size():
		return {}
	var polygon: Dictionary = polygons[face_index]
	var vertices: Array = polygon.get("vertices", [])
	if vertices.size() < 3:
		return {}
	var p0 := _position(vertices[0])
	var p1 := _position(vertices[1])
	var normal := Vector3.ZERO
	var p2 := p1
	for i in range(2, vertices.size()):
		p2 = _position(vertices[i])
		normal = (p1 - p0).cross(p2 - p0)
		if normal.length_squared() > 0.0000000001:
			break
	if normal.length_squared() <= 0.0000000001:
		return {}
	normal = normal.normalized()
	var u := (p1 - p0).normalized()
	var v := normal.cross(u).normalized()
	var points: Array[Vector2] = []
	var uvs: Array[Vector2] = []
	for vertex in vertices:
		var point := _position(vertex)
		var delta := point - p0
		points.append(Vector2(delta.dot(u), delta.dot(v)))
		uvs.append(_uv(vertex))
	return {"origin": p0, "u": u, "v": v, "normal": normal, "points": points, "uvs": uvs, "polygon": polygon}


func face_point(frame: Dictionary, point: Vector2) -> Vector3:
	return (frame["origin"] as Vector3) + (frame["u"] as Vector3) * point.x + (frame["v"] as Vector3) * point.y


func face_uv(frame: Dictionary, point: Vector2) -> Vector2:
	var points: Array[Vector2] = frame["points"]
	var uvs: Array[Vector2] = frame["uvs"]
	if points.size() < 3:
		return Vector2.ZERO
	var a := points[0]
	var b := points[1]
	var c := points[2]
	var v0 := b - a
	var v1 := c - a
	var v2 := point - a
	var denom := v0.x * v1.y - v1.x * v0.y
	if absf(denom) < 0.0000000001:
		return uvs[0]
	var b1 := (v2.x * v1.y - v1.x * v2.y) / denom
	var b2 := (v0.x * v2.y - v2.x * v0.y) / denom
	var b0 := 1.0 - b1 - b2
	return uvs[0] * b0 + uvs[1] * b1 + uvs[2] * b2


func face_vertex(frame: Dictionary, point: Vector2, slot: String, custom_uv: Variant = null, offset: Vector3 = Vector3.ZERO) -> Dictionary:
	var position := face_point(frame, point) + offset
	var uv: Vector2 = custom_uv if custom_uv is Vector2 else face_uv(frame, point)
	return {"position": _points3(position), "uv": _points2(uv)}


func _inside_face(points: Array[Vector2], face: Array[Vector2]) -> bool:
	for point in points:
		if not Geometry2D.is_point_in_polygon(point, PackedVector2Array(face)):
			return false
	return true


func inset_for_face(face_index: int, preset: String) -> Dictionary:
	var frame := face_frame(face_index)
	if frame.is_empty():
		return {"error": "Select a valid planar face."}
	var face_points: Array[Vector2] = frame["points"]
	if preset != "rectangle" and preset != "triangle":
		return {"error": "Unsupported polygon preset."}
	var centroid := Vector2.ZERO
	var minimum := face_points[0]
	var maximum := face_points[0]
	for point in face_points:
		centroid += point
		minimum = Vector2(minf(minimum.x, point.x), minf(minimum.y, point.y))
		maximum = Vector2(maxf(maximum.x, point.x), maxf(maximum.y, point.y))
	centroid /= float(face_points.size())
	var width := maximum.x - minimum.x
	var height := maximum.y - minimum.y
	var scale := 0.5
	var points: Array[Vector2] = []
	for _attempt in range(14):
		points.clear()
		if preset == "triangle" and face_points.size() == 3:
			for point in face_points:
				points.append(centroid + (point - centroid) * scale)
		elif preset == "triangle":
			var half_w := width * scale * 0.5
			var half_h := height * scale * 0.5
			points.append(centroid + Vector2(-half_w, -half_h))
			points.append(centroid + Vector2(half_w, -half_h))
			points.append(centroid + Vector2(0.0, half_h))
		else:
			var half_w := width * scale * 0.5
			var half_h := height * scale * 0.5
			points.append(centroid + Vector2(-half_w, -half_h))
			points.append(centroid + Vector2(half_w, -half_h))
			points.append(centroid + Vector2(half_w, half_h))
			points.append(centroid + Vector2(-half_w, half_h))
		if _signed_area(points) < 0.0:
			points.reverse()
		if _inside_face(points, face_points):
			return {"points": points, "frame": frame, "slot": str(frame["polygon"]["slot"]), "face": face_index, "preset": preset}
		scale *= 0.85
	return {"error": "No " + preset + " preset fits inside the selected face."}


func _ring_slit(outer: Array[Vector2], inner: Array[Vector2]) -> PackedVector2Array:
	var outer_index := 0
	var inner_index := 0
	for i in range(1, outer.size()):
		if outer[i].x > outer[outer_index].x:
			outer_index = i
	for i in range(1, inner.size()):
		if inner[i].x > inner[inner_index].x:
			inner_index = i
	var slit := PackedVector2Array()
	for i in range(outer.size()):
		slit.append(outer[(outer_index + i) % outer.size()])
	slit.append(outer[outer_index])
	for i in range(inner.size()):
		slit.append(inner[(inner_index - i + inner.size()) % inner.size()])
	slit.append(inner[inner_index])
	return slit


func _within_unit_cube(point: Vector3) -> bool:
	return point.x >= -EPSILON and point.x <= 1.0 + EPSILON and point.y >= -EPSILON and point.y <= 1.0 + EPSILON and point.z >= -EPSILON and point.z <= 1.0 + EPSILON


func _clamp_unit(point: Vector3) -> Vector3:
	return Vector3(clampf(point.x, 0.0, 1.0), clampf(point.y, 0.0, 1.0), clampf(point.z, 0.0, 1.0))


func _make_polygon(slot: String, vertices: Array) -> Dictionary:
	return {"slot": slot, "vertices": vertices}


func extrude_candidate(face_index: int, preset: String, depth: float, add: bool) -> Dictionary:
	if not is_finite(depth) or depth <= 0.0001:
		return {"error": "Extrusion depth must be greater than zero."}
	var inset := inset_for_face(face_index, preset)
	if inset.has("error"):
		return inset
	var frame: Dictionary = inset["frame"]
	var points: Array[Vector2] = inset["points"]
	var face_points: Array[Vector2] = frame["points"]
	var original_slot := str(inset["slot"])
	var side_slot := "side" if (data.get("slots", {}) as Dictionary).has("side") else original_slot
	var normal: Vector3 = frame["normal"]
	var offset := normal * (depth if add else -depth)
	var polygons: Array = data.get("polygons", [])
	var result: Array = []
	for i in range(polygons.size()):
		if i != face_index:
			result.append((polygons[i] as Dictionary).duplicate(true))
	var slit := _ring_slit(face_points, points)
	var triangles := Geometry2D.triangulate_polygon(slit)
	if triangles.is_empty():
		return {"error": "Cannot split the selected face around the polygon."}
	for i in range(0, triangles.size(), 3):
		var a := slit[triangles[i]]
		var b := slit[triangles[i + 1]]
		var c := slit[triangles[i + 2]]
		if absf((b - a).cross(c - a)) < 0.000000001:
			continue
		var vertices: Array = [
			face_vertex(frame, a, original_slot),
			face_vertex(frame, b, original_slot),
			face_vertex(frame, c, original_slot),
		]
		result.append(_make_polygon(original_slot, vertices))
	var side_vertices: Array = []
	for i in range(points.size()):
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		var base_a := face_point(frame, a)
		var base_b := face_point(frame, b)
		var cap_a := base_a + offset
		var cap_b := base_b + offset
		if not _within_unit_cube(cap_a) or not _within_unit_cube(cap_b):
			return {"error": "Extrusion would leave the 1x1x1 bounding cube."}
		var vertices: Array = [
			{"position": _points3(_clamp_unit(base_a)), "uv": [0.0, 0.0]},
			{"position": _points3(_clamp_unit(base_b)), "uv": [1.0, 0.0]},
			{"position": _points3(_clamp_unit(cap_b)), "uv": [1.0, 1.0]},
			{"position": _points3(_clamp_unit(cap_a)), "uv": [0.0, 1.0]},
		]
		side_vertices.append(_make_polygon(side_slot, vertices))
	var cap_vertices: Array = []
	for point in points:
		var cap_point := face_point(frame, point) + offset
		if not _within_unit_cube(cap_point):
			return {"error": "Extrusion would leave the 1x1x1 bounding cube."}
		cap_vertices.append(face_vertex(frame, point, original_slot, face_uv(frame, point), offset))
	if cap_vertices.size() < 3:
		return {"error": "Extrusion produced no cap polygon."}
	# Keep the result inside the unit cube and within the polygon budget before
	# delegating schema/convexity checks to the shared shape validator.
	for polygon in result:
		for vertex in polygon["vertices"]:
			if not _within_unit_cube(_position(vertex)):
				return {"error": "Extrusion would leave the 1x1x1 bounding cube."}
	result.append_array(side_vertices)
	result.append(_make_polygon(original_slot, cap_vertices))
	if result.size() > MAX_POLYGONS:
		return {"error": "Shape would exceed 128 polygons."}
	var candidate := data.duplicate(true)
	candidate["polygons"] = result
	var validation := Shape.validate(candidate)
	if not validation.is_empty():
		return {"error": validation}
	return {"data": candidate}
