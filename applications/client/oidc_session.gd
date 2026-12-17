extends RefCounted

const Config = preload("res://shared/runtime_config.gd")
const Accounts = preload("res://shared/account_api.gd")
const Remembered = preload("res://applications/client/remembered_session.gd")
const CALLBACK_TIMEOUT_MS := 300000

var access_token := ""
var _refresh_token := ""
var _expires_at := 0
var _cancelled := false
var _remember := false
var storage_warning := false


func active() -> bool:
	return not _refresh_token.is_empty()


func cancel() -> void:
	_cancelled = true


func sign_in(parent: Node, remember: bool = false) -> Dictionary:
	_clear()
	_remember = remember and Remembered.supported()
	storage_warning = false
	Remembered.forget()
	_cancelled = false
	var issuer := Config.oidc_issuer()
	if not Config.valid_issuer(issuer, Config.development()):
		return {"error": "invalid_oidc_configuration"}
	var listener := TCPServer.new()
	var port := Config.oidc_callback_port()
	if listener.listen(port, "127.0.0.1") != OK:
		return {"error": "login_callback_port_unavailable"}
	var redirect := "http://127.0.0.1:%d/callback" % port
	var state := Crypto.new().generate_random_bytes(32).hex_encode()
	var verifier := Crypto.new().generate_random_bytes(32).hex_encode()
	var challenge := Marshalls.raw_to_base64(verifier.sha256_buffer()).replace("+", "-").replace("/", "_").trim_suffix("=")
	var authorize := issuer + "/protocol/openid-connect/auth?" + _form({
		"response_type": "code", "client_id": Config.oidc_client_id(), "redirect_uri": redirect,
		"scope": "openid profile email offline_access" if _remember else "openid profile email", "state": state, "code_challenge": challenge,
		"code_challenge_method": "S256", "prompt": "login"})
	if OS.shell_open(authorize) != OK:
		listener.stop()
		return {"error": "cannot_open_login_browser"}
	var callback := await _await_callback(parent, listener, state, issuer)
	listener.stop()
	if callback.has("error"):
		return callback
	var result := await _token(parent, {"grant_type": "authorization_code", "client_id": Config.oidc_client_id(),
		"redirect_uri": redirect, "code_verifier": verifier, "code": callback["code"]})
	if not _accept_tokens(result):
		return {"error": str(result.get("error", "invalid_oidc_response"))}
	if _cancelled:
		await sign_out(parent)
		return {"error": "login_cancelled"}
	var identity := await Accounts.post(parent, "/identity", {}, access_token)
	if _cancelled:
		await sign_out(parent)
		return {"error": "login_cancelled"}
	if identity.has("error") or not identity.get("account_id") is String or not identity.get("name") is String:
		await sign_out(parent)
		return {"error": str(identity.get("error", "invalid_account_response"))}
	if _remember and not await Remembered.save(parent, _refresh_token):
		storage_warning = true
		Remembered.forget()
	return identity


func restore(parent: Node) -> Dictionary:
	_clear()
	storage_warning = false
	if not Config.valid_issuer(Config.oidc_issuer(), Config.development()):
		return {"error": "invalid_oidc_configuration"}
	var saved := await Remembered.load_token(parent)
	if saved.is_empty():
		return {"error": "no_saved_session"}
	_remember = true
	var result := await _token(parent, {"grant_type": "refresh_token", "client_id": Config.oidc_client_id(), "refresh_token": saved})
	if not _accept_tokens(result):
		# Keep encrypted credentials across temporary network failures.
		if result.get("error") != "identity_service_unavailable":
			Remembered.forget()
		_clear()
		return {"error": str(result.get("error", "invalid_oidc_response"))}
	# Persist the rotated refresh token before obtaining the gateway identity.
	if not await Remembered.save(parent, _refresh_token):
		storage_warning = true
		Remembered.forget()
	var identity := await Accounts.post(parent, "/identity", {}, access_token)
	if identity.has("error") or not identity.get("account_id") is String or not identity.get("name") is String:
		var code := str(identity.get("error", "invalid_account_response"))
		if code in ["invalid_session", "email_verification_required"]:
			await sign_out(parent)
		else:
			_clear()
		return {"error": code}
	return identity


func refresh(parent: Node) -> bool:
	if not active():
		return false
	if Time.get_ticks_msec() + 30000 < _expires_at:
		return true
	var result := await _token(parent, {"grant_type": "refresh_token", "client_id": Config.oidc_client_id(),
		"refresh_token": _refresh_token})
	if not _accept_tokens(result):
		if result.get("error") != "identity_service_unavailable":
			Remembered.forget()
		_clear()
		return false
	if _remember and not await Remembered.save(parent, _refresh_token):
		storage_warning = true
		Remembered.forget()
	return true


func sign_out(parent: Node) -> void:
	var refresh_token := _refresh_token
	var token := access_token
	Remembered.forget()
	_remember = false
	_clear()
	if not refresh_token.is_empty():
		await _post_form(parent, Config.oidc_issuer() + "/protocol/openid-connect/revoke",
			{"client_id": Config.oidc_client_id(), "token": refresh_token, "token_type_hint": "refresh_token"})
	if not token.is_empty():
		await _post_form(parent, Config.oidc_issuer() + "/protocol/openid-connect/revoke",
			{"client_id": Config.oidc_client_id(), "token": token, "token_type_hint": "access_token"})


