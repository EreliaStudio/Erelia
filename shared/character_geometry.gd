extends RefCounted

const RADIUS := 0.26
const HEIGHT := 1.8
const CENTER := Vector3(0, HEIGHT * 0.5, 0)


static func capsule() -> CapsuleShape3D:
	var result := CapsuleShape3D.new()
	result.radius = RADIUS
	result.height = HEIGHT
	return result


static func mesh() -> CapsuleMesh:
	var result := CapsuleMesh.new()
	result.radius = RADIUS
	result.height = HEIGHT
	return result
