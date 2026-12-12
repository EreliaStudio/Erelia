extends Node3D
signal closed
const Store=preload("res://prefab_store.gd")
const Volume=preload("res://volume.gd")
var assets:=preload("res://asset_tabs.gd").new()
var palette:=preload("res://creative_palette.gd").new()
var background:=ColorRect.new()
var building:=false
var last_preview:=[]
var held:=0
var delay:=0.0
var outline:=MeshInstance3D.new()
var corner:Variant
var region:=[]
var clipboard:=[]
var camera:=Camera3D.new()
var model:=MeshInstance3D.new()
var grid:=MeshInstance3D.new()
var marker:=MeshInstance3D.new()
var ghost:=MeshInstance3D.new()
var hud:=CanvasLayer.new()
var column:=VBoxContainer.new()
var library:=OptionButton.new()
var title:=LineEdit.new()
var random_yaw:=CheckBox.new()
var solid:=CheckBox.new()
var turns:=0
var message:=Label.new()
var coords:Array[SpinBox]=[]
var catalog:Dictionary={}
var blocks:Array=[]
var anchor:=Vector3.ZERO
var focus:=Vector3(0,1,0)
var yaw:=0.65
var pitch:=0.42
var distance:=9.0
var history:Array=[]
var future:Array=[]
var changed:=false
var confirm:=ConfirmationDialog.new()
var pending:Callable
var active:=false

func button(parent:Control,text:String,action:Callable)->Button:
	var b:=Button.new()
	b.text=text
	b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	b.focus_mode=Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b

func row()->HBoxContainer:
	var r:=HBoxContainer.new()
	column.add_child(r)
	return r

func label(text:String,size:=15)->void:
	var l:=Label.new()
	l.text=text
	l.add_theme_font_size_override("font_size",size)
	l.add_theme_color_override("font_color",Color("9ddbd4"))
	column.add_child(l)

func _ready()->void:
	for child in [camera,model,grid,marker,ghost,outline,hud]: add_child(child)
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("213344")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("e8f4ff")
	env.ambient_light_energy=0.65
	camera.environment=env
	camera.fov=46
	var translucent:=StandardMaterial3D.new()
	translucent.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	translucent.albedo_color=Color(0.3,1,0.95,0.32)
	ghost.material_override=translucent
	var bg:=background
	bg.color=Color("101c29")
	bg.size=Vector2(324,720)
	hud.add_child(bg)
	column.position=Vector2(18,14)
	column.custom_minimum_size.x=288
	column.add_theme_constant_override("separation",4)
	hud.add_child(column)
	label("ERELIA   /   Prefab Studio",22)
	var files:=row()
	files.add_child(library)
	library.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	library.fit_to_longest_item=false
	button(files,"Open",func(): request_load(library.get_item_text(library.selected)))
	button(files,"New",func(): request_load(""))
	title.placeholder_text="Prefab ID"
	title.max_length=64
	title.text_changed.connect(func(_value): changed=true)
	column.add_child(title)
	solid.text="Block the anchor cell"
	column.add_child(solid)
	random_yaw.text="Random quarter-turn on spawn"
	column.add_child(random_yaw)
	random_yaw.toggled.connect(func(_value): changed=true)
	solid.toggled.connect(func(_value): changed=true)
	label("BUILD    /    E to enter or leave",17)
	label("ZQSD   Fly      Space / Shift   Up / down\nCtrl   Boost      Mouse   Look around\n1–9   Slots      Wheel   Cycle\nRight   Place      Left   Break\nMiddle   Pick voxel      R   Turn\nShift + R   Turn placed voxel\nA   Anchor      G   Toggle grid",15)
	label("ANCHOR   •   X            Y            Z")
	var axes:=row()
	for i in 3:
		var spin:=SpinBox.new()
		spin.min_value=-999
		spin.max_value=999
		spin.step=0.001
		spin.custom_minimum_size.x=92
		spin.value_changed.connect(change_axis.bind(i))
		axes.add_child(spin)
		coords.append(spin)
	var edit:=row()
	button(edit,"Undo",func(): restore(history,future))
	button(edit,"Redo",func(): restore(future,history))
	button(edit,"Frame",frame)
	var disk:=row()
	button(disk,"Save prefab",save)
	button(disk,"Open folder",open_folder)
	message.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	message.custom_minimum_size=Vector2(284,48)
	column.add_child(message)
	label("B   Mark two corners     F   Fill\nCtrl+C / Ctrl+V   Copy / paste\nEsc   Return to inventory",15)
	button(column,"Return to game    F4",leave)
	hud.add_child(confirm)
	confirm.confirmed.connect(func(): pending.call())
	refresh()
	load_item("portico")
	hud.add_child(palette)
	palette.setup(self)
	assets.setup(self)

