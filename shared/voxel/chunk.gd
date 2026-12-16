extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const SIDE := 16
const CELL_COUNT := SIDE * SIDE * SIDE
const BYTE_COUNT := CELL_COUNT * 2
const MAX_VOXELS := 8191


static func catalog(root: String) -> Dictionary:
	var references: Array[String] = []
	var hashes: Dictionary = {}
	for folder in ["shapes", "voxels"]:
		var names := DirAccess.get_files_at(root.path_join(folder))
		names.sort()
		for file in names:
			if not file.ends_with(".json"):
				continue
			var reference: String = folder + "/" + file
			var digest := FileAccess.get_sha256(root.path_join(reference))
			if digest.is_empty():
				return {"error": "Cannot read " + reference}
			hashes[reference] = digest
			if folder == "voxels":
				references.append(reference)
	if references.is_empty() or references.size() > MAX_VOXELS:
		return {"error": "Invalid voxel catalog size."}
	var codes: Dictionary = {}
	for index in range(references.size()):
		codes[references[index]] = index * 8 + 1
	return {"references": references, "codes": codes, "revision": JSON.stringify(hashes, "", true).sha256_text()}


static func coordinate(position: Vector3) -> Vector3i:
	return Vector3i(floori(position.x / SIDE), floori(position.y / SIDE), floori(position.z / SIDE))


static func components(point: Vector3i) -> Array:
	return [point.x, point.y, point.z]


static func point(value: Array) -> Vector3i:
	return Vector3i(int(value[0]), int(value[1]), int(value[2]))


static func index(local: Vector3i) -> int:
	return local.x + SIDE * (local.z + SIDE * local.y)


static func empty() -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(BYTE_COUNT)
	return bytes


static func is_empty(bytes: PackedByteArray) -> bool:
	return bytes.size() == BYTE_COUNT and bytes.count(0) == BYTE_COUNT


static func encode(cells: Dictionary, codes: Dictionary) -> PackedByteArray:
	var bytes := empty()
	for position in cells:
		var cell: Dictionary = cells[position]
		if not codes.has(cell["voxel"]):
			return PackedByteArray()
		bytes.encode_u16(index(position) * 2, int(codes[cell["voxel"]]) + int(cell["orientation"]))
	return bytes


static func cell(bytes: PackedByteArray, local: Vector3i) -> int:
	return bytes.decode_u16(index(local) * 2)


static func wire(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_DEFLATE))


static func decode(value: String, count: int) -> PackedByteArray:
	if value.length() > 12000:
		return PackedByteArray()
	var compressed := Marshalls.base64_to_raw(value)
	if compressed.is_empty():
		return PackedByteArray()
	var bytes := compressed.decompress(BYTE_COUNT, FileAccess.COMPRESSION_DEFLATE)
	if bytes.size() != BYTE_COUNT:
		return PackedByteArray()
	for offset in range(0, BYTE_COUNT, 2):
		if bytes.decode_u16(offset) > count * 8:
			return PackedByteArray()
	return bytes
