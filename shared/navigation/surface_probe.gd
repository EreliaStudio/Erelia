extends RefCounted

# Physics-thread-only narrow phase. Candidate generation is pure geometry;
# never invoke this object on a worker or treat missing collision as air.
const Motion = preload("res://shared/character_motion.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const TICK := 1.0 / 60.0
const TOLERANCE := 0.18

var motion := Motion.new()
var profile: Profile
var known: Callable

func _init(space: RID, physical: Profile, region_known: Callable) -> void:
	assert(physical.valid())
	profile = physical
	known = region_known
	motion.configure_capsule(physical.radius, physical.height, physical.step_height, physical.floor_normal)
	motion.attach(space)

func close() -> void:
	motion.close()

func stand(candidate: Vector3) -> Variant:
	if not candidate.is_finite() or not known.call(candidate):
		return null
	# Try the lowest safe origin first (low ceilings and small profiles).
	# A sloped capsule may contact the higher part of the slope.
	for raise_by in [0.025, 0.10, 0.22, 0.40, 0.75]:
		if motion.place(candidate + Vector3.UP * raise_by) and absf(motion.position.y - candidate.y) <= 0.4:
			return motion.position
	return null

# 0 means pending, 1 means certified, -1 means rejected. The streamed
# builder advances one native sweep/controller tick per work unit.
var _walk: Dictionary = {}

func begin_walk(from: Vector3, to: Vector3) -> bool:
	_walk.clear()
	if not from.is_finite() or not to.is_finite() or absf(from.y - to.y) > profile.step_height + 0.15:
		return false
	var horizontal := Vector2(to.x - from.x, to.z - from.z)
	var distance := horizontal.length()
	if distance < 0.01 or distance > 1.5 or not known.call(from) or not known.call(to):
		return false
	_walk = {"from": from, "to": to, "distance": distance, "phase": 0 if absf(from.y - to.y) <= 0.01 else 2, "index": 0, "count": ceili(distance / (Motion.SPEED * TICK)), "budget": ceili(distance / (Motion.SPEED * TICK) * 2.5) + 4}
	motion.position = from
	motion.vertical = 0.0
	motion.grounded = true
	return true

func advance_walk() -> int:
	if _walk.is_empty():
		return -1
	var from: Vector3 = _walk.from
	var to: Vector3 = _walk.to
	match int(_walk.phase):
		0:
			_walk.phase = 2 if motion.blocked(from, to - from) else 1
			return 0
		1:
			var point := from.lerp(to, float(_walk.index) / float(_walk.count))
			if not known.call(point):
				return -1
			var hit := motion.cast(point, Vector3.DOWN * 0.06, true)
			if not motion._floor(hit) or hit.get_collision_normal().y < 0.999 or absf(hit.get_travel().y) > 0.01:
				_walk.phase = 2
				_walk.index = 0
				return 0
			_walk.index += 1
			return 1 if _walk.index > _walk.count else 0
		2:
			# Slopes reduce horizontal speed. Adapt to actual progress with
			# the same controller and a finite time budget.
			var remaining := Vector2(to.x - motion.position.x, to.z - motion.position.z)
			if remaining.length() <= 0.025 or _walk.index >= _walk.budget:
				_walk.phase = 3
				_walk.index = 0
				return 0
			var dt := minf(TICK, remaining.length() / Motion.SPEED)
			motion.step(remaining.normalized(), false, dt)
			_walk.index += 1
			if not known.call(motion.position):
				return -1
			if not motion.grounded:
				var support := motion.cast(motion.position, Vector3.DOWN * (profile.step_height + 0.06))
				if not motion._floor(support):
					return -1
			if absf(motion.position.y - from.y) > profile.step_height + 0.2:
				return -1
			return 0
		3:
			if motion.grounded or _walk.index >= 24:
				return 1 if motion.grounded and motion.position.distance_to(to) <= TOLERANCE else -1
			motion.step(Vector2.ZERO, false, TICK)
			_walk.index += 1
			return 0 if known.call(motion.position) else -1
	return -1

# Synchronous convenience for small fixtures or one explicit consumer
# segment. The tile builder uses the incremental API, not this wrapper.
func walk(from: Vector3, to: Vector3) -> bool:
	if not begin_walk(from, to):
		return false
	var result := 0
	while result == 0:
		result = advance_walk()
	return result == 1

# Separate traversal validation only. An authored shaft action must supply
# an entry and supported landing; it never creates a WALK edge.
func downward_shaft(from: Vector3, landing: Vector3, maximum_drop: float) -> bool:
	var drop := from.y - landing.y
	if drop <= profile.step_height or drop > maximum_drop or maximum_drop > 64.0 or Vector2(from.x - landing.x, from.z - landing.z).length() > 0.01:
		return false
	for i in range(ceili(drop) + 1):
		if not known.call(from.lerp(landing, minf(1.0, float(i) / drop))):
			return false
	var hit := motion.cast(from, Vector3.DOWN * (drop + 0.1))
	return motion._floor(hit) and (from + hit.get_travel()).distance_to(landing) <= TOLERANCE