func reload_voxels(id:String)->void:
	palette.assign(palette.active,id)

func set_building(enabled:bool)->void:
	building=enabled
	held=0
	get_viewport().gui_release_focus()
	Input.mouse_mode=Input.MOUSE_MODE_CAPTURED if enabled else Input.MOUSE_MODE_VISIBLE
	background.visible=not enabled
	column.visible=not enabled and assets.tabs.current_tab==5
	assets.tabs.visible=not enabled
	palette.panel.visible=not enabled
	palette.cross.visible=enabled
	ghost.visible=false
	outline.visible=false
	camera.h_offset=0
	if enabled: camera.rotation=Vector3(-pitch,yaw,0)
	last_preview.clear()
	palette.update_caption()

func voxel_name(b:Array)->String:
	return b[9] if b.size()==10 else ""

func refresh()->void:
	catalog=Store.catalog()
	library.clear()
	for id in catalog: library.add_item(id)

func ask(text:String,action:Callable)->void:
	pending=action
	confirm.dialog_text=text
	confirm.popup_centered()

func request_load(id:String)->void:
	if changed: ask("Discard unsaved edits?",load_item.bind(id))
	else: load_item(id)

func load_item(id:String)->void:
	var data:Dictionary=catalog.get(id,{"blocks":[],"solid":true})
	title.text=id
	for i in library.item_count:
		if library.get_item_text(i)==id: library.select(i)
	blocks=data.blocks.duplicate(true)
	anchor=Store.anchor(data)
	solid.button_pressed=data.solid
	random_yaw.button_pressed=data.get("random_yaw",false)
	history.clear()
	future.clear()
	changed=false
	corner=null
	region.clear()
	frame()
	rebuild()

func save()->void:
	var id:=title.text.strip_edges()
	if not Store.valid_id(id):
		message.text="Use a lowercase ID, e.g. willow_02."
		return
	if blocks.is_empty():
		message.text="Place at least one block."
		return
	if catalog.has(id): ask("Replace the local version of "+id+"?",write.bind(id))
	else: write(id)

func write(id:String)->void:
	var err:=Store.save(id,{"blocks":blocks,"solid":solid.button_pressed,"random_yaw":random_yaw.button_pressed,"anchor":[anchor.x,anchor.y,anchor.z]})
	if err!=OK:
		message.text=error_string(err)
		return
	refresh()
	for i in library.item_count:
		if library.get_item_text(i)==id: library.select(i)
	changed=false
	message.text="Saved "+id+".json. Use Next World to reload the catalog."

func open_folder()->void:
	DirAccess.make_dir_recursive_absolute(Store.DIR)
	OS.shell_open(ProjectSettings.globalize_path(Store.DIR))

func leave()->void:
	closed.emit()

func snapshot()->Array:
	return [blocks.duplicate(true),anchor]

func remember()->void:
	history.append(snapshot())
	if history.size()>48: history.pop_front()
	future.clear()
	changed=true

func restore(source:Array,target:Array)->void:
	if source.is_empty(): return
	target.append(snapshot())
	var state:Array=source.pop_back()
	blocks=state[0]
	anchor=state[1]
	changed=true
	rebuild()

func change_axis(value:float,axis:int)->void:
	remember()
	anchor[axis]=value
	rebuild()

func box(b:Array)->AABB:
	var size:=Vector3(b[3],b[4],b[5])
	return AABB(Vector3(b[0],b[1],b[2])-size/2,size)

