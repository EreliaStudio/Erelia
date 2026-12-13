extends RefCounted

var id: String
var label: String
var seed: String
var generation: Dictionary
var features: Dictionary


func _init(world_id: String, world_label: String, server_seed: String, config: Dictionary = {}, flags: Dictionary = {}) -> void:
	id = world_id
	label = world_label
	generation = config.duplicate(true)
	features = flags.duplicate(true)
	var fixed: String = generation.get("seed", "")
	seed = JSON.stringify([server_seed, world_id]).sha256_text() if fixed.is_empty() else JSON.stringify(["fixed", fixed]).sha256_text()


func fingerprint() -> String:
	# Presentation-only renames are safe. Bind unlocked floors to their
	# authored generation settings and feature flags, including fixed seed.
	var config := generation.duplicate(true)
	config.erase("name")
	return JSON.stringify([seed, config, features], "", true, true).sha256_text()
