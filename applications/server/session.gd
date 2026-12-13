extends RefCounted

var socket: WebSocketPeer
var name: String
var opened := false
var created_at := Time.get_ticks_msec()
var rate_start := created_at
var rate_count := 0


func _init(peer: WebSocketPeer, identity: String) -> void:
	socket = peer
	name = identity


func allow_request() -> bool:
	var now := Time.get_ticks_msec()
	if now - rate_start >= 1000:
		rate_start = now
		rate_count = 0
	rate_count += 1
	return rate_count <= 20