func frame()->void:
	var bounds:=AABB(anchor,Vector3.ZERO)
	for b in blocks: bounds=bounds.merge(box(b))
	focus=bounds.get_center()
	distance=maxf(5,bounds.size.length()*1.55)
	orient()

func orient()->void:
	camera.position=focus+Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*distance
	camera.look_at(focus)
	camera.h_offset=distance*0.09 if assets.tabs.current_tab==2 else -distance*0.19

func lines(points:Array,color:Color,overlay:=false)->ImmediateMesh:
	var mesh:=ImmediateMesh.new()
	var mat:=StandardMaterial3D.new()
	mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color=color
	mat.no_depth_test=overlay
	mat.render_priority=10 if overlay else 0
	mesh.surface_begin(Mesh.PRIMITIVE_LINES,mat)
	for p in points: mesh.surface_add_vertex(p)
	mesh.surface_end()
	return mesh

func rebuild()->void:
	for i in 3: coords[i].set_value_no_signal(anchor[i])
	var v:=Volume.new()
	for b in blocks:
		var bounds:=box(b)
		Store.draw_shape(v,bounds.get_center(),bounds.size,b[6],Store.shape(b),Store.turns(b),voxel_name(b))
	model.mesh=null if blocks.is_empty() else v.surface.commit()
	var pts:=[]
	for i in range(-12,13):
		pts.append_array([Vector3(i,0,-12),Vector3(i,0,12),Vector3(-12,0,i),Vector3(12,0,i)])
	grid.mesh=lines(pts,Color("4a6474"))
	grid.position=Vector3(0.5,0,0.5)
	last_preview.clear()
	var cross:=[]
	for axis in [Vector3.RIGHT,Vector3.UP,Vector3.BACK]:
		cross.append_array([-axis*0.65,axis*0.65])
	for i in 32:
		for j in [i,i+1]:
			cross.append(Vector3(cos(j*TAU/32),0,sin(j*TAU/32))*0.36)
	marker.mesh=lines(cross,Color("ffb821"),true)
	marker.position=anchor
	ghost.visible=false
	if palette.is_inside_tree(): palette.update_caption()
	message.text="%d blocks   •   Grid at anchor height"%blocks.size()

func pick(pos:Vector2)->Dictionary:
	var origin:=camera.project_ray_origin(pos)
	var ray:=camera.project_ray_normal(pos)
	var best:=INF
	var index:=-1
	var point:=Vector3.ZERO
	var normal:=Vector3.UP
	for i in blocks.size():
		var bounds:=box(blocks[i])
		var hit:Variant=bounds.intersects_ray(origin,ray)
		if hit==null: continue
		var d:=origin.distance_squared_to(hit)
		if d>=best: continue
		best=d
		index=i
		point=hit
		var local:Vector3=(point-bounds.get_center())/bounds.size
		var axis:=local.abs().max_axis_index()
		normal=Vector3.ZERO
		normal[axis]=signf(local[axis])
	if index<0:
		var hit:Variant=Plane(Vector3.UP,0).intersects_ray(origin,ray)
		if hit==null or origin.distance_to(hit)>96: return {}
		point=hit
		if ray.y>0: normal=Vector3.DOWN
	var cell:Vector3=(point+normal*0.0001-Vector3.UP*0.5).round()
	if index>=0:
		var bounds:=box(blocks[index])
		var axis:=normal.abs().max_axis_index()
		var edge:=bounds.get_center()[axis]+normal[axis]*(bounds.size[axis]+1)*0.5
		var offset:=0.5 if axis==1 else 0.0
		cell[axis]=ceilf(edge-offset-0.0001) if normal[axis]>0 else floorf(edge-offset+0.0001)
	return {"index":index,"point":point.snapped(Vector3.ONE*0.5),"block":unit(cell)}

func unit(cell:Vector3)->Array:
	return [cell.x,cell.y+0.5,cell.z,1,1,1,"ffffff",0,turns,palette.ids[palette.active]]

