extends RefCounted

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


func _init(peer: WebSocketPeer) -> void:
	socket = peer


func allow_request() -> bool:
	var now := Time.get_ticks_msec()
	if now - rate_start >= 1000:
		rate_start = now
		rate_count = 0
	rate_count += 1
	return rate_count <= 20
