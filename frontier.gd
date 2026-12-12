extends Node3D

const Valley = preload("res://valley.gd")
const Volume = preload("res://volume.gd")
const Traveler = preload("res://traveler.gd")
const Scenery = preload("res://scenery.gd")
var valley:=Valley.new()
var camera:=Camera3D.new()
var party:Array[Traveler]=[]
var trail:Array[Vector3]=[]
var offsets:Array[Vector3]=[Vector3.ZERO,Vector3.ZERO,Vector3.ZERO]
var yaw:=0.0
var zoom:=5.6
var pitch:=0.48
var hud:=CanvasLayer.new()
var caption:=Label.new()
var overhead:=false
var capture:=OS.get_cmdline_user_args().has("--capture")
var started:=Time.get_ticks_msec()
var build_count:=0

var ground:=Node3D.new()
var vista:=MeshInstance3D.new()
var flight:=preload("res://flight.gd").new()
var aerial:=Camera3D.new()
var sunlight:DirectionalLight3D
var skylight:DirectionalLight3D
var tour:=-1.0
var flying:=false
var debug:=false
var respawn:=Vector3(1,0,8)
var help:=Label.new()

func _exit_tree()->void:
	valley.finish()

func set_flight(active:bool)->void:
	tour=-1
	flying=active
	if active and not vista.mesh:
		vista.mesh=preload("res://vista.gd").new().build(valley.world)
		flight.orbit(aerial,0)
	vista.visible=active
	skylight.visible=active
	sunlight.visible=not active
	ground.visible=not active
	if active: aerial.make_current()
	else: camera.make_current()
	help.text="ZQSD / WASD   Fly    RMB   Look    Space / Ctrl   Up / Down    Shift   Boost    T   Tour    F   Return    F2   HUD" if active else "ZQSD   Move    RMB   Orbit    F   Fly    T   Tour    G   Rim    B   Set camp    R   Town    F7   Stats    F2   HUD"

func return_party(p:Vector3)->void:
	var key:=Vector2i(roundi(p.x)>>4,roundi(p.z)>>4)
	if not valley.chunks.has(key):
		valley.chunks[key]=valley.sector(key)
		valley.install(key,valley.build(valley.chunks[key]))
	trail.fill(p)
	offsets.fill(Vector3.ZERO)
	for member in party: member.position=p

func rim()->void:
	var x:=valley.world.extent.x>>1
	while valley.world.profile(x,0).x==valley.Island.VOID: x-=1
	return_party(Vector3(x,valley.world.profile(x,0).x,0))
	yaw=-PI/2

const BIOMES:=["plains","forest","desert","swamp"]
var next_button:=Button.new()
var seed_label:=Label.new()
var used_seeds:Dictionary={}

func update_world_label()->void:
	used_seeds[int(valley.config.seed)]=true
	seed_label.text="World %d   •   Seed %d" % [valley.config.world_id,valley.config.seed]

func next_world()->void:
	if next_button.disabled: return
	next_button.disabled=true
	next_button.text="Loading..."
	# Let the HUD draw before replacing terrain and its worker queue.
	await get_tree().process_frame
	await get_tree().process_frame
	valley.finish()
	var settings:=valley.config.duplicate()
	settings.world_id+=1
	var value:=randi_range(1,2147483647)
	while used_seeds.has(value): value=randi_range(1,2147483647)
	settings.seed=value
	var index:=BIOMES.find(settings.biome)
	if index>=0: settings.biome=BIOMES[(index+1)%BIOMES.size()]
	valley=Valley.new(settings)
	ground.free()
	ground=Node3D.new()
	vista.mesh=null
	party.clear()
	respawn=Vector3(1,0,8)
	build_ground()
	reset()
	aim()
	set_flight(flying)
	update_world_label()
	next_button.text="Next World"
	next_button.disabled=false

func build_ground()->void:
	add_child(ground)
	valley.generate()
	valley.render(ground)
	Scenery.new().grow(ground,valley)
	for tint in ["167373","944232","405c96"]:
		var hero:=Traveler.new()
		ground.add_child(hero)
		hero.create(tint)
		party.append(hero)

