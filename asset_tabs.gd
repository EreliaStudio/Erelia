extends RefCounted
const Lib=preload("res://voxel_library.gd")
const Volume=preload("res://volume.gd")
const Store=preload("res://prefab_store.gd")
var host
var tabs:=TabBar.new()
var panels:Array[VBoxContainer]=[]
var canvas:=Control.new()
var slice:=SpinBox.new()
var layer:=OptionButton.new()
var brush:=OptionButton.new()
var shape_id:=LineEdit.new()
var shape_list:=OptionButton.new()
var voxel_shapes:=OptionButton.new()
var voxel_list:=OptionButton.new()
var voxel_id:=LineEdit.new()
var face:=OptionButton.new()
var rotation:=OptionButton.new()
var tile:=SpinBox.new()
var tile_id:=SpinBox.new()
var picker:=ColorPickerButton.new()
var size_fields:Array[SpinBox]=[]
var ratio:=SpinBox.new()
var cells:=[{},{}]
var faces:=[1,1,1,1,1,1]
var undo:=[]
var redo:=[]
var status:=Label.new()
var draft:Image
var sheet_view:=TextureRect.new()
var stroke:=false
var last_pixel:=Vector2i(-1,-1)
var sprite_history:=[]
var panel:VBoxContainer

func row()->HBoxContainer:
	var r:=HBoxContainer.new()
	panel.add_child(r)
	return r

func option(parent:Control,o:OptionButton,names:Array)->void:
	parent.add_child(o)
	o.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	o.fit_to_longest_item=false
	for text in names: o.add_item(text)

func field(parent:Control,spin:SpinBox,lo:int,hi:int,value:int)->void:
	spin.min_value=lo
	spin.max_value=hi
	spin.value=value
	spin.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(spin)

func note(text:String)->void:
	var l:=Label.new()
	l.text=text
	l.add_theme_font_size_override("font_size",14)
	l.add_theme_color_override("font_color",Color("a7ded9"))
	panel.add_child(l)

