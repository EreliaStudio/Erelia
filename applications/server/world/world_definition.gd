extends RefCounted

var id: String
var label: String
var seed: String


func _init(world_id: String, world_label: String, server_seed: String) -> void:
	id = world_id
	label = world_label
	seed = JSON.stringify([server_seed, world_id]).sha256_text()