func apply_hit(hit:Dictionary,mode:int)->void:
	if hit.is_empty(): return
	var index:int=hit.index
	if mode==1 and index<0: return
	if mode==0:
		if blocks.size()>=8192: return
		var proposed:=box(hit.block).grow(-0.0001)
		for b in blocks:
			if box(b).intersects(proposed): return
	remember()
	match mode:
		0: blocks.append(hit.block)
		1: blocks.remove_at(index)
		3: anchor=hit.point
	rebuild()

func target()->Dictionary:
	return pick(get_viewport().get_visible_rect().size*0.5)

func preview()->void:
	var state:=[camera.global_transform,turns,palette.ids[palette.active]]
	if state==last_preview: return
	last_preview=state
	var hit:=target()
	ghost.visible=false
	outline.visible=false
	if hit.is_empty(): return
	if hit.index>=0:
		var bounds:=box(blocks[hit.index]).grow(0.005)
		var points:=[]
		for i in 8:
			for mask in [1,2,4]:
				if not i&mask: points.append_array([bounds.get_endpoint(i),bounds.get_endpoint(i|mask)])
		outline.mesh=lines(points,Color("ffd777"))
		outline.visible=true
	var b:Array=hit.block
	var v:=Volume.new()
	v.voxel(b[9],box(b).get_center(),Vector3.ONE,turns,"ffffff")
	ghost.mesh=v.surface.commit()
	ghost.visible=true

func rotate_part()->void:
	turns=(turns+1)%4
	palette.update_caption()

func _input(event:InputEvent)->void:
	if active and assets.tabs.current_tab==5 and not confirm.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode==KEY_ESCAPE or (event.keycode==KEY_E and not get_viewport().gui_get_focus_owner() is LineEdit):
				set_building(not building if event.keycode==KEY_E else false)
				get_viewport().set_input_as_handled()
				return
		if building and not (event is InputEventKey and event.keycode==KEY_F4):
			build_input(event)
			get_viewport().set_input_as_handled()
			return
	if active and event is InputEventMouseButton and event.button_index==1 and not event.pressed and assets.sketch.pulling:
		assets.finish_pull()

func _unhandled_input(event:InputEvent)->void:
	if not active: return
	if assets.tabs.current_tab!=5:
		if assets.tabs.current_tab==0: assets.pointer(event)
		if assets.tabs.current_tab==2 and event is InputEventMouseButton and event.pressed and event.button_index==1: assets.pick_face(event.position)
		assets.handles.queue_redraw()
		if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_MIDDLE:
			yaw-=event.relative.x*0.008
			pitch=clampf(pitch+event.relative.y*0.008,-1.5,1.5)
			orient()
		if event is InputEventMouseButton and event.pressed:
			if event.button_index==MOUSE_BUTTON_WHEEL_UP: distance=maxf(0.5,distance/1.1)
			if event.button_index==MOUSE_BUTTON_WHEEL_DOWN: distance=minf(12,distance*1.1)
			orient()
		return

func build_input(event:InputEvent)->void:
	if event is InputEventMouseMotion:
		yaw-=event.relative.x*0.003
		pitch=clampf(pitch+event.relative.y*0.003,-1.55,1.55)
		camera.rotation=Vector3(-pitch,yaw,0)
	if event is InputEventMouseButton:
		if not event.pressed:
			if event.button_index==held: held=0
			return
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: palette.select(palette.active-1)
			MOUSE_BUTTON_WHEEL_DOWN: palette.select(palette.active+1)
			MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT:
				held=event.button_index
				apply_hit(target(),1 if held==1 else 0)
				delay=0.36
			MOUSE_BUTTON_MIDDLE: sample(target())
	if not event is InputEventKey or not event.pressed or event.echo: return
	if event.keycode>=KEY_1 and event.keycode<=KEY_9:
		palette.select(event.keycode-KEY_1)
	if event.ctrl_pressed:
		match event.keycode:
			KEY_Z: restore(history,future)
			KEY_Y: restore(future,history)
			KEY_S:
				set_building(false)
				save()
			KEY_C: copy_region()
			KEY_V:
				var hit:=target()
				if not hit.is_empty(): stamp(box(hit.block).get_center(),clipboard)
		return
	match event.keycode:
		KEY_G: grid.visible=not grid.visible
		KEY_A: apply_hit(target(),3)
		KEY_B: mark(target())
		KEY_F: fill_region()
		KEY_R:
			if not event.shift_pressed: rotate_part()
			else:
				var hit:=target()
				if not hit.is_empty() and hit.index>=0:
					var b:Array=blocks[hit.index]
					if b.size()>=9:
						remember()
						b[8]=(Store.turns(b)+1)%4
						rebuild()

