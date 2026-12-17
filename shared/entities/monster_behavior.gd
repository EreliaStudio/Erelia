extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const LIMITS := {
	"vision_distance": [1.0, 32.0], "vision_angle": [10.0, 360.0],
	"loss_seconds": [0.2, 10.0], "search_seconds": [0.2, 30.0],
	"leash_radius": [2.0, 48.0], "engagement_distance": [0.65, 4.0],
	"alert_seconds": [0.0, 3.0]
}


static func defaults() -> Dictionary:
	return {"vision_distance": 12.0, "vision_angle": 120.0, "loss_seconds": 1.0,
		"search_seconds": 4.0, "leash_radius": 20.0, "engagement_distance": 1.4,
		"alert_seconds": 0.2, "patrol_offsets": [[0, 0, 2], [2, 0, 2]]}


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.size() != LIMITS.size() + 1:
		return "Invalid monster behavior fields."
	for key in LIMITS:
		var value: Variant = data.get(key)
		if not (value is float or value is int) or not is_finite(float(value)) or value < LIMITS[key][0] or value > LIMITS[key][1]:
			return "Invalid behavior parameter: " + key
	var points: Variant = data.get("patrol_offsets")
	if not points is Array or points.size() > 8:
		return "Expected at most eight patrol offsets."
	for point in points:
		if not point is Array or point.size() != 3:
			return "Expected XYZ patrol offset."
		for axis in point:
			if not (axis is float or axis is int) or not is_finite(float(axis)) or absf(float(axis)) > 48:
				return "Invalid patrol offset."
		if Vector3(float(point[0]), float(point[1]), float(point[2])).length() > float(data.leash_radius):
			return "Patrol offset exceeds leash."
	return ""


static func load_config(root: String, reference: String = "behaviors/monster.json") -> Dictionary:
	if not JsonFile.valid_reference(reference, "behaviors"):
		return {"error": "Invalid monster behavior reference."}
	var path := root.path_join(reference)
	if reference == "behaviors/monster.json" and not FileAccess.file_exists(path):
		return defaults()
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var error := validate(result.data)
	return result.data if error.is_empty() else {"error": error}
