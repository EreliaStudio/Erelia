extends SceneTree

const Valley = preload("res://valley.gd")
const Volume = preload("res://volume.gd")
const Traveler = preload("res://traveler.gd")

func _initialize()->void:
	check_zones()
	check_prefabs()
	check_workshop()
	check_voxels()
	var a:=Valley.new()
	var b:=Valley.new()
	a.generate()
	b.generate(true)
	assert(a.chunks.size()==16)
	for key:Vector2i in a.chunks:
		assert(a.chunks[key].size()==256)
		assert(a.chunks[key]==b.chunks[key])
	for x in [5,6,8,10]:
		var y:=0.0
		for direction in [1,-1]:
			for i in 81:
				var p:=Vector2(x,6.0+direction*(4-i*0.1))
				assert(a.can_walk(p,y))
				y=a.floor_at(p,y)
			assert(y==(3.0 if direction==1 else 0.0))
	for i in 4:
		assert(a.floor_at(Vector2(5,6.375-i*0.25),0)==(i+1)*0.25)
	assert(a.floor_at(Vector2(8,6),0)==0.5)
	assert(a.floor_at(Vector2(10,9),0)==0.5)
	assert(not a.can_walk(Vector2(7,3),0))
	assert(not a.can_walk(Vector2(-2,0),0))
	assert(not a.can_walk(Vector2(0,1.3),3))
	for z in range(-4,5): assert(a.floor_at(Vector2(1,z),0)==0)
	for x in range(-8,9): assert(a.floor_at(Vector2(x,0),3)==3)
	assert(a.floor_at(Vector2(18,0),0)==0)
	assert(a.floor_at(Vector2(18,0),8)==8)
	assert(a.cell(18,4,0)==Valley.AIR and a.cell(18,5,0)==Valley.ROCK)
	assert(not a.abyss(Vector2(300,0)))
	assert(not a.can_walk(Vector2(300,0),0))
	for x in [-17,-16,-1,0,15,16]:
		for y in [-17,-16,-1,0,15,16]:
			assert(a.cell(x,y,0)==b.cell(x,y,0))
	for turns in 4:
		var ramp:=Vector4i(-12,1,Valley.RAMP,turns)
		var high:=Vector2.UP.rotated(-turns*PI/2)*0.49
		assert(a.surface(ramp,high)>0.98 and a.surface(ramp,-high)<0.02)
	assert(a.desired([Vector2i.ZERO,Vector2i.RIGHT],2).size()==30)
	for size in [512,1024]:
		var island:=Valley.Island.new({"seed":417,"world_id":1,"width":size,"depth":size})
		assert(island.profile(size/2,0).x==island.VOID)
		assert(island.profile(0,0).x==0)
	var hero:=Traveler.new()
	hero.create("147776")
	var count:=Volume.builds
	for i in 120: hero.stride(0.06,0.016)
	assert(Volume.builds==count)
	assert(hero.equipment.get_parent()==hero.limbs[3])
	hero.free()
	call_deferred("exercise")

