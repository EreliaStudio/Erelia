extends SceneTree

const Valley = preload("res://valley.gd")
const Volume = preload("res://volume.gd")
const Traveler = preload("res://traveler.gd")

func _initialize()->void:
	check_zones()
	check_prefabs()
	check_landmarks()
	check_workshop()
	check_voxels()
	check_barrel()
	check_extrusions()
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
	await check_cuts()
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
	var tools=editor.assets
	tools.tabs.current_tab=0
	tools.select_plane(0)
	var sketch=tools.sketch
	var target:=Vector2(0.316,0.372)
	var screen_point:Vector2=sketch.screen(editor.camera,target)
	assert(sketch.hit(editor.camera,screen_point).is_equal_approx(Vector2(0.375,0.375)))
	tools.grid_toggle.button_pressed=false
	assert(sketch.hit(editor.camera,screen_point).is_equal_approx(target))
	for p in [Vector2(0.2,0.2),Vector2(0.8,0.2),Vector2(0.5,0.8),Vector2(0.2,0.2)]:
		var event:=InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT
		event.pressed=true
		event.position=sketch.screen(editor.camera,p)
		tools.pointer(event)
	assert(sketch.closed)
	sketch.start=sketch.tip(editor.camera)
	sketch.pulling=true
	sketch.drag(editor.camera,sketch.start+sketch.axis(editor.camera)*2)
	tools.finish_pull()
	assert(tools.mesh().vertices.size()==6)
	tools.restore(tools.undo,tools.redo)
	assert(tools.mesh().vertices.is_empty())
	check_mapper(tools)
	tools.tabs.current_tab=5
	editor.load_item("")
	assert(editor.palette.tiles.get_child_count()>=9)
	editor.palette.search.text="barrel"
	editor.palette.filter_tiles()
	assert(editor.palette.tiles.get_child_count()>=2)
	editor.palette.search.clear()
	editor.palette.filter_tiles()
	editor.palette.select(-1)
	assert(editor.palette.active==8)
	editor.palette.select(1)
	editor.rotate_part()
	editor.apply_hit(editor.pick(editor.camera.unproject_position(Vector3.ZERO)),0)
	assert(editor.blocks.size()==1 and editor.blocks[0][8]==1)
	editor.change_axis(1,1)
	editor.restore(editor.history,editor.future)
	assert(editor.anchor==Vector3.ZERO)
	assert(editor.box(editor.blocks[0]).size==Vector3.ONE)
	editor.load_item("")
	editor.region=[Vector3i(-1,0,0),Vector3i(1,1,0)]
	editor.fill_region()
	assert(editor.blocks.size()==6)
	editor.fill_region()
	assert(editor.blocks.size()==6)
	editor.copy_region()
	editor.stamp(Vector3(0,0.5,3),editor.clipboard)
	assert(editor.blocks.size()==12)
	editor.restore(editor.history,editor.future)
	assert(editor.blocks.size()==6)
	editor.load_item("")
	editor.set_building(true)
	var click:=InputEventMouseButton.new()
	click.button_index=MOUSE_BUTTON_RIGHT
	click.pressed=true
	editor.build_input(click)
	assert(editor.blocks.size()==1)
	click.button_index=MOUSE_BUTTON_LEFT
	editor.build_input(click)
	assert(editor.blocks.is_empty())
	editor.set_building(false)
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
	for shape in Lib.shapes.values():
		assert(Lib.Poly.valid(shape.visual) and Lib.Poly.valid(shape.collision))
	var m:Dictionary=Lib.shapes.slope.visual
	var maps:=Lib.Poly.mappings(m,3)
	maps[0][1][0]=[0.125,0.875]
	assert(maps[1][1][0]!=maps[0][1][0])
	var visible:=Volume.new()
	visible.custom({"visual":m,"collision":Lib.Poly.empty()},maps,Vector3.ZERO,Vector3.ONE,0,"ffffff")
	assert(visible.collisions.is_empty())
	var uv:PackedVector2Array=visible.surface.commit_to_arrays()[Mesh.ARRAY_TEX_UV]
	assert(uv[0].is_equal_approx((Vector2(48.5,0.5)+Vector2(0.125,0.875)*15)/Vector2(Lib.GPU_SIZE)))
	var valley:=Valley.new()
	var owner:=Vector2i.ZERO
	for rotation in 4:
		var volume:=Volume.new()
		volume.voxel("slope",Vector3(16,0.5,0),Vector3.ONE,rotation,"ffffff")
		valley.register_boxes(owner,volume.collisions)
		for t in [0.17,0.33,0.61,0.89]:
			var p:=Vector3(16,0,0)+Vector3(0.03,0,0.5-t).rotated(Vector3.UP,rotation*PI/2)
			assert(absf(valley.prefab_floor(Vector2(p.x,p.z),maxf(0,t-0.15),0)-t)<0.001)
		valley.release_boxes(owner)
		assert(valley.prefab_floor(Vector2(16,0),0,0)==0)
	var window:=Volume.new()
	window.voxel("window",Vector3.ZERO,Vector3.ONE,1,"ffffff")
	var bar:=false
	for tri in window.collisions:
		assert(Geometry3D.ray_intersects_triangle(Vector3(2,0.25,0.25),Vector3.LEFT,tri[0],tri[1],tri[2])==null)
		if Geometry3D.ray_intersects_triangle(Vector3(2,0,0),Vector3.LEFT,tri[0],tri[1],tri[2])!=null: bar=true
	assert(bar)

