extends SceneTree

const Config = preload("res://shared/runtime_config.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	var path := "user://runtime-config-test-" + Crypto.new().generate_random_bytes(8).hex_encode() + ".json"
	var data := {"account_url": "https://auth.example.test", "official_server": "wss://game.example.test:443",
		"oidc_issuer": "https://identity.example.test/realms/erelia", "oidc_client_id": "erelia-client", "oidc_callback_port": 53682}
	var success := JsonFile.write(path, data).is_empty()
	success = success and Config.initialize("client", PackedStringArray(["--config=" + path])).is_empty()
	success = success and Config.account_url() == "https://auth.example.test"
	data["account_url"] = "https://new.example.test:8443"
	success = success and JsonFile.write(path, data).is_empty()
	success = success and Config.initialize("client", PackedStringArray(["--config=" + path])).is_empty()
	success = success and Config.account_url() == "https://new.example.test:8443"
	for url in ["http://evil.example.test:8080", "https://", "https://good.test@evil.test", "https://example.test:65536", "https://example.test?x=1", "http://127.0.0.1:8080"]:
		data["account_url"] = url
		success = success and JsonFile.write(path, data).is_empty()
		success = success and Config.load_file(path, "client").has("error")
	data["development"] = true
	data["account_url"] = "http://127.0.0.1:8080"
	success = success and JsonFile.write(path, data).is_empty()
	success = success and not Config.load_file(path, "client").has("error")
	data["official_server"] = "ws://remote.example.test:8765"
	success = success and JsonFile.write(path, data).is_empty()
	success = success and Config.load_file(path, "client").has("error")
	success = success and not Config.valid_url("https://example.test:0", false, false)
	success = success and Config.valid_url("wss://[2001:db8::1]:443", false, true)
	success = success and not Config.valid_url("https://example.test/path", false, false)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	success = success and Config.load_file(path, "client").has("error")
	if not success:
		push_error("Runtime configuration contract failed.")
		quit(1)
		return
	print("RUNTIME_CONFIG_TEST_PASSED")
	quit()
