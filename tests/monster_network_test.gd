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


func _initialize() -> void:
	create_timer(50.0).timeout.connect(func() -> void: _fail("timeout"))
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
	if event != "exploration.players":
		return
	for actor in message.data.get("players", []):
		if actor.get("model") != "monster":
			continue
		var id: String = actor.entity_id
		var point := Vector3(actor.position[0], actor.position[1], actor.position[2])
		if not first_positions[index].has(id):
			first_positions[index][id] = point
		if point.distance_to(first_positions[index][id]) > 0.4 and int(actor.pose) in [1, 2]:
			moving[index][id] = true


func _run() -> void:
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
	var began := Time.get_ticks_msec()
	var last_frame := 0
	while Time.get_ticks_msec() - began < 40000:
		await process_frame
		# Exercise normal client input to keep the target moving. Each client
		# independently renders the authoritative position and animation.
		for index in range(views.size()):
			var driven := views[index]
			if driven._ready_to_move and not first_positions[index].is_empty():
				var phase := int((Time.get_ticks_msec() - began) / 1600.0) % 4
				driven.direction = [Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1)][phase]
			for id in moving[index]:
				var avatar: Node3D = driven._avatars.get(id)
				var creature: Creature = avatar.get_node_or_null("Creature") if avatar != null else null
				if creature != null and creature._state in ["walk", "run"]:
					animated[index][id] = true
		for id in animated[0]:
			if animated[1].has(id) and (not _capture or _frame >= 16):
				print("MONSTER_NETWORK_PASSED")
				for view in views:
					view.queue_free()
				for client in clients:
					client.queue_free()
				await process_frame
				quit()
				return
		if _capture and DisplayServer.get_name() != "headless" and Time.get_ticks_msec() - last_frame >= 120:
			if not views[0]._ready_to_move:
				continue
			last_frame = Time.get_ticks_msec()
			await RenderingServer.frame_post_draw
			DirAccess.make_dir_recursive_absolute("res://build/monster-evidence")
			if root.get_texture().get_image().save_png("res://build/monster-evidence/frame-%04d.png" % _frame) != OK:
				_fail("frame capture")
				return
			_frame += 1
	_fail("both clients did not animate the same moving monster")
