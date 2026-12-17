extends RefCounted

const SIZE := 3
enum Mode { FOLLOW, STAY }

# IDs refer to registry-owned runtime lifetimes; no entity transform, body,
# persistent roster information, socket or party authority is stored here.
var account_id: String
var _hero_ids: Array[String]
var controlled_slot := 0
var revision := 1
var _modes: Array[int] = [Mode.FOLLOW, Mode.FOLLOW, Mode.FOLLOW]


func _init(owner: String, ids: Array[String]) -> void:
	account_id = owner
	_hero_ids = ids.duplicate()


func hero_id(slot: int) -> String:
	return _hero_ids[slot] if slot >= 0 and slot < _hero_ids.size() else ""


func controlled_id() -> String:
	return hero_id(controlled_slot)


func mode(slot: int) -> int:
	return _modes[slot] if slot >= 0 and slot < SIZE else -1


# The owning stream validates session, registry ownership, readiness and
# world/transfer state before it invokes this operation.
func select(slot: int, expected_revision: int) -> String:
	if expected_revision != revision:
		return "stale_squad"
	if slot < 0 or slot >= SIZE or hero_id(slot).is_empty():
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