func check_barrel()->void:
	const Poly=preload("res://poly.gd")
	var mesh:=Poly.round_box(Poly.examples().cube,12,1)
	assert(mesh.vertices.size()==24)
	for y in [0.5,0.18,0.82]: mesh=Poly.cut(mesh,y)
	for y in [0.0,1.0]: Poly.scale_ring(mesh,y,0.78)
	for y in [0.18,0.82]: Poly.scale_ring(mesh,y,0.92)
	assert(mesh.vertices.size()==60 and mesh.faces.size()==68 and Poly.valid(mesh))
	var incidence:={}
	for face in mesh.faces:
		for i in face.size():
			var a:int=face[i]
			var b:int=face[(i+1)%face.size()]
			var key:=Vector2i(mini(a,b),maxi(a,b))
			incidence[key]=incidence.get(key,0)+1
	for n in incidence.values(): assert(n==2)
	Poly.scale_ring(mesh,0.5,2)
	assert(Poly.valid(mesh))
	mesh.vertices[0][1]=1.01
	assert(not Poly.valid(mesh))

func check_extrusions()->void:
	const Sketch=preload("res://extrusion.gd")
	const Poly=preload("res://poly.gd")
	for side in 6:
		for reverse in [false,true]:
			var s:=Sketch.new()
			s.face=side
			var outline:=[Vector2(0,0),Vector2(1,0),Vector2(1,1),Vector2(0.5,0.5),Vector2(0,1)]
			if reverse: outline.reverse()
			for p in outline: assert(s.append(p))
			assert(s.close())
			s.set_depth(-1)
			assert(s.depth==0)
			s.set_depth(2)
			assert(s.depth==1)
			var m:=s.build(Poly.empty())
			assert(Poly.valid(m) and m.vertices.size()==10 and m.faces.size()==11)
			var volume:=0.0
			for f in m.faces:
				for i in range(1,f.size()-1):
					volume+=Poly.vertex(m,f[0]).dot(Poly.vertex(m,f[i]).cross(Poly.vertex(m,f[i+1])))/6
			assert(absf(volume-0.75)<0.0001)
	var free:=Sketch.new()
	free.snap=false
	free.set_depth(0.3721)
	assert(is_equal_approx(free.depth,0.3721))
	assert(not free.append(Vector2(1.1,0)))
	assert(free.append(Vector2.ZERO) and free.append(Vector2.ONE) and free.append(Vector2.RIGHT))
	assert(not free.append(Vector2.DOWN))

func signed_volume(m:Dictionary)->float:
	const Poly=preload("res://poly.gd")
	var sum:=0.0
	for f in m.faces:
		for i in range(1,f.size()-1):
			sum+=Poly.vertex(m,f[0]).dot(Poly.vertex(m,f[i]).cross(Poly.vertex(m,f[i+1])))/6
	return sum

func check_cuts()->void:
	const Poly=preload("res://poly.gd")
	const Cut=preload("res://mesh_cut.gd")
	const Sketch=preload("res://extrusion.gd")
	var s:=Sketch.new()
	s.face=2
	s.cutting=true
	s.path=PackedVector2Array([Vector2(.25,.25),Vector2(.75,.25),Vector2(.75,.75),Vector2(.25,.75)])
	assert(s.close())
	var cube:Dictionary=Poly.examples().cube
	for resolution in [64,128]:
		s.divisions=resolution
		s.set_depth(1.0/resolution)
		var pocket:=await Cut.subtract(root,cube,s.build(Poly.empty()))
		assert(Cut.closed(pocket))
		assert(absf(signed_volume(pocket)-(1-0.25/resolution))<0.00001)
	s.set_depth(1.4)
	var window:=await Cut.subtract(root,cube,s.build(Poly.empty()))
	assert(Cut.closed(window) and absf(signed_volume(window)-0.75)<0.00001)
	assert(s.set_surface(cube,cube.faces[1],true))
	s.set_depth(0.25)
	var pushed:=await Cut.subtract(root,cube,s.build(Poly.empty()))
	assert(Cut.closed(pushed) and absf(signed_volume(pushed)-0.75)<0.00001)
	assert(s.set_surface(pushed,pushed.faces[0],true))
	s.set_depth(0.0625)
	var again:=await Cut.subtract(root,pushed,s.build(Poly.empty()))
	assert(Cut.closed(again) and signed_volume(again)<0.75)
	var twisted:=cube.duplicate(true)
	twisted.vertices[7][2]=0.9
	assert(not s.set_surface(twisted,twisted.faces[1],true))

