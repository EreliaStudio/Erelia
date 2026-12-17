extends RefCounted

var account_id: String
var display_name: String
var world_id: String
var saved_position: Variant
var saved_active_mask := 7


func _init(identity: String, label: String, destination: String) -> void:
	account_id = identity
	display_name = label
	world_id = destination
