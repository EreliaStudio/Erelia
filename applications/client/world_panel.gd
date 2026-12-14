extends VBoxContainer

var _catalog: Array = []
var _current := ""
var _world_list := ItemList.new()
var _current_label := Label.new()
var _members := ItemList.new()


func _ready() -> void:
	custom_minimum_size.x = 280
	add_theme_constant_override("separation", 8)
	var heading := Label.new()
	heading.text = "WORLDS"
	add_child(heading)
	_world_list.custom_minimum_size.y = 130
	add_child(_world_list)
	var hint := Label.new()
	hint.text = "Walk through a World portal to travel."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hint)
	_current_label.text = "Waiting for World"
	add_child(_current_label)
	var member_label := Label.new()
	member_label.text = "PLAYERS IN THIS WORLD"
	add_child(member_label)
	_members.custom_minimum_size.y = 80
	_members.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_members)


func apply_event(event: String, data: Dictionary) -> void:
	match event:
		"world.catalog":
			if data.get("worlds") is Array:
				_catalog = data["worlds"]
				_render()
		"world.changed":
			if data.get("world_id") is String:
				_current = data["world_id"]
				_members.clear()
				_render()
		"world.presence":
			if data.get("world_id") != _current or not data.get("players") is Array:
				return
			_members.clear()
			for name in data["players"]:
				_members.add_item(str(name))


func _render() -> void:
	_world_list.clear()
	_current_label.text = "Current: " + _current
	for entry in _catalog:
		var text: String = entry["name"]
		if entry["id"] == _current:
			text += " (Current)"
			_current_label.text = "Current: " + entry["name"]
		elif not entry["unlocked"]:
			text += " (Locked)"
		_world_list.add_item(text)


func unlocked(index: int) -> bool:
	return index >= 0 and index < _catalog.size() and _catalog[index]["unlocked"]