func _ready()->void:
	build_ground()
	add_child(camera)
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("acd9e5")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("deeaff")
	env.ambient_light_energy=0.48
	env.fog_enabled=true
	env.fog_density=0.012
	env.fog_light_color=Color("c5e0dc")
	camera.environment=env
	camera.fov=52
	var sun:=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-50,-32,0)
	sun.shadow_enabled=true
	sun.shadow_blur=1.6
	sun.light_energy=0.36
	add_child(sun)
	sunlight=sun
	add_child(aerial)
	skylight=preload("res://atmosphere.gd").create(aerial)
	add_child(skylight)
	add_child(vista)
	set_flight(false)
	add_child(hud)
	caption.position=Vector2(26,22)
	caption.add_theme_font_size_override("font_size",22)
	caption.add_theme_constant_override("outline_size",6)
	hud.add_child(caption)
	var controls:=VBoxContainer.new()
	hud.add_child(controls)
	controls.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	controls.grow_horizontal=Control.GROW_DIRECTION_BEGIN
	controls.offset_right=-24
	controls.offset_left=-284
	controls.offset_top=22
	next_button.text="Next World"
	next_button.custom_minimum_size=Vector2(0,44)
	next_button.focus_mode=Control.FOCUS_NONE
	next_button.pressed.connect(next_world)
	controls.add_child(next_button)
	seed_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	seed_label.add_theme_constant_override("outline_size",5)
	controls.add_child(seed_label)
	var edit:=Button.new()
	edit.text="Prefab Studio   F4"
	edit.focus_mode=Control.FOCUS_NONE
	edit.pressed.connect(toggle_workshop)
	controls.add_child(edit)
	update_world_label()
	help.position=Vector2(25,get_viewport().get_visible_rect().size.y-45)
	help.add_theme_constant_override("outline_size",6)
	hud.add_child(help)
	reset()
	build_count=Volume.builds
	print("Scene ready in ",Time.get_ticks_msec()-started," ms, meshes ",build_count)
	if capture:
		if OS.get_cmdline_user_args().has("--walk"): walk()
		else: review()

func reset()->void:
	return_party(Vector3(1,0,8))
	trail.clear()
	for i in 90: trail.append(Vector3(1,0,8+i*0.05))
	for i in 3:
		offsets[i]=Vector3.ZERO
		party[i].position=trail[i*28]
		party[i].rotation.y=0
	advance(Vector2.ZERO,0.22)
	for hero in party:
		hero.rotation.y=0
		hero.swing=0
		hero.phase=0
	yaw=0.0
	pitch=0.48
	zoom=5.6
	overhead=false

const Workshop=preload("res://workshop.gd")
var workshop:Workshop
var previous_hud:=true

func toggle_workshop()->void:
	if next_button.disabled: return
	if workshop==null:
		workshop=Workshop.new()
		add_child(workshop)
		workshop.closed.connect(toggle_workshop)
	var editing:=not workshop.active
	if not editing and workshop.building: workshop.set_building(false)
	workshop.active=editing
	workshop.visible=editing
	workshop.hud.visible=editing
	if editing:
		valley.finish()
		previous_hud=hud.visible
		workshop.camera.make_current()
	else:
		if flying: aerial.make_current()
		else: camera.make_current()
	hud.visible=not editing and previous_hud
	ground.visible=not editing and not flying
	vista.visible=not editing and flying
	sunlight.visible=editing or not flying
	skylight.visible=not editing and flying

func _input(event:InputEvent)->void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode==KEY_F4:
		toggle_workshop()
		return
	if workshop and workshop.active: return
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		if flying:
			tour=-1
			flight.yaw-=event.relative.x*0.006
			flight.pitch=clampf(flight.pitch-event.relative.y*0.004,-1.55,1.55)
			return
		yaw-=event.relative.x*0.006
		pitch=clampf(pitch+event.relative.y*0.004,0.07,1.18)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index==MOUSE_BUTTON_WHEEL_UP: zoom=maxf(2.4,zoom-0.6)
		if event.button_index==MOUSE_BUTTON_WHEEL_DOWN: zoom=minf(10,zoom+0.6)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F: set_flight(not flying)
			KEY_T:
				set_flight(true)
				tour=0
			KEY_F7: debug=not debug
			KEY_G:
				if not flying: rim()
			KEY_B:
				if not flying: respawn=party[0].position
			KEY_F2: hud.visible=not hud.visible
			KEY_TAB: overhead=not overhead
			KEY_E: party[0].equipment.visible=not party[0].equipment.visible
			KEY_R:
				set_flight(false)
				reset()
			KEY_ESCAPE: get_tree().quit()

func advance(step:Vector2,dt:float)->void:
	var old:=party[0].position
	var point:=Vector2(old.x,old.z)
	for axis:Vector2 in [Vector2(step.x,0),Vector2(0,step.y)]:
		if axis!=Vector2.ZERO and valley.can_walk(point+axis,old.y): point+=axis
	if valley.abyss(point):
		return_party(respawn)
		return
	var lead:=Vector3(point.x,valley.floor_at(point,old.y),point.y)
	if lead.distance_to(trail[0])>=0.05:
		trail.push_front(lead)
		trail.pop_back()
	var index:=0
	var gap:=0.0
	for i in 3:
		while gap<i*1.35 and index<trail.size()-1:
			gap+=trail[index].distance_to(trail[index+1])
			index+=1
		var dest:=lead if i==0 else trail[index]
		# Stagger followers on wide paths, then tuck them in on stairs and ledges.
		if i>0:
			var tangent:=trail[index-1]-dest
			var side:=Vector3(-tangent.z,0,tangent.x).normalized()
			var desired:=side*(0.78 if i==1 else -0.78)
			offsets[i]=offsets[i].move_toward(desired,dt*4)
			var candidate:=dest+offsets[i]
			var probe:=Vector2(candidate.x,candidate.z)
			if valley.abyss(probe):
				dest=lead
				offsets[i]=Vector3.ZERO
			elif valley.can_walk(probe,dest.y) and is_equal_approx(valley.floor_at(probe,dest.y),dest.y):
				dest=candidate
			else:
				offsets[i]=Vector3.ZERO
		var diff:=dest-party[i].position
		if Vector2(diff.x,diff.z).length()>0.0001:
			party[i].rotation.y=atan2(-diff.x,-diff.z)
		party[i].position=dest
		party[i].stride(diff.length(),dt)

