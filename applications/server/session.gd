extends RefCounted

const Protocol = preload("res://shared/protocol.gd")
const REQUEST_LIMIT := 20
const INPUT_LIMIT := 80

var socket: WebSocketPeer
var proof := Crypto.new().generate_random_bytes(32).hex_encode()
var challenge_sent := false
var name: String
var account_id: String
var authenticating := false
var request_pending := false
var preparing_exploration := false
var deferred_requests: Array[Dictionary] = []
var opened := false
var created_at := Time.get_ticks_msec()
var rate_start := created_at
var rate_count := 0
var input_count := 0


func _init(peer: WebSocketPeer) -> void:
	socket = peer


func allow_request(message: Dictionary = {}) -> bool:
	var now := Time.get_ticks_msec()
	if now - rate_start >= 1000:
		rate_start = now
		rate_count = 0
		input_count = 0
	# Only authenticated, structurally valid movement requests use the
	# increased budget. All other RPCs retain the existing limit.
	if opened and _valid_movement_request(message):
		input_count += 1
		return input_count <= INPUT_LIMIT
	rate_count += 1
	return rate_count <= REQUEST_LIMIT


static func _valid_movement_request(message: Dictionary) -> bool:
	if message.get("method") != "exploration.input" or not Protocol.valid_request(message):
		return false
	var params: Dictionary = message["params"]
	if params.size() != 3 or not params.get("jump") is bool:
		return false
	for key in ["x", "z"]:
		var value: Variant = params.get(key)
		if not (value is int or value is float) or not is_finite(float(value)) or absf(float(value)) > 1.0:
			return false
	return true
