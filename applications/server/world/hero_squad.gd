extends RefCounted

const SIZE := 3
enum Mode { FOLLOW, STAY }

# IDs refer to registry-owned runtime lifetimes; no entity transform, body,
# persistent roster information, socket or party authority is stored here.
var account_id: String
var _hero_ids: Array[String]
var controlled_slot := 0
var revision := 1
var _active_mask := 7
var _modes: Array[int] = [Mode.FOLLOW, Mode.FOLLOW, Mode.FOLLOW]


func _init(owner: String, ids: Array[String], mask: int = 7) -> void:
	account_id = owner
	_hero_ids = ids.duplicate()
	_active_mask = mask if mask in range(1, 8) else 7
	for slot in range(SIZE):
		if is_active(slot):
			controlled_slot = slot
			break


func hero_id(slot: int) -> String:
	return _hero_ids[slot] if slot >= 0 and slot < _hero_ids.size() else ""


func controlled_id() -> String:
	return hero_id(controlled_slot)


func active_mask() -> int:
	return _active_mask


static func count_mask(mask: int) -> int:
	return int((mask & 1) != 0) + int((mask & 2) != 0) + int((mask & 4) != 0)


func is_active(slot: int) -> bool:
	return slot >= 0 and slot < SIZE and (_active_mask & (1 << slot)) != 0


func set_active(slot: int, active: bool, expected_revision: int) -> String:
	if expected_revision != revision:
		return "stale_squad"
	if slot < 0 or slot >= SIZE or hero_id(slot).is_empty():
		return "invalid_hero_slot"
	if not active and slot == controlled_slot:
		return "controlled_hero_required"
	if is_active(slot) != active:
		_active_mask = (_active_mask | (1 << slot)) if active else (_active_mask & ~(1 << slot))
		revision += 1
	return ""


func mode(slot: int) -> int:
	return _modes[slot] if slot >= 0 and slot < SIZE else -1


# The owning stream validates session, registry ownership, readiness and
# world/transfer state before it invokes this operation.
func select(slot: int, expected_revision: int) -> String:
	if expected_revision != revision:
		return "stale_squad"
	if slot < 0 or slot >= SIZE or hero_id(slot).is_empty() or not is_active(slot):
		return "invalid_hero_slot"
	if slot != controlled_slot:
		controlled_slot = slot
		revision += 1
	return ""


func set_mode(slot: int, value: int, expected_revision: int) -> String:
	if expected_revision != revision:
		return "stale_squad"
	if slot < 0 or slot >= SIZE or value not in [Mode.FOLLOW, Mode.STAY]:
		return "invalid_companion_mode"
	if _modes[slot] != value:
		_modes[slot] = value
		revision += 1
	return ""