func setup(owner)->void:
	host=owner
	Lib.initialize()
	for name in ["Shapes","Spritesheet","Voxels","Prefabs"]: tabs.add_tab(name)
	tabs.position=Vector2(334,12)
	tabs.size=Vector2(600,40)
	host.hud.add_child(tabs)
	for i in 3:
		panel=VBoxContainer.new()
		panel.position=Vector2(14,12)
		panel.custom_minimum_size.x=294
		panel.add_theme_constant_override("separation",5)
		host.hud.add_child(panel)
		panels.append(panel)
	panel=panels[0]
	note("SHAPE    /    1 × 1 × 1 m")
	var r:=row()
	option(r,shape_list,Lib.shapes.keys())
	host.button(r,"Load",func(): load_shape(selected(shape_list)))
	host.button(r,"New",func(): load_shape(""))
	panel.add_child(shape_id)
	shape_id.placeholder_text="Shape ID"
	option(panel,layer,["Visual geometry","Collision geometry"])
	layer.item_selected.connect(func(_i): refresh())
	note("Horizontal slice   •   Y   0–15")
	r=row()
	field(r,slice,0,15,0)
	slice.value_changed.connect(func(_v): refresh())
	host.button(r,"Copy up",copy_up)
	host.button(r,"Clear",clear_layer)
	var gap:=Control.new()
	gap.custom_minimum_size.y=202
	panel.add_child(gap)
	note("Origin X / Y / Z    then    size X / Y / Z")
	for i in 2:
		r=row()
		for j in 3:
			var spin:=SpinBox.new()
			field(r,spin,i,16 if i else 15,0 if i==0 else 16)
			size_fields.append(spin)
	r=row()
	option(r,brush,["Box","Cylinder"])
	field(r,ratio,0,100,100)
	ratio.suffix="% top"
	ratio.tooltip_text="Top diameter as a percentage of the base"
	r=row()
	host.button(r,"Add",func(): stamp(false))
	host.button(r,"Cut",func(): stamp(true))
	host.button(r,"Undo",func(): restore(undo,redo))
	host.button(r,"Redo",func(): restore(redo,undo))
	r=row()
	host.button(r,"Visual → collision",copy_collision)
	host.button(r,"Save shape",save_shape)
	panel=panels[1]
	note("SPRITESHEET    /    8 × 8 tiles")
	sheet_view.custom_minimum_size=Vector2(256,256)
	sheet_view.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	sheet_view.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
	sheet_view.gui_input.connect(choose_tile)
	panel.add_child(sheet_view)
	note("Tile 0 is shared by legacy blocks")
	field(panel,tile_id,0,63,1)
	tile_id.value_changed.connect(func(_v): refresh())
	picker.color=Color("69cdb1")
	picker.edit_alpha=false
	picker.custom_minimum_size.y=38
	panel.add_child(picker)
	r=row()
	host.button(r,"Fill",fill_tile)
	host.button(r,"Undo",undo_sprite)
	host.button(r,"Save atlas",save_sheet)
	note("Left drag   Paint pixels\nRight click   Sample colour\nSelect a tile in the sheet above.")
	panel=panels[2]
	note("VOXEL    /    Catalog")
	r=row()
	option(r,voxel_list,Lib.voxels.keys())
	host.button(r,"Load",func(): load_voxel(selected(voxel_list)))
	panel.add_child(voxel_id)
	voxel_id.placeholder_text="Voxel ID"
	note("Shape")
	option(panel,voxel_shapes,Lib.shapes.keys())
	voxel_shapes.item_selected.connect(func(_i): refresh())
	note("Local face")
	option(panel,face,["North  −Z","South  +Z","West  −X","East  +X","Top  +Y","Bottom  −Y"])
	face.item_selected.connect(func(_i): sync_face())
	note("Sprite index    /    UV rotation")
	r=row()
	field(r,tile,0,63,1)
	option(r,rotation,["0°","90°","180°","270°"])
	tile.value_changed.connect(func(_v): set_face())
	rotation.item_selected.connect(func(_v): set_face())
	var sheet:=TextureRect.new()
	sheet.custom_minimum_size=Vector2(256,256)
	sheet.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
	sheet.texture=Lib.texture
	sheet.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	sheet.gui_input.connect(func(event): select_pixel_tile(event,sheet,tile))
	panel.add_child(sheet)
	host.button(panel,"Apply to all faces",all_faces)
	host.button(panel,"Save voxel",save_voxel)
	note("Edit the ID to create a variant.")
	canvas.draw.connect(draw_canvas)
	canvas.gui_input.connect(paint_canvas)
	host.hud.add_child(canvas)
	status.position=Vector2(15,646)
	status.size=Vector2(294,68)
	status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	status.mouse_filter=Control.MOUSE_FILTER_IGNORE
	host.hud.add_child(status)
	draft=Lib.atlas.duplicate()
	sheet_view.texture=ImageTexture.create_from_image(draft)
	load_shape("column_base")
	load_voxel("brick")
	tabs.current_tab=3
	tabs.tab_changed.connect(switch)
	switch(3)

func selected(list:OptionButton)->String:
	return list.get_item_text(list.selected)

func select_id(list:OptionButton,id:String)->void:
	for i in list.item_count:
		if list.get_item_text(i)==id:
			list.select(i)
			return
	list.add_item(id)
	list.select(list.item_count-1)

func switch(index:int)->void:
	for i in 3: panels[i].visible=i==index
	host.column.visible=index==3
	status.visible=index!=3
	host.grid.visible=index==3
	host.marker.visible=index==3
	host.model.visible=index!=1
	host.ghost.visible=false
	canvas.visible=index<2
	canvas.position=Vector2(65,207) if index==0 else Vector2(525,118)
	canvas.size=Vector2.ONE*(192 if index==0 else 480)
	status.text=""
	if index==3:
		host.frame()
		host.rebuild()
	else:
		host.focus=Vector3.ZERO
		host.distance=2.65
		host.orient()
		refresh()

func load_shape(id:String)->void:
	shape_id.text=id
	if id!="": select_id(shape_list,id)
	cells=[{},{}]
	if id!="":
		for n in Lib.shapes[id].visual: cells[0][n]=true
		for n in Lib.shapes[id].collision: cells[1][n]=true
	undo.clear()
	redo.clear()
	refresh()

