extends RefCounted

const VERSION := 1
const MAX_PACKET_BYTES := 4096
const MAX_SERVER_PACKET_BYTES := 16384
const MAX_TEXT_LENGTH := 512
const MAX_ID_LENGTH := 64


static func request(id: String, method: String, params: Dictionary) -> Dictionary:
	return {"v": VERSION, "type": "request", "id": id, "method": method, "params": params}


static func response(id: String, result: Dictionary) -> Dictionary:
	return {"v": VERSION, "type": "response", "id": id, "ok": true, "result": result}


static func failure(id: String, code: String, message: String) -> Dictionary:
	return {"v": VERSION, "type": "response", "id": id, "ok": false,
		"error": {"code": code, "message": message}}


static func make_notification(event: String, data: Dictionary) -> Dictionary:
	return {"v": VERSION, "type": "notification", "event": event, "data": data}


static func decode(packet: PackedByteArray, limit: int = MAX_PACKET_BYTES) -> Dictionary:
	if packet.size() > limit:
		return {}
	var json := JSON.new()
	if json.parse(packet.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {}
	return json.data


static func request_id(message: Dictionary) -> String:
	var id: Variant = message.get("id")
	if id is String and not id.is_empty() and id.length() <= MAX_ID_LENGTH:
		return id
	return ""


static func valid_request(message: Dictionary) -> bool:
	return (
		message.size() == 5
		and message.get("v") == VERSION
		and message.get("type") == "request"
		and not request_id(message).is_empty()
		and message.get("method") is String
		and message.get("params") is Dictionary
	)


static func valid_text(value: Variant) -> bool:
	if not value is String:
		return false
	if value.strip_edges().is_empty() or value.length() > MAX_TEXT_LENGTH:
		return false
	for character in value:
		if character.unicode_at(0) < 32 or character.unicode_at(0) == 127:
			return false
	return true
