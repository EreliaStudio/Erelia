extends RefCounted

# Value-only profile. Callers use a stable identifier and do not mutate a
# registered profile; the motion probe receives the same dimensions/limits.
const Body = preload("res://shared/character_geometry.gd")

var radius: float
var height: float
var step_height: float
var floor_normal: float

func _init(r: float = Body.RADIUS, h: float = Body.HEIGHT, step: float = 1.0, slope: float = 0.6427876) -> void:
	radius = r
	height = h
	step_height = step
	floor_normal = slope

func valid() -> bool:
	return is_finite(radius) and radius >= 0.1 and radius <= 0.75 and is_finite(height) and height >= 2.0 * radius and height <= 3.0 and is_finite(step_height) and step_height >= 0.0 and step_height <= 1.0 and is_finite(floor_normal) and floor_normal >= 0.6427876 and floor_normal <= 1.0

func key() -> String:
	return "%s/%s/%s/%s" % [radius, height, step_height, floor_normal]
