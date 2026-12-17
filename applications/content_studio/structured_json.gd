extends VBoxContainer

# Structured controls are the normal path. Advanced JSON is available for
# legacy documents or malformed input, and is still validated on save.
signal text_changed
const Form = preload("res://applications/content_studio/structured_field.gd")
var _form := Form.new()
var _raw := TextEdit.new()
var _advanced := CheckButton.new()
var _enabled := CheckButton.new()
var _schema: Dictionary = {}
var _workspace := ""
var _optional := false
var _text := ""
var text: String:
	get: return _text
	set(next):
		_text = next
		if is_node_ready():
			_refresh()


func _ready() -> void:
	_enabled.text = "Enable configuration"
	add_child(_enabled)
	_enabled.toggled.connect(func(active: bool) -> void:
		_text = JSON.stringify(_schema.get("default", {}), "  ") if active else ""
		_refresh()
		text_changed.emit())
	_advanced.text = "Advanced JSON"
	add_child(_advanced)
	_advanced.toggled.connect(func(active: bool) -> void:
		if not active:
			_refresh()
		else:
			_update_visibility())
	add_child(_form)
	_form.changed.connect(func() -> void:
		_text = JSON.stringify(_form.value, "  ")
		_raw.text = _text
		text_changed.emit())
	_raw.custom_minimum_size.y = 110
	add_child(_raw)
	_raw.text_changed.connect(func() -> void:
		_text = _raw.text
		text_changed.emit())
	_refresh()


func configure(root: String, description: Dictionary, optional: bool = false) -> void:
	_workspace = root
	_schema = description
	_optional = optional
	if is_node_ready():
		_refresh()


func _refresh() -> void:
	_enabled.visible = _optional
	_enabled.set_pressed_no_signal(not _text.strip_edges().is_empty())
	_raw.text = _text
	if not _schema.is_empty() and not _text.strip_edges().is_empty():
		var parsed: Variant = JSON.parse_string(_text)
		if _compatible(_schema, parsed):
			_form.configure(_workspace, _schema, parsed)
		else:
			_advanced.set_pressed_no_signal(true)
	_update_visibility()


func _update_visibility() -> void:
	var enabled := not _optional or _enabled.button_pressed
	_advanced.visible = enabled
	_raw.visible = enabled and _advanced.button_pressed
	_form.visible = enabled and not _advanced.button_pressed


func _compatible(spec: Dictionary, item: Variant) -> bool:
	match spec.type:
		"object":
			if not item is Dictionary:
				return false
			for key in spec.fields:
				if item.has(key) and not _compatible(spec.fields[key], item[key]):
					return false
		"map":
			if not item is Dictionary:
				return false
			for key in item:
				if not _compatible(spec.item, item[key]):
					return false
		"array":
			if not item is Array:
				return false
			for entry in item:
				if not _compatible(spec.item, entry):
					return false
		"tuple":
			if not item is Array or item.size() != spec.items.size():
				return false
			for i in range(item.size()):
				if not _compatible(spec.items[i], item[i]):
					return false
		"int", "float":
			return item is int or item is float
		"bool":
			return item is bool
		"enum":
			return item in spec.choices
		_:
			return item is String
	return true