func aim()->void:
	var focus:=party[0].position+Vector3.UP*1.12
	var angle:=1.15 if overhead else pitch
	if focus.y<2 and focus.x<4.5:
		var blend:=smoothstep(2.0,5.5,absf(focus.z))
		angle=lerpf(minf(angle,0.19),angle,blend)
	var back:=Vector3(sin(yaw)*cos(angle),sin(angle),cos(yaw)*cos(angle))
	var arm:=10.0 if overhead else zoom
	# Stop the orbit before it passes through a solid terrain cell or the deck.
	for i in range(1,ceili(arm*10)):
		var p:=focus+back*i*0.1
		var kind:=valley.cell(roundi(p.x),floori(p.y),roundi(p.z))
		if kind!=Valley.AIR and (kind!=Valley.BRIDGE or p.y>=2.7):
			arm=maxf(0.65,i*0.1-0.2)
			break
	camera.position=focus+back*arm
	camera.look_at(focus)
	caption.text="%s     /     %s     •     %0.2f m" % [valley.world.zones.definition.id.to_upper(),valley.world.zones.zone_at(roundi(focus.x),roundi(focus.z)).id.replace("_"," ").to_upper(),party[0].position.y]

func _process(dt:float)->void:
	if capture or next_button.disabled or (workshop and workshop.active): return
	var horizontal:=int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_Q))
	var vertical:=int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_Z))
	var axis:=Vector2(horizontal,vertical)
	if flying:
		if axis!=Vector2.ZERO: tour=-1
		if tour>=0:
			tour=minf(1,tour+dt/flight.DURATION)
			flight.orbit(aerial,tour)
			if tour>=1: tour=-1
		else: flight.move(aerial,axis,dt)
		caption.text="ERELIA     /     %s     •     %d m" % [valley.world.zones.definition.id.to_upper(),aerial.position.y]
		return
	var pos:=party[0].position
	valley.stream([Vector2i(roundi(pos.x)>>4,roundi(pos.z)>>4)])
	var steps:=clampi(ceili(dt*35),1,6)
	for i in steps:
		advance(Vector2(horizontal,vertical).normalized().rotated(-yaw)*minf(dt*3.5/steps,0.1),dt/steps)
	aim()
	if debug:
		caption.text+="\n%d FPS   %s   %d sectors   %d jobs   %d primitives\nC N E S W   %s" % [Engine.get_frames_per_second(),pos,valley.chunks.size(),valley.pending.size(),RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),valley.samples(Vector2(pos.x,pos.z),pos.y)]

func shot(label:String)->void:
	aim()
	await RenderingServer.frame_post_draw
	var image:=get_viewport().get_texture().get_image()
	var result:=image.save_png("res://Erelia-"+label+".png")
	assert(result==OK)

func review()->void:
	hud.visible=false
	await shot("start")
	for i in 110: advance(Vector2.UP*0.1,0.03)
	assert(party[0].position.z < -2.95)
	yaw=PI+0.45
	pitch=0.24
	zoom=4.2
	await shot("under")
	reset()
	for i in 45: advance(Vector2.RIGHT*0.1,0.03)
	for i in 80: advance(Vector2.UP*0.1,0.03)
	assert(party[0].position.y==3.0)
	for i in 60: advance(Vector2.LEFT*0.1,0.03)
	assert(absf(party[0].position.x+0.5)<0.01)
	yaw=-1.05
	pitch=0.18
	zoom=3.3
	await shot("hero")
	yaw=0.65
	pitch=0.72
	zoom=9
	await shot("bridge")
	assert(Volume.builds==build_count)
	print("Crossing route passed")
	get_tree().quit()

func walk()->void:
	hud.visible=false
	var frames:Array[float]=[]
	var peak:=0
	var record:=OS.get_cmdline_user_args().has("--record")
	for i in 120:
		var before:=Time.get_ticks_usec()
		var dir:=Vector2.UP
		if i>=36 and i<72: dir=Vector2.DOWN
		if i>=72 and i<84: dir=Vector2.RIGHT
		if i>=104: dir=Vector2.LEFT
		for j in 4: advance(dir*0.1,0.03)
		if i<72:
			yaw=0.0
			pitch=0.23
		elif i<104:
			yaw=0.4
			pitch=0.6
		else:
			yaw=-1.05
			pitch=0.28
			zoom=4.5
		aim()
		await RenderingServer.frame_post_draw
		if i>=4: frames.append((Time.get_ticks_usec()-before)/1000.0)
		peak=maxi(peak,OS.get_static_memory_usage())
		if record:
			get_viewport().get_texture().get_image().save_png("res://Erelia-%03d.png"%i)
	frames.sort()
	print("Route median ms ",frames[58]," p95 ms ",frames[110]," worst ms ",frames.back()," peak tracked bytes ",peak," mesh builds ",Volume.builds)
	get_tree().quit()
