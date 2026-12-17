extends RefCounted

const Protocol = preload("res://shared/protocol.gd")
const Movement = preload("res://shared/movement_input.gd")
const REQUEST_LIMIT := 20
const INPUT_LIMIT := 80
# Maximum client-side unacknowledged window. A transport stall may release
# this entire burst at once, but sustained ingress is limited to 80/s.
const INPUT_BURST := Movement.MAX_PENDING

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
var party_view: Dictionary = {}
var metrics_rx := 0
var metrics_tx := 0
var metrics_rx_messages := 0
var metrics_tx_messages := 0
var created_at := Time.get_ticks_msec()
var rate_start := created_at
var rate_count := 0
var input_tokens := float(INPUT_BURST)
var input_refill_at := created_at


func _init(peer: WebSocketPeer) -> void:
	socket = peer


func allow_request(message: Dictionary = {}, now: int = Time.get_ticks_msec()) -> bool:
	if now - rate_start >= 1000:
		rate_start = now
		rate_count = 0
	# Only authenticated, structurally valid movement requests use the
	# increased budget. All other RPCs retain the existing limit.
	if opened and _valid_movement_request(message):
		input_tokens = minf(float(INPUT_BURST), input_tokens + float(maxi(0, now - input_refill_at)) * INPUT_LIMIT / 1000.0)
		input_refill_at = now
		if input_tokens < 1.0:
			return false
		input_tokens -= 1.0
		return true
	rate_count += 1
	return rate_count <= REQUEST_LIMIT


static func _valid_movement_request(message: Dictionary) -> bool:
	if message.get("method") != "exploration.input" or not Protocol.valid_request(message):
		return false
	return Movement.valid(message["params"])
