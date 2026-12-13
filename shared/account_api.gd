extends RefCounted


static func account_url() -> String:
	var url := OS.get_environment("ERELIA_ACCOUNT_URL").strip_edges().trim_suffix("/")
	if url.is_empty():
		url = "http://127.0.0.1:8080"
	return url


static func post(parent: Node, path: String, data: Dictionary, bearer: String = "") -> Dictionary:
	var url := account_url()
	# Never send credentials over plaintext except to the local development authority.
	if not (url.begins_with("https://") or url.begins_with("http://127.0.0.1:")) or "@" in url:
		return {"error": "secure_account_endpoint_required"}
	var request := HTTPRequest.new()
	request.timeout = 8.0
	request.body_size_limit = 65536
	request.max_redirects = 0
	parent.add_child(request)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if not bearer.is_empty():
		headers.append("Authorization: Bearer " + bearer)
	var error := request.request(url + path, headers, HTTPClient.METHOD_POST, JSON.stringify(data))
	if error != OK:
		request.queue_free()
		return {"error": "account_service_unavailable"}
	var completed: Array = await request.request_completed
	request.queue_free()
	if completed[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "account_service_unavailable"}
	var body: Variant = JSON.parse_string(completed[3].get_string_from_utf8())
	if not body is Dictionary:
		return {"error": "invalid_account_response"}
	if completed[1] != 200 and not body.has("error"):
		return {"error": "account_request_failed"}
	return body


static func secure_game_endpoint(url: String) -> bool:
	return (url.begins_with("wss://") or url.begins_with("ws://127.0.0.1:")) and not "@" in url
