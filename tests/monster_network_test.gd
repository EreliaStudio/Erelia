extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Creature = preload("res://shared/entities/creature_view.gd")
class DrivenView extends "res://applications/client/exploration_view.gd":
	var direction := Vector2.ZERO

	func _movement_direction() -> Vector2:
		return direction


var views: Array[DrivenView] = []
var clients: Array[Connection] = []
var names: Array[String] = ["", ""]
var animated: Array[Dictionary] = [{}, {}]
var first_positions: Array[Dictionary] = [{}, {}]
var moving: Array[Dictionary] = [{}, {}]
var _capture := OS.get_environment("ERELIA_MONSTER_CAPTURE") == "1"
var _frame := 0
var _last_frame := 0
var _observed: Array[Dictionary] = [{}, {}]
var _max_displacement: Array[Dictionary] = [{}, {}]


func _initialize() -> void:
	create_timer(82.0).timeout.connect(func() -> void: _fail("timeout"))
	call_deferred("_run")


func _fail(reason: String) -> void:
	push_error("MONSTER_NETWORK: " + reason)
	quit(1)


func _record(message: Dictionary, index: int) -> void:
	var event: String = message.get("event", "")
	if event == "session.welcome":
		names[index] = message.data.name
	if event == "world.changed":
		views[index].change_world(message.data.world_id)
	if not event.is_empty():
		views[index].apply_event(event, message.data)


# Only inspect accepted snapshots, rather than raw packets which may be
# incomplete, stale or not yet reconciled by the presentation client.
func _sample(index: int) -> void:
	var view := views[index]
	for id in view._entity_states:
		var actor: Dictionary = view._entity_states[id]
		if actor.get("model") != "monster":
			continue
		var point := Vector3(actor.position[0], actor.position[1], actor.position[2])
		if not first_positions[index].has(id):
			first_positions[index][id] = point
		var distance := point.distance_to(first_positions[index][id])
		_max_displacement[index][id] = maxf(distance, float(_max_displacement[index].get(id, 0.0)))
		_observed[index][id] = {"pose": actor.pose, "position": point}
		if distance > 0.4 and int(actor.pose) in [1, 2]:
			moving[index][id] = true
		var avatar: Node3D = view._avatars.get(id)
		var creature: Creature = avatar.get_node_or_null("Creature") if avatar != null else null
		var expected := "run" if int(actor.pose) == 2 else "walk"
		if moving[index].has(id) and int(actor.pose) in [1, 2] and creature != null and creature._state == expected and creature.player != null and creature.player.is_playing() and creature.player.current_animation == creature.clips[expected]:
			animated[index][id] = true


func _common_monster() -> String:
	for id in views[0]._entity_states:
		if views[0]._entity_states[id].get("model") == "monster" and views[1]._entity_states.get(id, {}).get("model") == "monster":
			return id
	return ""


func _diagnostics() -> void:
	for index in range(views.size()):
		print("MONSTER_NETWORK_DIAGNOSTIC client=", index, " ready=", views[index]._ready_to_move,
			" position=", views[index]._position, " observed=", _observed[index],
			" displacement=", _max_displacement[index], " moving=", moving[index],
			" animated=", animated[index], " captured_frames=", _frame)


func _capture_frame() -> bool:
	if not _capture or Time.get_ticks_msec() - _last_frame < 120:
		return true
	_last_frame = Time.get_ticks_msec()
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("res://build/monster-evidence")
	if root.get_texture().get_image().save_png("res://build/monster-evidence/frame-%04d.png" % _frame) != OK:
		return false
	_frame += 1
	return true


func _run() -> void:
	if _capture and DisplayServer.get_name() == "headless":
		_fail("capture requires a graphical display")
		return
	root.size = Vector2i(1280, 900)
	for index in range(2):
		var view := DrivenView.new()
		view._yaw = -0.65
		view._pitch = 0.65
		view._distance = 6.0
		root.add_child(view)
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		views.append(view)
		if index == 1:
			view.hide()
			view._viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var client := Connection.new()
		root.add_child(client)
		clients.append(client)
		view.configure(client)
		client.received.connect(_record.bind(index))
		if not await Accounts.join(root, client, index, "A"):
			_fail("join")
			return
	var join_deadline := Time.get_ticks_msec() + 10000
	while names[0].is_empty() or names[1].is_empty():
		if Time.get_ticks_msec() >= join_deadline:
			_fail("welcome")
			return
		await process_frame
	for index in range(2):
		views[index].enter(names[index])
	# Do not move the first hero away while the second client is loading
	# collision geometry. Both must observe the same authoritative entity.
	var ready_deadline := Time.get_ticks_msec() + 25000
	var common := ""
	while Time.get_ticks_msec() < ready_deadline:
		await process_frame
		common = _common_monster()
		if views[0]._ready_to_move and views[1]._ready_to_move and not common.is_empty():
			break
	if not views[0]._ready_to_move or not views[1]._ready_to_move or common.is_empty():
		_diagnostics()
		_fail("clients did not become ready with the same monster")
		return
	print("MONSTER_NETWORK_READY id=", common)
	var routes: Array[PackedVector2Array] = []
	var waypoint: Array[int] = [0, 0]
	for index in range(2):
		var actor: Dictionary = views[index]._entity_states[common]
		var home := Vector2(views[index]._position.x, views[index]._position.z)
		var away := (home - Vector2(actor.position[0], actor.position[2])).normalized()
		if away.is_zero_approx():
			away = Vector2.RIGHT
		var side := Vector2(-away.y, away.x) * (1.0 if index == 0 else -1.0)
		# Bounded paths remain near the flat fixture spawn and inside the
		# default leash. Advance on arrival, not wall-clock render phases.
		routes.append(PackedVector2Array([home + away * 4.0 + side * 2.0,
			home + side * 3.0, home]))
		_sample(index)
	var motion_deadline := Time.get_ticks_msec() + 35000
	var capture_deadline := 0
	while Time.get_ticks_msec() < motion_deadline or capture_deadline > 0:
		await process_frame
		for index in range(views.size()):
			var driven := views[index]
			var at := Vector2(driven._position.x, driven._position.z)
			var offset := routes[index][waypoint[index]] - at
			if offset.length() <= 0.35:
				waypoint[index] = (waypoint[index] + 1) % routes[index].size()
				offset = routes[index][waypoint[index]] - at
			driven.direction = offset.limit_length(1.0) if driven._ready_to_move else Vector2.ZERO
			_sample(index)
		if animated[0].has(common) and animated[1].has(common):
			if not _capture or _frame >= 16:
				print("MONSTER_NETWORK_PASSED id=", common, " displacement=", _max_displacement, " frames=", _frame)
				for view in views:
					view.queue_free()
				for client in clients:
					client.queue_free()
				await process_frame
				quit()
				return
			if capture_deadline == 0:
				capture_deadline = Time.get_ticks_msec() + 8000
		if capture_deadline > 0 and Time.get_ticks_msec() >= capture_deadline:
			_diagnostics()
			_fail("both clients animated the same monster, but capture did not produce 16 frames")
			return
		if not await _capture_frame():
			_fail("frame capture")
			return
	_diagnostics()
	_fail("both clients did not animate the same moving monster")
