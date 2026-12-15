extends RefCounted

const Definition = preload("res://applications/server/world/world_definition.gd")
const Player = preload("res://applications/server/world/player.gd")

const PortalTable = preload("res://shared/voxel/portal_table.gd")

var previous_id := ""
var following_id := ""
var portal_table := PortalTable.new()
var portals_linked := false
var completed: Dictionary = {}
var exit_open := false
var city_state: Dictionary = {}
var definition: Definition
var members: Dictionary[String, Player] = {}


func _init(value: Definition) -> void:
	definition = value


func player_names() -> Array[String]:
	var names: Array[String] = []
	for player in members.values():
		names.append(player.display_name)
	names.sort()
	return names
