extends VBoxContainer

signal travel_requested(world_id: String)

var _catalog: Array = []
var _current := ""
var _world_list := ItemList.new()
var _current_label := Label.new()
var _members := ItemList.new()
var _travel := Button.new()


func _ready() -> void:
	custom_minimum_size.x = 280
	add_theme_constant_override("separation", 8)
	var heading := Label.new()
	heading.text = "WORLDS"
	add_child(heading)
	_world_list.custom_minimum_size.y = 130
	_world_list.item_selected.connect(func(_index: int) -> void: _update_button())
	_world_list.item_activated.connect(func(_index: int) -> void: _request_travel())
	add_child(_world_list)
	_travel.text = "Travel (development)"
	_travel.disabled = true
	_travel.pressed.connect(_request_travel)
	add_child(_travel)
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
	_update_button()


func _available(index: int) -> bool:
	if index < 0 or index >= _catalog.size() or not _catalog[index]["unlocked"]:
		return false
	for i in range(_catalog.size()):
		if _catalog[i]["id"] == _current:
			return absi(i - index) == 1
	return false


func _update_button() -> void:
	var selected := _world_list.get_selected_items()
	_travel.disabled = selected.is_empty() or not _available(selected[0])


func _request_travel() -> void:
	var selected := _world_list.get_selected_items()
	if not selected.is_empty() and _available(selected[0]):
		travel_requested.emit(_catalog[selected[0]]["id"])
