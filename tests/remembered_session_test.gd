extends SceneTree

const Remembered = preload("res://applications/client/remembered_session.gd")
const FIRST := "fixture-refresh-token-one"
const SECOND := "fixture-refresh-token-two"

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not Remembered.supported() or args.size() != 1:
		push_error("Windows DPAPI test requires Windows and one test phase.")
		quit(1)
		return
	var root_node := Node.new()
	root.add_child(root_node)
	var success := false
	if args[0] == "save":
		Remembered.forget()
		success = await Remembered.save(root_node, FIRST)
		success = success and await Remembered.save(root_node, SECOND)
		var encrypted := FileAccess.get_file_as_string(Remembered._path())
		success = success and not encrypted.is_empty() and not encrypted.contains(FIRST) and not encrypted.contains(SECOND)
	elif args[0] == "restore":
		success = await Remembered.load_token(root_node) == SECOND
		Remembered.forget()
		success = success and not FileAccess.file_exists(Remembered._path())
	root_node.queue_free()
	if not success:
		push_error("Remembered session test failed.")
		quit(1)
		return
	print("REMEMBERED_SESSION_TEST_PASSED")
	quit()
