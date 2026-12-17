extends RefCounted

static func text(initial: String = "") -> Dictionary:
	return {"type": "string", "default": initial}

static func integer(initial: int, low: int, high: int) -> Dictionary:
	return {"type": "int", "default": initial, "min": low, "max": high}

static func real(initial: float, low: float, high: float) -> Dictionary:
	return {"type": "float", "default": initial, "min": low, "max": high}

static func toggle(initial: bool) -> Dictionary:
	return {"type": "bool", "default": initial}

static func ref(folders: Array, initial: String = "") -> Dictionary:
	return {"type": "ref", "folders": folders, "default": initial}

static func choices(values: Array, initial: Variant) -> Dictionary:
	return {"type": "enum", "choices": values, "default": initial}

static func array(item: Dictionary, initial: Array = [], maximum: int = 64) -> Dictionary:
	return {"type": "array", "item": item, "default": initial, "max": maximum}

static func map(item: Dictionary, initial: Dictionary = {}, hint: String = "New ID") -> Dictionary:
	return {"type": "map", "item": item, "default": initial, "hint": hint}

static func object(fields: Dictionary, initial: Dictionary = {}) -> Dictionary:
	return {"type": "object", "fields": fields, "default": initial}

static func tuple(items: Array, initial: Array, labels: Array) -> Dictionary:
	return {"type": "tuple", "items": items, "labels": labels, "default": initial}

static func optional(spec: Dictionary) -> Dictionary:
	var result := spec.duplicate(true)
	result.optional = true
	return result
