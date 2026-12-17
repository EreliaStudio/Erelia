extends Control

# Isolated bounded terrain fixture using the same server-side physical
# movement, collision LOS, navigation service and finite state controller.
const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Monster = preload("res://applications/server/world/monster_controller.gd")
const Registry = preload("res://applications/server/world/entity_registry.gd")
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const SIDE := 32
const WALL_X := 16
const WALL_LENGTH := 20
var store: Store
var navigation: Navigation
var registry: Registry
var controller: Monster
var monster: Entity
var hero: Entity
var _config: Dictionary = {}
var _tick := 0
var _warmup := 0
var _error := "Start the sandbox to inspect actual AI states."
var _trail := PackedVector2Array()


func _ready() -> void:
	custom_minimum_size = Vector2(280, 320)
	# Runtime ranges may extend beyond the visible arena; clip only the drawing.
	clip_contents = true
	mouse_filter = MOUSE_FILTER_STOP
	set_physics_process(false)


func start(workspace: String, config: Dictionary, profile: Profile) -> String:
	stop()
	var error := Behavior.validate(config)
	if not error.is_empty():
		return error
	var catalog := Chunk.catalog(workspace)
	if catalog.has("error") or not catalog.codes.has("voxels/stone-block.json"):
		return "Sandbox requires the standard stone voxel."
	store = Store.new()
	store.geometry = Geometry.new()
	error = store.geometry.configure(workspace, catalog.references)
	if not error.is_empty():
		stop()
		return error
	store.terrain.dimensions = Vector3i(SIDE, 16, SIDE)
	var stone: int = catalog.codes["voxels/stone-block.json"]
	for cx in range(2):
		for cz in range(2):
			var bytes := Chunk.empty()
			for x in range(16):
				for z in range(16):
					bytes.encode_u16(Chunk.index(Vector3i(x, 0, z)) * 2, stone)
					if cx * 16 + x == WALL_X and cz * 16 + z < WALL_LENGTH:
						for y in range(1, 4):
							bytes.encode_u16(Chunk.index(Vector3i(x, y, z)) * 2, stone)
			store._publish(Vector3i(cx, 0, cz), bytes, Chunk.wire(bytes), store.geometry.faces(bytes))
	navigation = Navigation.new()
	registry = Registry.new()
	_config = config.duplicate(true)
	_profile = profile
	_tick = 0
	_warmup = 2
	_error = "Publishing collision geometry…"
	set_physics_process(true)
	queue_redraw()
	return ""


var _profile: Profile


func _physics_process(_delta: float) -> void:
	if not is_visible_in_tree() or store == null:
		return
	if _warmup > 0:
		_warmup -= 1
		return
	if controller == null:
		navigation.attach_region("preview", store)
		monster = registry.spawn(Definition.new("monster", Definition.MONSTER, "monster", "Monster"), "preview", Vector3(9.5, 1.04, 9.5), "", store, -1, _profile)
		hero = registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Target"), "preview", Vector3(9.5, 1.04, 13.5), "preview-target", store)
		if monster == null or hero == null:
			_error = "Cannot place sandbox actors."
			set_physics_process(false)
			queue_redraw()
			return
		hero.motion.attach(store.physics.space)
		if not hero.motion.place(Vector3(9.5, 1.04, 13.5)):
			_error = "Cannot place target on ground."
			set_physics_process(false)
			queue_redraw()
			return
		hero.ready = true
		controller = Monster.new(monster, store, navigation, _config)
		_error = ""
	_tick += 1
	navigation.service(Time.get_ticks_usec() + 3000)
	var targets: Array[Entity] = [hero]
	var actors: Array[Entity] = [hero, monster]
	controller.step(targets, _tick, actors)
	if _tick % 6 == 0:
		_trail.append(Vector2(monster.position.x, monster.position.z))
		if _trail.size() > 150:
			_trail.remove_at(0)
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#172433"))
	if controller == null:
		draw_string(ThemeDB.fallback_font, Vector2(8, 24), _error)
		return
	var scale := _scale()
	var origin := _origin()
	for i in range(0, SIDE + 1, 4):
		draw_line(origin + Vector2(i, 0) * scale, origin + Vector2(i, SIDE) * scale, Color("#304052"))
		draw_line(origin + Vector2(0, i) * scale, origin + Vector2(SIDE, i) * scale, Color("#304052"))
	var at := origin + Vector2(monster.position.x, monster.position.z) * scale
	var home := origin + Vector2(controller.home.x, controller.home.z) * scale
	draw_arc(home, _config.leash_radius * scale, 0, TAU, 96, Color("#cb9861"), 1.0, true)
	var points := PackedVector2Array([at])
	var half := deg_to_rad(float(_config.vision_angle) * 0.5)
	for i in range(65):
		var angle := monster.facing + lerpf(-half, half, float(i) / 64)
		points.append(at + Vector2(sin(angle), cos(angle)) * _config.vision_distance * scale)
	draw_colored_polygon(points, Color(0.25, 0.65, 0.9, 0.25))
	draw_rect(Rect2(origin + Vector2(WALL_X, 0) * scale, Vector2(1, WALL_LENGTH) * scale), Color("#8b99a7"))
	for i in range(1, _trail.size()):
		draw_line(origin + _trail[i - 1] * scale, origin + _trail[i] * scale, Color("#ebaf66"), 2.0, true)
	draw_circle(home, 4.0, Color.WHITE)
	draw_circle(at, maxf(4.0, _profile.radius * scale), Color("#ef925d"))
	draw_circle(origin + Vector2(hero.position.x, hero.position.z) * scale, 5.0, Color("#9bf3ad"))
	draw_string(ThemeDB.fallback_font, Vector2(8, 20), "State: %s | LOS: %d | Click to move target" % [Monster.State.keys()[controller.state], controller.los_checks])


func _scale() -> float:
	return maxf(1, minf(size.x, size.y - 32) / SIDE)


func _origin() -> Vector2:
	return Vector2((size.x - SIDE * _scale()) * 0.5, 28)


func _gui_input(event: InputEvent) -> void:
	if controller == null or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	var local: Vector2 = (event.position - _origin()) / _scale()
	if Rect2(Vector2.ONE, Vector2(SIDE - 2, SIDE - 2)).has_point(local):
		hero.motion.place(Vector3(local.x, 1.04, local.y))


func stop() -> void:
	set_physics_process(false)
	if controller != null:
		controller.close()
		controller = null
	if registry != null:
		registry.close()
		registry = null
	if navigation != null:
		navigation.close()
		navigation = null
	if store != null:
		store.shutdown()
		store = null
	monster = null
	hero = null
	_trail.clear()
	_error = "Sandbox stopped."
	queue_redraw()


func _exit_tree() -> void:
	stop()
