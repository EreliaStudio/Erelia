extends PanelContainer

const Palette = preload("res://applications/client/ui/game_theme.gd")

signal construction_requested(building_id: String, level: int)
signal closed

var _list := ItemList.new()
var _detail := Label.new()
var _action := Button.new()
var _entries: Array = []


func _ready() -> void:
	theme = Palette.create()
	custom_minimum_size = Vector2(300, 0)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	var heading := Label.new()
	heading.text = "CONSTRUCTION"
	heading.add_theme_font_size_override("font_size", 20)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(heading)
	var close := Button.new()
	close.text = "×"
	close.pressed.connect(func() -> void: closed.emit())
	header.add_child(close)
	_list.custom_minimum_size.y = 96
	_list.item_selected.connect(func(_index: int) -> void: _update_selection())
	body.add_child(_list)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_detail)
	_action.theme_type_variation = "PrimaryButton"
	_action.text = "Build"
	_action.disabled = true
	_action.pressed.connect(_request)
	body.add_child(_action)


# Entries are supplied by the server: id, name, level, and construction error.
# Only one action button is shown, including at the guild desk.
func display(entries: Array) -> void:
	_entries = entries.duplicate(true)
	_list.clear()
	for entry in _entries:
		var level: int = int(entry.get("level", 0))
		_list.add_item(str(entry.get("name", entry["id"])) + " — Level " + str(level))
	_list.visible = _entries.size() > 1
	_list.custom_minimum_size.y = minf(240.0, maxf(96.0, _entries.size() * 30.0 + 8.0))
	if not _entries.is_empty():
		_list.select(0)
	_update_selection()


func _update_selection() -> void:
	var selected := _list.get_selected_items()
	_action.disabled = selected.is_empty()
	_action.text = "Build"
	_detail.text = ""
	if selected.is_empty():
		return
	var entry: Dictionary = _entries[selected[0]]
	var level := int(entry.get("level", 0))
	var error := str(entry.get("error", ""))
	_action.text = "Build" if level == 0 else "Upgrade"
	_action.disabled = not error.is_empty()
	_detail.text = "%s — Level %d" % [str(entry.get("name", entry["id"])), level if error == "maximum_level" else level + 1]
	if not error.is_empty():
		_detail.text += "\n" + error.replace("_", " ").capitalize()


func set_pending() -> void:
	_action.disabled = true


func show_failure(message: String) -> void:
	_update_selection()
	_detail.text += "\n" + message


func _request() -> void:
	var selected := _list.get_selected_items()
	if _action.disabled or selected.is_empty():
		return
	var entry: Dictionary = _entries[selected[0]]
	construction_requested.emit(str(entry["id"]), int(entry.get("level", 0)) + 1)
