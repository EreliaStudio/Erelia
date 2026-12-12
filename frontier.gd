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

func _ready()->void:
	valley.generate()
	valley.render(self)
	Scenery.new().grow(self,valley)
	for tint in ["167373","944232","405c96"]:
		var hero:=Traveler.new()
		add_child(hero)
		hero.create(tint)
		party.append(hero)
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
	add_child(hud)
	caption.position=Vector2(26,22)
	caption.add_theme_font_size_override("font_size",22)
	caption.add_theme_constant_override("outline_size",6)
	hud.add_child(caption)
	var help:=Label.new()
	help.text="ZQSD / WASD   Move      RMB   Orbit      Wheel   Zoom      Tab   Overview      E   Gear      R   Reset      F2   HUD"
	help.position=Vector2(25,667)
	help.add_theme_constant_override("outline_size",6)
	hud.add_child(help)
	reset()
	build_count=Volume.builds
	print("Scene ready in ",Time.get_ticks_msec()-started," ms, meshes ",build_count)
	if capture:
		if OS.get_cmdline_user_args().has("--walk"): walk()
		else: review()

func reset()->void:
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

func _input(event:InputEvent)->void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		yaw-=event.relative.x*0.006
		pitch=clampf(pitch+event.relative.y*0.004,0.07,1.18)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index==MOUSE_BUTTON_WHEEL_UP: zoom=maxf(2.4,zoom-0.6)
		if event.button_index==MOUSE_BUTTON_WHEEL_DOWN: zoom=minf(10,zoom+0.6)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F2: hud.visible=not hud.visible
			KEY_TAB: overhead=not overhead
			KEY_E: party[0].equipment.visible=not party[0].equipment.visible
			KEY_R: reset()
			KEY_ESCAPE: get_tree().quit()

func advance(step:Vector2,dt:float)->void:
	var old:=party[0].position
	var point:=Vector2(old.x,old.z)
	for axis:Vector2 in [Vector2(step.x,0),Vector2(0,step.y)]:
		if axis!=Vector2.ZERO and valley.can_walk(point+axis,old.y): point+=axis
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
			if valley.can_walk(probe,dest.y) and is_equal_approx(valley.floor_at(probe,dest.y),dest.y):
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
	caption.text="ERELIA     /     RIVER CROSSING     •     %0.2f m" % party[0].position.y

func _process(dt:float)->void:
	if capture: return
	var horizontal:=int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_Q))
	var vertical:=int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_Z))
	var steps:=clampi(ceili(dt*35),1,6)
	for i in steps:
		advance(Vector2(horizontal,vertical).normalized().rotated(-yaw)*minf(dt*3.5/steps,0.1),dt/steps)
	aim()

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
	for i in 84:
		var before:=Time.get_ticks_usec()
		var dir:=Vector2.UP
		if i==36: reset()
		if i>=36 and i<48: dir=Vector2.RIGHT
		if i>=68: dir=Vector2.LEFT
		for j in 4: advance(dir*0.1,0.03)
		if i<36:
			yaw=0.0
			pitch=0.23
		elif i<68:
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
	print("Route median ms ",frames[40]," p95 ms ",frames[75]," peak tracked bytes ",peak," mesh builds ",Volume.builds)
	get_tree().quit()
