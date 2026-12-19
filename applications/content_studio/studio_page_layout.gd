extends Control

enum Drawer { NONE, LIBRARY, INSPECTOR }
signal drawer_changed(drawer: Drawer)

const COMPACT_WIDTH := 1280.0
const STRIP_HEIGHT := 36.0

var _library: Control
var _workspace: Control
var _inspector: Control
var _strip: Control
var _scrim := ColorRect.new()
var _compact := false
var _compact_override := -1
var _active_drawer: Drawer = Drawer.NONE


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	_scrim.color = Color(0.02, 0.04, 0.07, 0.62)
	_scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	_scrim.visible = false
	_scrim.z_index = 10
	_scrim.gui_input.connect(_scrim_input)
	add_child(_scrim)
	resized.connect(_on_resized)


func _ready() -> void:
	var window := get_window()
	if window != null and not window.size_changed.is_connected(_on_resized):
		window.size_changed.connect(_on_resized)
	_on_resized()


func configure(library: Control, workspace: Control, inspector: Control, strip: Control = null) -> void:
	_library = library
	_workspace = workspace
	_inspector = inspector
	_strip = strip
	for item in [_workspace, _library, _inspector, _strip]:
		if item == null:
			continue
		if item.get_parent() == null:
			add_child(item)
		elif item.get_parent() != self:
			item.reparent(self)
	_workspace.z_index = 0
	_library.z_index = 20
	_inspector.z_index = 20
	if _strip != null:
		_strip.z_index = 5
	_apply_layout()


func set_compact(compact: bool) -> void:
	_compact_override = 1 if compact else 0
	_compact = compact
	_apply_layout()


func is_compact() -> bool:
	return _compact


func open_drawer(drawer: Drawer) -> void:
	if not _compact:
		return
	if drawer == _active_drawer:
		return
	_active_drawer = drawer
	_apply_layout()
	drawer_changed.emit(_active_drawer)


func close_drawers() -> void:
	if _active_drawer == Drawer.NONE:
		return
	_active_drawer = Drawer.NONE
	_apply_layout()
	drawer_changed.emit(_active_drawer)


func active_drawer() -> Drawer:
	return _active_drawer


func set_input_enabled(enabled: bool) -> void:
	set_process_unhandled_input(enabled)


func _on_resized() -> void:
	if _compact_override < 0:
		var window := get_window()
		var width := float(window.size.x) if window != null else size.x
		_compact = width < COMPACT_WIDTH
	_apply_layout()


func _apply_layout() -> void:
	if _workspace == null:
		return
	var width := maxf(1.0, size.x)
	var height := maxf(1.0, size.y)
	var strip_height := 0.0
	if _strip != null and _strip.visible:
		strip_height = STRIP_HEIGHT
	var body_height := maxf(1.0, height - strip_height)
	if _strip != null and _strip.visible:
		_strip.position = Vector2(0.0, body_height)
		_strip.size = Vector2(width, strip_height)
	if _compact:
		_workspace.position = Vector2.ZERO
		_workspace.size = Vector2(width, body_height)
		_workspace.visible = true
		var drawer_width := minf(340.0, maxf(250.0, width * 0.82))
		_scrim.visible = _active_drawer != Drawer.NONE
		_scrim.position = Vector2.ZERO
		_scrim.size = Vector2(width, body_height)
		if _library != null:
			_library.visible = _active_drawer == Drawer.LIBRARY
			if _library.visible:
				_library.position = Vector2.ZERO
				_library.size = Vector2(drawer_width, body_height)
		if _inspector != null:
			_inspector.visible = _active_drawer == Drawer.INSPECTOR
			if _inspector.visible:
				_inspector.position = Vector2(width - drawer_width, 0.0)
				_inspector.size = Vector2(drawer_width, body_height)
		return
	_scrim.visible = false
	if _active_drawer != Drawer.NONE:
		_active_drawer = Drawer.NONE
		drawer_changed.emit(_active_drawer)
	var left_width := clampf(width * 0.2, 220.0, 280.0)
	var right_width := clampf(width * 0.24, 260.0, 340.0)
	if left_width + right_width > width * 0.7:
		var scale := (width * 0.7) / maxf(1.0, left_width + right_width)
		left_width *= scale
		right_width *= scale
	if _library != null:
		_library.visible = true
		_library.position = Vector2.ZERO
		_library.size = Vector2(left_width, body_height)
	_workspace.visible = true
	_workspace.position = Vector2(left_width, 0.0)
	_workspace.size = Vector2(maxf(1.0, width - left_width - right_width), body_height)
	if _inspector != null:
		_inspector.visible = true
		_inspector.position = Vector2(width - right_width, 0.0)
		_inspector.size = Vector2(right_width, body_height)


func _scrim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		close_drawers()
		accept_event()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not _compact or _active_drawer == Drawer.NONE:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close_drawers()
		get_viewport().set_input_as_handled()