func exercise()->void:
	var game:=preload("res://frontier.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game.rim()
	var origin:Vector3=game.party[0].position
	assert(game.valley.abyss(Vector2(origin.x+1,0)) or int(origin.x)%16==15)
	var edge:=Vector2i(roundi(origin.x)>>4,0)
	game.valley.stream([Vector2i.ZERO])
	for i in 100:
		game.valley.stream([edge])
		await process_frame
		if game.valley.chunks.has(edge+Vector2i.RIGHT): break
	assert(not game.valley.chunks.has(Vector2i.ZERO))
	for i in 8: game.advance(Vector2.RIGHT*0.1,0.03)
	assert(game.party[0].position.distance_to(game.respawn)<0.5)
	var old_valley:Valley=game.valley
	var old_seed:=int(old_valley.config.seed)
	game.respawn=Vector3(10,0,10)
	game.next_button.pressed.emit()
	game.next_button.pressed.emit()
	for frame in 4: await process_frame
	assert(not game.next_button.disabled)
	assert(old_valley.pending.is_empty())
	assert(game.valley.config.world_id==old_valley.config.world_id+1)
	assert(game.valley.config.seed!=old_seed)
	assert(game.valley.world.world_seed!=old_valley.world.world_seed)
	assert(game.party.size()==3 and game.party[0].position==Vector3(1,0,8))
	assert(game.respawn==game.party[0].position)
	assert(game.used_seeds.size()==2)
	game.toggle_workshop()
	var editor=game.workshop
	editor.load_item("")
	editor.shapes.select(1)
	editor.rotate_part()
	editor.apply_hit(editor.pick(editor.camera.unproject_position(Vector3.ZERO)),0)
	assert(editor.blocks.size()==1 and editor.blocks[0][8]==1)
	editor.change_axis(1,1)
	editor.restore(editor.history,editor.future)
	assert(editor.anchor==Vector3.ZERO)
	game.toggle_workshop()
	assert(game.camera.current)
	game.queue_free()
	await process_frame
	print("Terrain height checks passed")
	quit()

func check_zones()->void:
	const generator=preload("res://zones.gd")
	for name in ["plains","forest","desert","swamp"]:
		var path:="res://%s.json"%name
		var data:Dictionary=generator.read(path)
		assert(generator.valid(data))
		data.zones[1].at=data.zones[0].at
		assert(not generator.valid(data))
		var a:=generator.new(path,417)
		var b:=generator.new(path,417)
		var c:=generator.new(path,418)
		var seen:={}
		var changed:=false
		for x in range(-300,301,13):
			for z in range(-300,301,13):
				seen[a.zone_at(x,z).id]=true
				assert(a.height(x,z)==b.height(x,z))
				assert(a.zone_at(x,z).id==b.zone_at(x,z).id)
				if a.zone_at(x,z).id!=c.zone_at(x,z).id: changed=true
		assert(seen.size()==3 and changed)

func check_prefabs()->void:
	const Catalog=preload("res://plants.gd")
	var catalog:=Catalog.new()
	var pool:={"willow":7,"snag":2,"reed":3}
	assert(Catalog.valid(pool,catalog.models))
	assert(not Catalog.valid({"missing":1},catalog.models))
	assert(not Catalog.valid({"willow":0},catalog.models))
	assert(Catalog.choose({},0.3)=="")
	assert(Catalog.choose(pool,0.2)=="willow")
	assert(Catalog.choose(pool,0.6)=="snag")
	assert(Catalog.choose(pool,0.9)=="reed")
	assert(catalog.solid("willow") and not catalog.solid("reed"))
	var one:=Valley.new().world
	var two:=Valley.new().world
	var choices:={}
	for x in range(30,90):
		for z in range(30,90):
			var id:=one.prefab(x,z,false)
			if id!="": choices[Vector2i(x,z)]=id
	assert(not choices.is_empty())
	var points:=choices.keys()
	points.reverse()
	for p in points: assert(two.prefab(p.x,p.y,false)==choices[p])

func check_workshop()->void:
	const Store=preload("res://prefab_store.gd")
	const Catalog=preload("res://plants.gd")
	var model:Dictionary=Store.catalog().shrine
	assert(Store.valid(JSON.parse_string(JSON.stringify(model))))
	assert(Store.anchor(model)==Vector3.UP)
	var catalog:=Catalog.new()
	assert(catalog.models.shrine.blocks[0][0].y==-0.5)
	for local_turn in 4:
		for world_turn in 4:
			var volume:=Volume.new()
			catalog.models["probe"]={"solid":false,"blocks":[[Vector3.RIGHT,Vector3.ONE,"aaaaaa",1,local_turn,""]]}
			catalog.draw(volume,"probe",Vector3.ZERO,1.0,world_turn)
			var vertices:PackedVector3Array=volume.surface.commit_to_arrays()[Mesh.ARRAY_VERTEX]
			var origin:=Vector3.RIGHT.rotated(Vector3.UP,world_turn*PI/2)
			var up_direction:=Vector3.FORWARD.rotated(Vector3.UP,(local_turn+world_turn)*PI/2)
			var found_top:=false
			for vertex in vertices:
				if vertex.y>0.49:
					found_top=true
					assert((vertex-origin).dot(up_direction)>0.24)
			assert(found_top)

func check_voxels()->void:
	const Lib=preload("res://voxel_library.gd")
	Lib.initialize()
	var cells:={}
	Lib.stamp(cells,Vector3i.ZERO,Vector3i(16,16,16),false,1,false)
	assert(Lib.boxes(cells.keys()).size()==1)
	Lib.stamp(cells,Vector3i(2,2,0),Vector3i(12,12,16),false,1,true)
	var frame:=Lib.boxes(cells.keys())
	for b:AABB in frame: assert(not b.has_point(Vector3.ZERO))
	var v:=Volume.new()
	v.voxel("window",Vector3.ZERO,Vector3.ONE,1,"ffffff")
	assert(not v.collisions.is_empty())
	var bar:=false
	for b in v.collisions:
		assert(not b.has_point(Vector3(0,0.25,0.25)))
		if b.has_point(Vector3.ZERO): bar=true
	assert(bar)
	var valley:=Valley.new()
	var owner:=Vector2i.ZERO
	valley.register_boxes(owner,[AABB(Vector3(15.75,0,-0.5),Vector3(1,2,1))])
	assert(valley.prefab_floor(Vector2(16,0),0,0)==-INF)
	valley.release_boxes(owner)
	assert(valley.prefab_floor(Vector2(16,0),0,0)==0)
	var empty:=Volume.new()
	empty.custom({"visual":frame,"collision":[]},[1,2,3,4,5,6],Vector3.ZERO,Vector3.ONE,0,"ffffff")
	assert(empty.collisions.is_empty())
	var arrays:=empty.surface.commit_to_arrays()
	for uv:Vector2 in arrays[Mesh.ARRAY_TEX_UV]:
		assert(uv.x>=0.125 and uv.x<0.875 and uv.y>=0 and uv.y<0.125)
