extends SceneTree

func _initialize()->void:
	call_deferred("run")

func run()->void:
	var path:=ProjectSettings.globalize_path("res://../worlds")
	DirAccess.make_dir_recursive_absolute(path)
	var names:=["plains","forest","desert","swamp"]
	for n in names.size():
		var game:=preload("res://frontier.tscn").instantiate()
		var valley=game.valley
		valley.config.world_id=n+1
		valley.config.biome=names[n]
		valley.world=preload("res://island.gd").new(valley.config)
		print("Loading ",n+1," ",valley.world.zones.definition.id," ",valley.world.world_seed)
		root.add_child(game)
		game.set_process(false)
		game.set_flight(true)
		game.hud.visible=false
		var camera:Camera3D=game.aerial
		for i in 144:
			var t:=float(i)/143
			var a:=0.22+1.65*t
			var distance:=720-435*smoothstep(0.1,1,t)
			var altitude:=480-375*smoothstep(0.0,1.15,t)
			camera.position=Vector3(sin(a)*distance,altitude,cos(a)*distance)
			camera.look_at(Vector3(0,12,0))
			await RenderingServer.frame_post_draw
			if root.get_texture().get_image().save_jpg(path+"/%04d.jpg"%(144*n+i),0.97)!=OK:
				quit(1)
				return
		game.queue_free()
		await process_frame
	quit()