func sample(hit:Dictionary)->void:
	if hit.is_empty() or hit.index<0: return
	var b:Array=blocks[hit.index]
	var id:=voxel_name(b)
	if id=="": id=["brick","stone_stairs","slope","slab"][Store.shape(b)]
	if not Volume.Library.voxels.has(id): return
	turns=Store.turns(b)
	palette.assign(palette.active,id)

func _process(delta:float)->void:
	if not active or not building: return
	if not get_window().has_focus():
		held=0
		return
	var right:=int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_Q))
	var up:=int(Input.is_key_pressed(KEY_SPACE))-int(Input.is_key_pressed(KEY_SHIFT))
	var back:=int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_Z))
	var move:=camera.basis*Vector3(right,0,back)+Vector3.UP*up
	camera.position+=move.normalized()*delta*(15 if Input.is_key_pressed(KEY_CTRL) else 5)
	if held and not Input.is_mouse_button_pressed(held): held=0
	if held:
		delay-=delta
		if delay<=0:
			apply_hit(target(),1 if held==1 else 0)
			delay=0.15
	preview()

func mark(hit:Dictionary)->void:
	if hit.is_empty(): return
	var pos:=box(blocks[hit.index] if hit.index>=0 else hit.block).get_center()
	var cell:=Vector3i((pos-Vector3.UP*0.5).round())
	if corner==null:
		corner=cell
		region.clear()
		palette.caption.text="First corner %s    •    B to set opposite corner"%cell
	else:
		region=[cell.min(corner),cell.max(corner)]
		corner=null
		palette.caption.text="Selection %s    •    F fill    Ctrl+C copy"%(region[1]-region[0]+Vector3i.ONE)

func copy_region()->void:
	if region.is_empty(): return
	clipboard.clear()
	for b in blocks:
		if b.size()!=10 or box(b).size!=Vector3.ONE: continue
		var cell:=Vector3i((box(b).get_center()-Vector3.UP*0.5).round())
		if cell.clamp(region[0],region[1])!=cell: continue
		var item:Array=b.duplicate()
		var offset:Vector3i=cell-region[0]
		for axis in 3: item[axis]=offset[axis]
		clipboard.append(item)
	palette.caption.text="Copied %d catalog voxels    •    Ctrl+V paste"%clipboard.size()

func fill_region()->void:
	if region.is_empty(): return
	var extent:Vector3i=region[1]-region[0]+Vector3i.ONE
	if extent.x*extent.y*extent.z>8192:
		palette.caption.text="Selection exceeds 8192 cells"
		return
	var items:=[]
	for x in extent.x:
		for y in extent.y:
			for z in extent.z: items.append(unit(Vector3(x,y,z)))
	stamp(Vector3(region[0]),items)

func stamp(origin:Vector3,items:Array)->void:
	var occupied:={}
	var legacy:=[]
	for b in blocks:
		if box(b).size==Vector3.ONE and (box(b).get_center()-Vector3.UP*0.5).round()==box(b).get_center()-Vector3.UP*0.5:
			occupied[box(b).get_center()]=true
		else: legacy.append(box(b))
	var additions:=[]
	for item in items:
		var b:Array=item.duplicate()
		for axis in 3: b[axis]+=origin[axis]
		var bounds:=box(b)
		if occupied.has(bounds.get_center()): continue
		if legacy.any(func(other): return other.intersects(bounds.grow(-0.0001))): continue
		occupied[bounds.get_center()]=true
		additions.append(b)
	if blocks.size()+additions.size()>8192:
		palette.caption.text="Prefab exceeds 8192 cells"
		return
	if additions.is_empty(): return
	remember()
	blocks.append_array(additions)
	rebuild()
