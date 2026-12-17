extends "res://applications/content_studio/catalog_editor.gd"

const Behavior = preload("res://shared/entities/monster_behavior.gd")
var _diagram := Control.new()
var sandbox := preload("res://applications/content_studio/behavior_sandbox.gd").new()
const Fixtures = preload("res://shared/entities/fixture_catalog.gd")


func _init() -> void:
	folder = "behaviors"
	name = "Behaviors"


func build_fields() -> void:
	label(inspector, "Vision-only monster AI • distances in voxels, angles in degrees, times in seconds. Target retention, collision LOS, decision cadence (12 ticks) and dynamic avoidance are runtime policy.")
	super.build_fields()
	var view := VBoxContainer.new()
	view.custom_minimum_size.x = 320
	view.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(view)
	_diagram.custom_minimum_size = Vector2(280, 210)
	_diagram.clip_contents = true
	_diagram.size_flags_horizontal = SIZE_EXPAND_FILL
	_diagram.draw.connect(_draw_diagram)
	form.changed.connect(_diagram.queue_redraw)
	view.add_child(_diagram)
	label(view, "Interactive 32 × 32 sandbox (server controller, real terrain collision and navigation). Uses saved monster physical profile and current unsaved behavior. Click to move the target.")
	button(view, "Start / reset sandbox", _start_sandbox)
	button(view, "Stop sandbox", sandbox.stop)
	view.add_child(sandbox)
	sandbox.size_flags_vertical = SIZE_EXPAND_FILL


func default_data() -> Dictionary:
	var result := Behavior.defaults()
	result.id = "new-behavior"
	return result


func open_workspace(path: String) -> void:
	sandbox.stop()
	super.open_workspace(path)
	if filename.is_empty():
		data = default_data()
		data.id = "monster"
		render()
		dirty = false


func field_schema() -> Dictionary:
	var fields: Dictionary = {}
	for key in Behavior.LIMITS:
		var bounds: Array = Behavior.LIMITS[key]
		fields[key] = Fields.real(Behavior.defaults()[key], bounds[0], bounds[1])
	var axis := Fields.real(0.0, -48.0, 48.0)
	fields.patrol_offsets = Fields.array(Fields.tuple([axis, axis, axis], [0, 0, 0], ["X", "Y", "Z"]), [], 8)
	return Fields.object(fields)


func render_fields() -> void:
	super.render_fields()
	_diagram.queue_redraw()


func validate(candidate: Dictionary) -> String:
	if not JsonFile.valid_id(candidate.get("id")):
		return "Invalid behavior ID."
	return Behavior.validate(payload(candidate))


# A horizontal slice of the actual vision cone and home-relative offsets.
# This is a geometric diagnostic, not a second AI simulation.
func _draw_diagram() -> void:
	if not form.value is Dictionary or not form.value.has("vision_distance"):
		return
	var config: Dictionary = form.value
	var center := _diagram.size * 0.5
	var scale := minf(_diagram.size.x, _diagram.size.y) * 0.43 / maxf(config.leash_radius, config.vision_distance)
	_diagram.draw_rect(Rect2(Vector2.ZERO, _diagram.size), Color("#18232e"))
	_diagram.draw_arc(center, config.leash_radius * scale, 0, TAU, 96, Color("#d6a86a"), 2.0, true)
	var points := PackedVector2Array([center])
	var half := deg_to_rad(float(config.vision_angle) * 0.5)
	for i in range(65):
		var angle := lerpf(-half, half, float(i) / 64.0)
		points.append(center + Vector2(sin(angle), -cos(angle)) * config.vision_distance * scale)
	_diagram.draw_colored_polygon(points, Color(0.25, 0.65, 0.9, 0.4))
	_diagram.draw_circle(center, config.engagement_distance * scale, Color("#db6767"), false, 1.5, true)
	var last := center
	for offset in config.patrol_offsets:
		var point := center + Vector2(float(offset[0]), -float(offset[2])) * scale
		_diagram.draw_line(last, point, Color("#a8e8ad"), 2.0, true)
		_diagram.draw_circle(point, 4.0, Color("#a8e8ad"))
		last = point
	_diagram.draw_circle(center, 4.0, Color.WHITE)
	_diagram.draw_string(ThemeDB.fallback_font, Vector2(8, 18), "Top view: vision / leash / approach / patrol", HORIZONTAL_ALIGNMENT_LEFT, -1, 13)


func _start_sandbox() -> void:
	var fixture := Fixtures.load_config(workspace)
	if fixture.has("error"):
		status.text = fixture.error
		return
	var error := sandbox.start(workspace, payload(collect()), Fixtures.profile(fixture))
	status.text = "Physical sandbox started." if error.is_empty() else error
