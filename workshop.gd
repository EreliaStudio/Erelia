extends Node3D
signal closed
const Store=preload("res://prefab_store.gd")
const Volume=preload("res://volume.gd")
var assets:=preload("res://asset_tabs.gd").new()
var voxel_choice:=OptionButton.new()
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
var paint:=ColorPickerButton.new()
var shapes:=OptionButton.new()
var rotate_button:Button
var turns:=0
var tools:=OptionButton.new()
var sizes:=OptionButton.new()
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
	for child in [camera,model,grid,marker,ghost,hud]: add_child(child)
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("213344")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("e8f4ff")
	env.ambient_light_energy=0.65
	camera.environment=env
	camera.fov=46
	var bg:=ColorRect.new()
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
	reload_voxels("")
	column.add_child(voxel_choice)
	var bar:=row()
	for t in ["Place","Erase","Paint","Anchor"]: tools.add_item(t)
	for s in ["1 m","0.5 m","0.25 m","0.125 m"]: sizes.add_item(s)
	sizes.select(1)
	for c in [tools,sizes,paint]:
		c.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		bar.add_child(c)
	paint.color=Color("7cbd59")
	paint.edit_alpha=false
	var parts:=row()
	for shape in ["Cube","Stairs","Slope","Slab"]: shapes.add_item(shape)
	parts.add_child(shapes)
	shapes.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	rotate_button=button(parts,"R   0°",rotate_part)
	var swatches:=row()
	for hex in ["754b32","cd9557","30694a","79ae42","f2bc46","bf5150","619bac","f3ede0"]:
		var chip:=button(swatches," ",func(): paint.color=Color(hex))
		var style:=StyleBoxFlat.new()
		style.bg_color=Color(hex)
		style.set_corner_radius_all(4)
		for state in ["normal","hover","pressed"]: chip.add_theme_stylebox_override(state,style)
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
	label("Left click   Apply tool\nRight click   Remove block\nMiddle drag   Orbit    •    Shift   Pan\nWheel   Zoom    •    1–4   Tools\nShift + R   Rotate placed stairs / slope",15)
	button(column,"Return to game    F4",leave)
	hud.add_child(confirm)
	confirm.confirmed.connect(func(): pending.call())
	refresh()
	load_item("portico")
	assets.setup(self)

func reload_voxels(id:String)->void:
	voxel_choice.clear()
	voxel_choice.add_item("Basic shapes + colour")
	for key in Volume.Library.voxels:
		voxel_choice.add_item(key)
		if key==id: voxel_choice.select(voxel_choice.item_count-1)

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
	tools.select(0)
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
	grid.position=anchor
	var cross:=[]
	for axis in [Vector3.RIGHT,Vector3.UP,Vector3.BACK]:
		cross.append_array([-axis*0.65,axis*0.65])
	for i in 32:
		for j in [i,i+1]:
			cross.append(Vector3(cos(j*TAU/32),0,sin(j*TAU/32))*0.36)
	marker.mesh=lines(cross,Color("ffb821"),true)
	marker.position=anchor
	ghost.visible=false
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
	var side:=pow(0.5,sizes.selected)
	var size:=Vector3.ONE*side
	if shapes.selected==3 and voxel_choice.selected==0: size.y*=0.5
	if index<0:
		var hit:Variant=Plane(Vector3.UP,anchor.y).intersects_ray(origin,ray)
		if hit==null: return {}
		point=hit
		if ray.y>0: normal=Vector3.DOWN
	var center:=point.snapped(Vector3.ONE*side)
	var axis:=normal.abs().max_axis_index()
	center[axis]=point[axis]+normal[axis]*size[axis]*0.5
	if index>=0:
		var bounds:=box(blocks[index])
		for i in 3:
			if i!=axis and bounds.size[i]<=side: center[i]=bounds.get_center()[i]
	var b:=[center.x,center.y,center.z,size.x,size.y,size.z,paint.color.to_html(false),shapes.selected,turns]
	if voxel_choice.selected>0:
		b[6]="ffffff"
		b[7]=0
		b.append(voxel_choice.get_item_text(voxel_choice.selected))
	return {"index":index,"point":point.snapped(Vector3.ONE*side*0.5),"block":b}

func apply_hit(hit:Dictionary,mode:int)->void:
	if hit.is_empty(): return
	var index:int=hit.index
	if mode in [1,2] and index<0: return
	if mode==0:
		if blocks.size()>=8192: return
		var proposed:=box(hit.block).grow(-0.0001)
		for b in blocks:
			if box(b).intersects(proposed): return
	remember()
	match mode:
		0: blocks.append(hit.block)
		1: blocks.remove_at(index)
		2: blocks[index][6]=paint.color.to_html(false)
		3: anchor=hit.point
	rebuild()

func preview(pos:Vector2)->void:
	var hit:=pick(pos)
	ghost.visible=false
	if hit.is_empty(): return
	var b:Array=hit.block
	if tools.selected in [1,2]:
		if hit.index<0: return
		b=blocks[hit.index]
	var v:=Volume.new()
	var bounds:=box(b)
	if tools.selected==3: v.block(hit.point,Vector3.ONE*0.14,"ffb821")
	else: Store.draw_shape(v,bounds.get_center(),bounds.size*1.012,"ff5555" if tools.selected==1 else "63e7ef",Store.shape(b),Store.turns(b),voxel_name(b))
	ghost.mesh=v.surface.commit()
	ghost.visible=true

func rotate_part()->void:
	turns=(turns+1)%4
	rotate_button.text="R   %d°"%(90*turns)
	preview(get_viewport().get_mouse_position())

func _input(event:InputEvent)->void:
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
	if event is InputEventKey and event.pressed and not event.echo:
		if get_viewport().gui_get_focus_owner() is LineEdit: return
		if event.keycode==KEY_R:
			if event.shift_pressed:
				var hit:=pick(get_viewport().get_mouse_position())
				if not hit.is_empty() and hit.index>=0:
					var b:Array=blocks[hit.index]
					if Store.shape(b) in [1,2] or b.size()==10:
						remember()
						b[8]=(Store.turns(b)+1)%4
						rebuild()
			else: rotate_part()
		if event.keycode>=KEY_1 and event.keycode<=KEY_4: tools.select(event.keycode-KEY_1)
		if event.ctrl_pressed and event.keycode==KEY_Z: restore(history,future)
		if event.ctrl_pressed and event.keycode==KEY_Y: restore(future,history)
		if event.ctrl_pressed and event.keycode==KEY_S: save()
	if event is InputEventMouseMotion:
		if event.button_mask&MOUSE_BUTTON_MASK_MIDDLE:
			if event.shift_pressed:
				focus+=camera.basis*Vector3(-event.relative.x,event.relative.y,0)*distance/800.0
			else:
				yaw-=event.relative.x*0.008
				pitch=clampf(pitch+event.relative.y*0.008,-1.5,1.5)
			orient()
		preview(event.position)
	if event is InputEventMouseButton and event.pressed:
		get_viewport().gui_release_focus()
		match event.button_index:
			MOUSE_BUTTON_LEFT: apply_hit(pick(event.position),tools.selected)
			MOUSE_BUTTON_RIGHT: apply_hit(pick(event.position),1)
			MOUSE_BUTTON_WHEEL_UP: distance=maxf(0.4,distance*0.87)
			MOUSE_BUTTON_WHEEL_DOWN: distance=minf(150,distance/0.87)
		orient()
		preview(event.position)
