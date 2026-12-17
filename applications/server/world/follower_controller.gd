extends RefCounted

# Companion policy only. The common locomotion controller does not know
# about Heroes, squad ownership, leader facing or Follow/Stay preferences.
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Locomotion = preload("res://applications/server/world/navigation/locomotion_controller.gd")

var status := "following"
var _motor: Locomotion


func _init(entity: Entity, store: Store, navigation: Navigation) -> void:
	_motor = Locomotion.new(entity, store, navigation)


func reset() -> void:
	_motor.reset()
	status = "following"


func close() -> void:
	_motor.close()


func step(leader: Entity, rank: int, following: bool, tick: int, neighbors: Array[Entity] = []) -> void:
	if not following:
		_motor.idle(tick)
		status = "stay"
		return
	var forward := Vector3(sin(leader.facing), 0.0, cos(leader.facing))
	var right := Vector3(forward.z, 0.0, -forward.x)
	var wedge := leader.position - forward * 1.6 + right * (-1.0 if rank == 0 else 1.0)
	var single_file := leader.position - forward * (1.3 + rank * 1.3)
	_motor.neighbors = neighbors
	_motor.step(wedge, tick, 0.65, single_file)
	status = "following" if _motor.status in ["moving", "arrived", "idle"] else _motor.status