func check_mapper(tools)->void:
	const Lib=preload("res://voxel_library.gd")
	tools.tabs.current_tab=2
	tools.select_id(tools.voxel_shapes,"barrel")
	tools.slots.load_layout()
	var shape:Dictionary=Lib.shapes.barrel.duplicate(true)
	var before:Array=tools.faces.duplicate(true)
	tools.rotate_uv()
	assert(tools.faces!=before and shape==Lib.shapes.barrel)
	tools.slots.restore(tools.slots.history,tools.slots.future)
	assert(tools.faces==before)
	tools.slots.assign("trim")
	assert(tools.slots.keys[tools.face.selected]=="trim" and shape==Lib.shapes.barrel)
	tools.tabs.current_tab=4
	tools.load_voxel("barrel")
	tools.slots.bindings.hoops="brass"
	assert(Lib.voxels.barrel.slots.hoops=="iron")
	var alternate:=Lib.Slots.resolve(shape.surfaces,tools.slots.bindings,Lib.materials)
	for i in alternate.size():
		assert((alternate[i]!=Lib.resolved.barrel[i])==(shape.surfaces[i].slot=="hoops"))
	var meshes:=[]
	for id in ["barrel","brass_barrel"]:
		var volume:=Volume.new()
		volume.voxel(id,Vector3.ZERO,Vector3.ONE,1,"ffffff")
		meshes.append(volume.surface.commit_to_arrays())
	assert(meshes[0][Mesh.ARRAY_VERTEX]==meshes[1][Mesh.ARRAY_VERTEX])
	assert(meshes[0][Mesh.ARRAY_TEX_UV]!=meshes[1][Mesh.ARRAY_TEX_UV])
	var old:=Lib.imported
	Lib.imported=Image.create(96,64,false,Image.FORMAT_RGBA8)
	Lib.rebuild_texture()
	var mapper=tools.mapper
	mapper.source.set_item_disabled(1,false)
	mapper.change_source(1)
	mapper.apply_region(Vector2(16,0),Vector2(32,16))
	var mapped:=Lib.Slots.resolve(shape.surfaces,Lib.Slots.bindings(shape.surfaces,{},"sample"),{"sample":mapper.region})
	for entry in mapped:
		assert(entry[0]==-1)
		for p in entry[1]:
			var px:=Lib.texture_uv(-1,Vector2(p[0],p[1]))*Vector2(Lib.GPU_SIZE)
			assert(px.x>=16.49 and px.x<32 and px.y>=128.49 and px.y<144)
	Lib.imported=old
	Lib.rebuild_texture()
	var other:=before.duplicate(true)
	other[0][1].reverse()
	var migrated:=Lib.Slots.migrate({"shapes":{"test":shape},"voxels":{"a":{"shape":"test","faces":before},"b":{"shape":"test","faces":other}}},{})
	assert(migrated.shapes.size()==2 and migrated.voxels.a.shape!=migrated.voxels.b.shape)

func check_landmarks()->void:
	const Store=preload("res://prefab_store.gd")
	var catalog:=Store.catalog()
	const Library=preload("res://voxel_library.gd")
	Library.initialize()
	for biome in ["plains","forest","desert","swamp"]:
		var settings:={"seed":417,"world_id":1,"width":1024,"depth":1024,"radius":4,"biome":biome}
		var valley:=Valley.new(settings)
		var w:=valley.world
		assert(w.landmarks==Valley.new(settings).world.landmarks)
		var rotations:={}
		for p in w.landmarks:
			var id:String=w.landmarks[p]
			var water:=w.wet(p.x,p.y)
			assert(valley.column(p.x,p.y)[0].z in [Valley.GRASS,Valley.WATER])
			assert(w.prefab(p.x,p.y,water)==id and w.prefab(p.x,p.y,water,10)==id)
			assert(w.prefab(p.x+1,p.y,water)=="")
			var turn:=w.zones.plants.facing(id,p.x,p.y,w.world_seed)
			assert(turn>=0 and turn<4)
			rotations[id]=rotations.get(id,0)|(1<<turn)
		assert(rotations.size()==3)
		for id in rotations:
			assert(rotations[id]==15 and Store.valid(catalog[id]))
			for block in catalog[id].blocks:
				assert(block.slice(3,6)==[1.0,1.0,1.0] and Library.voxels.has(block[9]))
