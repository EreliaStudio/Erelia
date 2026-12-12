extends SceneTree

func _initialize()->void:
	call_deferred("run")

func run()->void:
	var game:=preload("res://frontier.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_flight(true)
	game.hud.visible=false
	var count:=384
	var path:=ProjectSettings.globalize_path("res://../tour")
	DirAccess.make_dir_recursive_absolute(path)
	for i in count:
		game.flight.orbit(game.aerial,float(i)/count)
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png(path+"/%04d.png"%i)!=OK:
			quit(1)
			return
	quit()
