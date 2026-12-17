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

func walk(from: Vector3, to: Vector3) -> bool:
	if not from.is_finite() or not to.is_finite() or absf(from.y - to.y) > profile.step_height + 0.15:
		return false
	var horizontal := Vector2(to.x - from.x, to.z - from.z)
	var distance := horizontal.length()
	if distance < 0.01 or distance > 1.5 or not known.call(from) or not known.call(to):
		return false
	# Flat clear segments use an equivalent continuous horizontal capsule
	# sweep and per-controller-tick support probes. Any uneven landing or
	# obstruction falls back to the full controller replay.
	if absf(from.y - to.y) <= 0.01 and _flat_walk(from, to, distance):
		return true
	motion.position = from
	motion.vertical = 0.0
	motion.grounded = true
	var direction := horizontal / distance
	var remaining := distance
	# Actual controller and bounded movement, no jump or teleport. Require
	# supporting ground under each intermediate position within walk drop.
	while remaining > 0.0001:
		var dt := minf(TICK, remaining / Motion.SPEED)
		motion.step(direction, false, dt)
		remaining -= Motion.SPEED * dt
		if not known.call(motion.position):
			return false
		if not motion.grounded:
			var support := motion.cast(motion.position, Vector3.DOWN * (profile.step_height + 0.06))
			if not motion._floor(support):
				return false
		if absf(motion.position.y - from.y) > profile.step_height + 0.2:
			return false
	for tick in range(24):
		if motion.grounded:
			break
		motion.step(Vector2.ZERO, false, TICK)
		if not known.call(motion.position):
			return false
	return motion.grounded and motion.position.distance_to(to) <= TOLERANCE

func _flat_walk(from: Vector3, to: Vector3, distance: float) -> bool:
	if motion.blocked(from, to - from):
		return false
	var count := ceili(distance / (Motion.SPEED * TICK))
	for i in range(count + 1):
		var point := from.lerp(to, float(i) / float(count))
		if not known.call(point):
			return false
		var hit := motion.cast(point, Vector3.DOWN * 0.06, true)
		if not motion._floor(hit) or hit.get_collision_normal().y < 0.999 or absf(hit.get_travel().y) > 0.01:
			return false
	return true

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