func remember()->void:
	undo.append(cells.duplicate(true))
	if undo.size()>32: undo.pop_front()
	redo.clear()

func restore(source:Array,target:Array)->void:
	if source.is_empty(): return
	target.append(cells.duplicate(true))
	cells=source.pop_back()
	refresh()

func copy_collision()->void:
	remember()
	cells[1]=cells[0].duplicate()
	layer.select(1)
	refresh()

func clear_layer()->void:
	remember()
	cells[layer.selected].clear()
	refresh()

func copy_up()->void:
	if slice.value>=15: return
	remember()
	var values:Dictionary=cells[layer.selected]
	for i in 256:
		var k:=i+int(slice.value)*256
		if values.has(k): values[k+256]=true
		else: values.erase(k+256)
	slice.value+=1

func stamp(subtract:bool)->void:
	remember()
	var start:=Vector3i.ZERO
	var extent:=Vector3i.ZERO
	for i in 3:
		start[i]=int(size_fields[i].value)
		extent[i]=int(size_fields[i+3].value)
	Lib.stamp(cells[layer.selected],start,extent,brush.selected==1,ratio.value/100.0,subtract)
	refresh()

func save_shape()->void:
	var id:=shape_id.text
	if not Store.valid_id(id) or cells[0].is_empty():
		status.text="Enter a lowercase ID and add visual geometry."
		return
	Lib.shapes[id]={"visual":cells[0].keys(),"collision":cells[1].keys()}
	Lib.bake(id)
	select_id(shape_list,id)
	select_id(voxel_shapes,id)
	status.text="Saved shape "+id if Lib.save()==OK else "Could not write shape."

func refresh()->void:
	canvas.queue_redraw()
	var v:=Volume.new()
	match tabs.current_tab:
		0:
			var edges:=[]
			for axis in 3:
				for a in [-0.5,0.5]:
					for b in [-0.5,0.5]:
						var p:=Vector3.ZERO
						p[(axis+1)%3]=a
						p[(axis+2)%3]=b
						p[axis]=-0.5
						edges.append(p)
						p[axis]=0.5
						edges.append(p)
			host.grid.visible=true
			host.grid.position=Vector3.ZERO
			host.grid.mesh=host.lines(edges,Color("71849a"))
			var parts:=Lib.boxes(cells[layer.selected].keys())
			for b:AABB in parts: v.block(b.get_center(),b.size,"67c5b6" if layer.selected==0 else "ffab57")
			host.model.mesh=null if parts.is_empty() else v.surface.commit()
			status.text="Left draw / right erase   •   %d cells\nMiddle drag to orbit   •   F4 to exit"%cells[layer.selected].size()
		2:
			v.custom(Lib.geometry[selected(voxel_shapes)],faces,Vector3.ZERO,Vector3.ONE,0,"ffffff")
			host.model.mesh=v.surface.commit()

func draw_canvas()->void:
	var width:=canvas.size.x/16.0
	for z in 16:
		for x in 16:
			var color:Color
			if tabs.current_tab==0:
				var k:=x+16*z+int(slice.value)*256
				color=Color("203246")
				if cells[1-layer.selected].has(k): color=Color("526176")
				if cells[layer.selected].has(k): color=Color("67c5b6" if layer.selected==0 else "ffab57")
			else: color=draft.get_pixelv(Lib.tile_pos(int(tile_id.value))+Vector2i(x,z))
			canvas.draw_rect(Rect2(Vector2(x,z)*width,Vector2.ONE*(width-1)),color)

func select_pixel_tile(event:InputEvent,sheet:TextureRect,spin:SpinBox)->void:
	if event is InputEventMouseButton and event.pressed:
		var pos:Vector2=event.position-(sheet.size-Vector2.ONE*256)/2
		if Rect2(0,0,256,256).has_point(pos): spin.value=floori(pos.x/32)+8*floori(pos.y/32)

func choose_tile(event:InputEvent)->void:
	select_pixel_tile(event,sheet_view,tile_id)

