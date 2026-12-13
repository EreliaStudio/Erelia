extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")


static func vector3(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


static func vector2(value: Array) -> Vector2:
	return Vector2(value[0], value[1])


static func _coordinates(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for component in value:
		if not (component is float or component is int) or not is_finite(float(component)) or component < 0 or component > 1:
			return false
	return true


static func validate(data: Variant) -> String:
	if not data is Dictionary or (data.size() != 3 and data.size() != 4) or not JsonFile.valid_id(data.get("id")):
		return "Invalid Shape schema."
	if data.size() == 4 and not JsonFile.valid_reference(data.get("collision_shape"), "shapes"):
		return "Invalid collision shape reference."
	var slots: Variant = data.get("slots")
	var polygons: Variant = data.get("polygons")
	if not slots is Dictionary or slots.is_empty() or slots.size() > 32:
		return "Expected 1–32 named slots."
	for slot in slots:
		if not JsonFile.valid_id(slot):
			return "Invalid slot name."
	if not polygons is Array or polygons.is_empty() or polygons.size() > 128:
		return "Expected 1–128 polygons."
	for polygon in polygons:
		if not polygon is Dictionary or polygon.size() != 2 or not polygon.get("slot") in slots:
			return "Polygon references an unknown slot."
		var vertices: Variant = polygon.get("vertices")
		if not vertices is Array or vertices.size() < 3 or vertices.size() > 32:
			return "Expected 3–32 vertices per polygon."
		var points := PackedVector3Array()
		for vertex in vertices:
			if not vertex is Dictionary or vertex.size() != 2 or not _coordinates(vertex.get("position"), 3) or not _coordinates(vertex.get("uv"), 2):
				return "Position and UV must lie within the unit cell."
			points.append(vector3(vertex["position"]))
		var normal := (points[1] - points[0]).cross(points[2] - points[0])
		if normal.length_squared() < 0.00000001:
			return "Degenerate polygon."
		normal = normal.normalized()
		for i in range(points.size()):
			if absf(normal.dot(points[i] - points[0])) > 0.00001:
				return "Polygon is not planar."
			var edge := points[(i + 1) % points.size()] - points[i]
			for j in range(points.size()):
				if j == i or j == (i + 1) % points.size():
					continue
				if edge.cross(points[j] - points[i]).dot(normal) <= 0.00000001:
					return "Polygons must be strictly convex with consistent winding."
	return ""


static func load_file(path: String) -> Dictionary:
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var error := validate(result["data"])
	if error.is_empty() and result["data"]["id"] != path.get_file().get_basename():
		error = "Shape ID must match filename."
	return result if error.is_empty() else {"error": error}


# Resolve the independent collider asset directly, without recursive aliases.
# A shape without a reference uses its own polygons.
static func collision(root: String, data: Dictionary) -> Dictionary:
	if not data.has("collision_shape"):
		return {"data": data}
	var reference: String = data["collision_shape"]
	if reference == "shapes/" + str(data["id"]) + ".json":
		return {"error": "A shape cannot reference itself as collision geometry."}
	var loaded := load_file(root.path_join(reference))
	if loaded.has("error"):
		return loaded
	if loaded["data"].has("collision_shape"):
		return {"error": "A collision shape must reference direct geometry, not another collision shape."}
	return loaded
