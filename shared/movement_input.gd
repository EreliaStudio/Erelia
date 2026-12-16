extends RefCounted

const TICK := 1.0 / 60.0
const MAX_SEQUENCE := 2147483647
const MAX_PENDING := 32
const MAX_SERVER_QUEUE := 16


static func integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value)) and value >= minimum and value <= maximum


static func valid(params: Dictionary) -> bool:
	if params.size() not in [3, 5] or not params.get("jump") is bool:
		return false
	for key in ["x", "z"]:
		var value: Variant = params.get(key)
		if not (value is int or value is float) or not is_finite(float(value)) or absf(float(value)) > 1.0:
			return false
	if params.size() == 3:
		return true
	var epoch: Variant = params.get("epoch")
	return epoch is String and epoch.length() == 32 and integer(params.get("sequence"), 1, MAX_SEQUENCE)


static func direction(params: Dictionary) -> Vector2:
	return Vector2(params["x"], params["z"]).limit_length(1.0)