func paint_canvas(event:InputEvent)->void:
	if event is InputEventMouseButton:
		if event.button_index not in [1,2]: return
		stroke=event.pressed
		if not stroke: return
		last_pixel=Vector2i(-1,-1)
		if tabs.current_tab==0: remember()
		elif event.button_index==1: remember_sprite()
	elif not event is InputEventMouseMotion or not stroke: return
	var pixel:=Vector2i(event.position*16/canvas.size.x)
	if not Rect2i(0,0,16,16).has_point(pixel) or pixel==last_pixel: return
	last_pixel=pixel
	var erase:bool=event.button_mask&MOUSE_BUTTON_MASK_RIGHT!=0
	if tabs.current_tab==0:
		var k:=pixel.x+16*pixel.y+int(slice.value)*256
		if erase: cells[layer.selected].erase(k)
		else: cells[layer.selected][k]=true
	else:
		var pos:=Lib.tile_pos(int(tile_id.value))+pixel
		if erase: picker.color=draft.get_pixelv(pos)
		else: draft.set_pixelv(pos,picker.color)
		sheet_view.texture.update(draft)
	refresh()

func remember_sprite()->void:
	sprite_history.append(draft.duplicate())
	if sprite_history.size()>32: sprite_history.pop_front()

func undo_sprite()->void:
	if sprite_history.is_empty(): return
	draft=sprite_history.pop_back()
	sheet_view.texture.update(draft)
	refresh()

func fill_tile()->void:
	remember_sprite()
	draft.fill_rect(Rect2i(Lib.tile_pos(int(tile_id.value)),Vector2i(16,16)),picker.color)
	sheet_view.texture.update(draft)
	refresh()

func save_sheet()->void:
	if draft.save_png(Lib.SHEET)!=OK:
		status.text="Could not save PNG."
		return
	Lib.atlas=draft.duplicate()
	Lib.texture.update(Lib.atlas)
	status.text="Saved sprites.png"

func load_voxel(id:String)->void:
	voxel_id.text=id
	select_id(voxel_list,id)
	select_id(voxel_shapes,Lib.voxels[id].shape)
	faces=Lib.voxels[id].faces.duplicate()
	sync_face()

func sync_face()->void:
	var value:=int(faces[face.selected])
	tile.set_value_no_signal(value%64)
	rotation.select(value/64)
	refresh()

func set_face()->void:
	faces[face.selected]=int(tile.value)+64*rotation.selected
	refresh()

func all_faces()->void:
	faces.fill(faces[face.selected])
	refresh()

func save_voxel()->void:
	var id:=voxel_id.text
	if not Store.valid_id(id):
		status.text="Use a lowercase voxel ID."
		return
	Lib.voxels[id]={"shape":selected(voxel_shapes),"faces":faces.duplicate()}
	select_id(voxel_list,id)
	host.reload_voxels(id)
	status.text="Saved to Prefabs catalog." if Lib.save()==OK else "Could not write voxel."

func sculpt(pos:Vector2,erase:bool)->void:
	var origin:Vector3=host.camera.project_ray_origin(pos)
	var ray:Vector3=host.camera.project_ray_normal(pos)
	var nearest:=INF
	var point:=Vector3.ZERO
	for b:AABB in Lib.boxes(cells[layer.selected].keys()):
		var hit:Variant=b.intersects_ray(origin,ray)
		if hit==null or origin.distance_squared_to(hit)>=nearest: continue
		nearest=origin.distance_squared_to(hit)
		point=hit+ray*(0.001 if erase else -0.001)
	if nearest==INF:
		if erase: return
		var plane:=Plane(Vector3.UP,(slice.value+0.5)/16.0-0.5)
		var hit:Variant=plane.intersects_ray(origin,ray)
		if hit==null: return
		point=hit
	var p:=Vector3i(((point+Vector3.ONE*0.5)*16).floor())
	if p[p.min_axis_index()]<0 or p[p.max_axis_index()]>=16: return
	remember()
	var k:=p.x+p.z*16+p.y*256
	if erase: cells[layer.selected].erase(k)
	else: cells[layer.selected][k]=true
	slice.set_value_no_signal(p.y)
	refresh()
