extends RefCounted

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
const PortalDriver = preload("res://tests/portal_driver.gd")

var client := Connection.new()
var driver := PortalDriver.new(client)
var world_id := ""
var identity := ""
var catalog: Array = []
var members: Array = []
var events: Array[Dictionary] = []
var replies: Dictionary = {}
var status := ""


func _init(parent: Node) -> void:
	parent.add_child(client)
	client.received.connect(_record)
	client.status_changed.connect(func(value: String) -> void: status = value)


func join(parent: Node, index: int, server: String) -> bool:
	driver.reset()
	world_id = ""
	identity = ""
	catalog.clear()
	members.clear()
	events.clear()
	replies.clear()
	return await Fixtures.join(parent, client, index, server)


func _record(message: Dictionary) -> void:
	if message.get("type") == "response":
		replies[message["id"]] = message
		return
	events.append(message)
	var data: Dictionary = message["data"]
	match message.get("event"):
		"session.welcome":
			identity = data["name"]
		"world.changed":
			world_id = data["world_id"]
			members.clear()
		"world.catalog":
			catalog = data["worlds"]
		"world.presence":
			members = data["players"]


func unlocked(index: int) -> bool:
	return catalog.size() > index and catalog[index]["unlocked"]


func request(method: String, data: Dictionary) -> String:
	return client.send_request(method, data)


func answered(id: String, code: String) -> bool:
	if not replies.has(id):
		return false
	var response: Dictionary = replies[id]
	return response.get("ok") == true if code.is_empty() else response.get("error", {}).get("code") == code


func saw_chat(text: String) -> bool:
	for event in events:
		if event.get("event") == "chat.message" and event["data"]["text"] == text:
			return true
	return false


func presence_is_local() -> bool:
	var current := ""
	for event in events:
		if event.get("event") == "world.changed":
			current = event["data"]["world_id"]
		if event.get("event") == "world.presence" and current != event["data"]["world_id"]:
			return false
	return true