func _clear() -> void:
	access_token = ""
	_refresh_token = ""
	_expires_at = 0


func _accept_tokens(data: Dictionary) -> bool:
	if data.has("error") or not data.get("access_token") is String or not data.get("refresh_token") is String:
		return false
	var expires: Variant = data.get("expires_in")
	if not (expires is int or expires is float) or expires <= 0 or expires > 86400:
		return false
	if data["access_token"].is_empty() or data["refresh_token"].is_empty():
		return false
	access_token = data["access_token"]
	_refresh_token = data["refresh_token"]
	_expires_at = Time.get_ticks_msec() + int(expires) * 1000
	return true


func _token(parent: Node, fields: Dictionary) -> Dictionary:
	return await _post_form(parent, Config.oidc_issuer() + "/protocol/openid-connect/token", fields)


func _post_form(parent: Node, url: String, fields: Dictionary) -> Dictionary:
	var request := HTTPRequest.new()
	request.timeout = 10.0
	request.max_redirects = 0
	request.body_size_limit = 65536
	parent.add_child(request)
	if request.request(url, PackedStringArray(["Content-Type: application/x-www-form-urlencoded"]),
		HTTPClient.METHOD_POST, _form(fields)) != OK:
		request.queue_free()
		return {"error": "identity_service_unavailable"}
	var completed: Array = await request.request_completed
	request.queue_free()
	if completed[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "identity_service_unavailable"}
	if completed[1] >= 500 or completed[1] == 429:
		return {"error": "identity_service_unavailable"}
	if completed[1] != 200:
		return {"error": "identity_request_rejected"}
	var parsed: Variant = JSON.parse_string(completed[3].get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


static func _form(fields: Dictionary) -> String:
	var pairs := PackedStringArray()
	for key in fields:
		pairs.append(str(key).uri_encode() + "=" + str(fields[key]).uri_encode())
	return "&".join(pairs)


static func parse_callback(request: String, state: String, issuer: String) -> Dictionary:
	var first := request.get_slice("\r\n", 0).split(" ")
	if first.size() != 3 or first[0] != "GET" or not first[1].begins_with("/callback?"):
		return {"error": "invalid_callback"}
	var fields: Dictionary = {}
	for pair in first[1].trim_prefix("/callback?").split("&"):
		var parts := pair.split("=", true, 1)
		if parts.size() != 2:
			return {"error": "invalid_callback"}
		var key := parts[0].uri_decode()
		if fields.has(key):
			return {"error": "invalid_callback"}
		fields[key] = parts[1].uri_decode()
	if fields.get("state") != state or fields.get("iss", issuer) != issuer:
		return {"error": "invalid_callback"}
	if fields.has("error"):
		return {"error": "login_cancelled"}
	var code: Variant = fields.get("code")
	if not code is String or code.is_empty() or code.length() > 2048:
		return {"error": "invalid_callback"}
	return {"code": code}


func _await_callback(parent: Node, listener: TCPServer, state: String, issuer: String) -> Dictionary:
	var deadline := Time.get_ticks_msec() + CALLBACK_TIMEOUT_MS
	while not _cancelled and Time.get_ticks_msec() < deadline:
		if listener.is_connection_available():
			var peer := listener.take_connection()
			var bytes := PackedByteArray()
			var read_deadline := Time.get_ticks_msec() + 2000
			while not _cancelled and Time.get_ticks_msec() < read_deadline and bytes.size() <= 8192:
				peer.poll()
				if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
					break
				var available := mini(peer.get_available_bytes(), 8193 - bytes.size())
				if available > 0:
					var read := peer.get_partial_data(available)
					if read[0] != OK:
						break
					bytes.append_array(read[1])
				if "\r\n\r\n" in bytes.get_string_from_utf8():
					break
				await parent.get_tree().process_frame
			var result := {"error": "invalid_callback"}
			if bytes.size() <= 8192 and "\r\n\r\n" in bytes.get_string_from_utf8():
				result = parse_callback(bytes.get_string_from_utf8(), state, issuer)
			var accepted: bool = result.get("error") != "invalid_callback"
			var body := "Return to Erelia to continue." if accepted else "Invalid login callback."
			var status := "200 OK" if accepted else "400 Bad Request"
			peer.put_data(("HTTP/1.1 " + status + "\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: " + str(body.to_utf8_buffer().size()) + "\r\n\r\n" + body).to_utf8_buffer())
			peer.disconnect_from_host()
			if accepted:
				return result
		await parent.get_tree().process_frame
	return {"error": "login_cancelled" if _cancelled else "login_timeout"}

static func login_error(code: String) -> String:
	match code:
		"invalid_session":
			return "Your identity session was rejected. Sign in again. If it persists, contact the account server administrator."
		"email_verification_required":
			return "Verify your email address using the confirmation message, then sign in again."
		"identity_configuration_error":
			return "The account service is missing required identity claims. Ask the administrator to update Keycloak."
		"identity_unavailable", "identity_service_unavailable", "account_service_unavailable":
			return "The authentication service is unavailable. Try again when it is running."
		"login_cancelled":
			return "Sign-in cancelled."
		_:
			return code.replace("_", " ").capitalize()
