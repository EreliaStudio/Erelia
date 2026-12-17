extends SceneTree

const Offline = preload("res://shared/offline_session.gd")
const OIDC = preload("res://applications/client/oidc_session.gd")


func _initialize() -> void:
	var issuer := "https://identity.example.test/realms/erelia"
	var state := "valid-state"
	var good := "GET /callback?code=some%2Bcode&state=valid-state&iss=" + issuer.uri_encode() + " HTTP/1.1\r\n\r\n"
	var success: bool = OIDC.parse_callback(good, state, issuer).get("code") == "some+code"
	for request in [
		"GET /callback?code=x&state=wrong HTTP/1.1",
		"GET /callback?code=x&state=valid-state&state=wrong HTTP/1.1",
		"GET /other?code=x&state=valid-state HTTP/1.1",
		"POST /callback?code=x&state=valid-state HTTP/1.1",
		"GET /callback?state=valid-state HTTP/1.1",
		"GET /callback?code=x&state=valid-state&iss=https%3A%2F%2Fwrong.test HTTP/1.1"]:
		success = success and OIDC.parse_callback(request, state, issuer).get("error") == "invalid_callback"
	success = success and OIDC.parse_callback("GET /callback?error=access_denied&state=valid-state HTTP/1.1", state, issuer).get("error") == "login_cancelled"
	success = success and OIDC.login_error("email_verification_required").contains("Verify your email")
	success = success and OIDC.login_error("identity_configuration_error").contains("identity claims")
	success = success and OIDC.login_error("login_cancelled") == "Sign-in cancelled."
	var secret := "a".repeat(64)
	var challenge := "b".repeat(64)
	var proof := Offline.proof(secret, challenge)
	success = success and Offline.matches(secret, challenge, proof)
	success = success and not Offline.matches(secret, "c".repeat(64), proof)
	success = success and not Offline.matches("d".repeat(64), challenge, proof)
	success = success and not Offline.matches(secret, challenge, null)
	if not success:
		push_error("OIDC callback validation failed")
		quit(1)
		return
	print("OIDC_CALLBACK_TEST_PASSED")
	quit()
