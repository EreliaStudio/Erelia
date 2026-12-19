extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")

static var _data: Dictionary = {}


static func default_path(role: String) -> String:
	if OS.has_feature("editor"):
		return "res://config/" + role + ".json"
	return OS.get_executable_path().get_base_dir().path_join("config.json")


static func load_file(path: String, role: String) -> Dictionary:
	var result := JsonFile.read(path, 16384)
	if result.has("error"):
		return result
	var data: Variant = result["data"]
	if not data is Dictionary:
		return {"error": "Expected a configuration object."}
	if not data.get("development", false) is bool:
		return {"error": "Invalid development flag."}
	var development: bool = data.get("development", false)
	if not valid_url(data.get("account_url"), development, false):
		return {"error": "Invalid account_url: HTTPS required except for explicit loopback development."}
	if role == "client":
		if not valid_url(data.get("official_server"), development, true):
			return {"error": "Invalid official_server endpoint."}
		if data.has("oidc_issuer") and not valid_issuer(data.get("oidc_issuer"), development):
			return {"error": "Invalid OIDC issuer realm URL."}
		if data.has("oidc_client_id"):
			var client_id: Variant = data.get("oidc_client_id")
			if not client_id is String or client_id.is_empty() or client_id.length() > 128:
				return {"error": "Invalid OIDC client identifier."}
		if data.has("oidc_callback_port"):
			var callback: Variant = data.get("oidc_callback_port")
			if not (callback is int or callback is float) or callback != int(callback) or callback < 1024 or callback > 65535:
				return {"error": "Invalid OIDC callback port."}
	elif role == "server":
		var port: Variant = data.get("port")
		if not (port is int or port is float) or port != int(port) or port < 1 or port > 65535:
			return {"error": "Invalid server port."}
		if data.get("bind") != "127.0.0.1":
			return {"error": "Use a loopback listener behind a secure proxy."}
	else:
		return {"error": "Unknown application role."}
	return {"data": data}


static func valid_url(value: Variant, development: bool, game: bool) -> bool:
	if not value is String or value.length() > 2048:
		return false
	var pattern := RegEx.new()
	var scheme := "(wss|ws)" if game else "(https|http)"
	pattern.compile("^" + scheme + "://([A-Za-z0-9.-]+|\\[[0-9A-Fa-f:]+\\])(?::([0-9]{1,5}))?(/)?$")
	var found := pattern.search(value)
	if found == null:
		return false
	var host := found.get_string(2)
	if host.begins_with("["):
		if not host.substr(1, host.length() - 2).is_valid_ip_address():
			return false
	else:
		if host.begins_with(".") or host.ends_with(".") or ".." in host:
			return false
	var port := found.get_string(3)
	if not port.is_empty() and (port.to_int() < 1 or port.to_int() > 65535):
		return false
	if found.get_string(1) in ["http", "ws"]:
		return development and host == "127.0.0.1" and not port.is_empty()
	return true


static func initialize(role: String, args: PackedStringArray) -> String:
	_data.clear()
	var path := default_path(role)
	for arg in args:
		if arg.begins_with("--config="):
			path = arg.trim_prefix("--config=")
	var result := load_file(path, role)
	if result.has("error"):
		return str(result["error"])
	_data = result["data"]
	# Existing source-only test harnesses may select an ephemeral authority.
	if OS.has_feature("editor") and _data.get("development", false) and not args.has("--offline-local"):
		var override := OS.get_environment("ERELIA_ACCOUNT_URL")
		if not override.is_empty():
			if not valid_url(override, true, false):
				_data.clear()
				return "Invalid development account endpoint."
			_data["account_url"] = override
	return ""


static func account_url() -> String:
	if not _data.is_empty():
		return str(_data["account_url"]).trim_suffix("/")
	# Direct source test scripts do not pass through bootstrap.
	if OS.has_feature("editor"):
		var url := OS.get_environment("ERELIA_ACCOUNT_URL")
		if valid_url(url, true, false):
			return url.trim_suffix("/")
	return ""


static func official_server() -> String:
	return str(_data.get("official_server", ""))


static func development() -> bool:
	return bool(_data.get("development", OS.has_feature("editor")))


static func server_port() -> int:
	return int(_data.get("port", 8765))


static func server_bind() -> String:
	return str(_data.get("bind", "127.0.0.1"))

static func valid_issuer(value: Variant, development: bool) -> bool:
	if not value is String:
		return false
	var parts: PackedStringArray = value.split("/realms/", true)
	if parts.size() != 2 or not valid_url(parts[0], development, false):
		return false
	var realm := RegEx.new()
	realm.compile("^[a-zA-Z0-9._-]{1,128}$")
	return realm.search(parts[1]) != null


static func oidc_issuer() -> String:
	return str(_data.get("oidc_issuer", ""))


static func oidc_client_id() -> String:
	return str(_data.get("oidc_client_id", ""))


static func oidc_callback_port() -> int:
	return int(_data.get("oidc_callback_port", 53682))
