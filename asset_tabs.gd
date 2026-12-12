extends RefCounted
const Lib=preload("res://voxel_library.gd")
const Volume=preload("res://volume.gd")
const Store=preload("res://prefab_store.gd")
const Cut=preload("res://mesh_cut.gd")
var operation:=OptionButton.new()
var cut_ticket:=0
var preview_mesh:Dictionary={}
var sketch:=preload("res://extrusion.gd").new()
var advanced:=CheckButton.new()
var simple_panel:=VBoxContainer.new()
var detail_panel:=VBoxContainer.new()
var plane_choice:=OptionButton.new()
var grid_toggle:=CheckBox.new()
var spacing:=OptionButton.new()
var host
var tabs:=TabBar.new()
var panels:Array[VBoxContainer]=[]
var canvas:=Control.new()
const Poly=preload("res://poly.gd")
var meshes:=[Poly.empty(),Poly.empty()]
var points:=OptionButton.new()
var polygons:=OptionButton.new()
var fields:Array[SpinBox]=[]
var chosen:=[]
var corner:=OptionButton.new()
var u:=SpinBox.new()
var v:=SpinBox.new()
var mapper:=preload("res://sheet_mapper.gd").new()
var mapping_view:=Control.new()
var handles:=Control.new()
var dragging:=false
var drag_plane:=Plane()
var drag_offset:=Vector3.ZERO
var level:=SpinBox.new()
var factor:=SpinBox.new()
var radial:=SpinBox.new()
var upper:=SpinBox.new()
var lower:=SpinBox.new()
var layer:=OptionButton.new()
var shape_id:=LineEdit.new()
var shape_list:=OptionButton.new()
var voxel_shapes:=OptionButton.new()
var voxel_list:=OptionButton.new()
var voxel_id:=LineEdit.new()
var face:=OptionButton.new()
var tile:=SpinBox.new()
var tile_id:=SpinBox.new()
var picker:=ColorPickerButton.new()
var faces:=[]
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
	layer.item_selected.connect(func(_i): update_mesh())
	advanced.text="Advanced mesh tools"
	panel.add_child(advanced)
	panel.add_child(simple_panel)
	panel.add_child(detail_panel)
	panel=simple_panel
	note("OPERATION")
	option(panel,operation,["Add from cube","Cut from cube","Cut on model face","Push model face"])
	operation.item_selected.connect(select_operation)
	note("DRAWING FACE")
	option(panel,plane_choice,["Bottom   Y = 0","Top   Y = 1","Front   Z = 1","Back   Z = 0","Left   X = 0","Right   X = 1"])
	plane_choice.item_selected.connect(select_plane)
	r=row()
	grid_toggle.text="Snap points"
	grid_toggle.button_pressed=true
	r.add_child(grid_toggle)
	option(r,spacing,["4 × 4","8 × 8","16 × 16","32 × 32","64 × 64","128 × 128"])
	spacing.select(1)
	grid_toggle.toggled.connect(func(on):
		sketch.snap=on
		spacing.disabled=not on
		handles.queue_redraw())
	spacing.item_selected.connect(func(i):
		sketch.divisions=4<<i
		handles.queue_redraw())
	r=row()
	host.button(r,"Close outline",close_path)
	host.button(r,"Cancel",cancel_path)
	note("1   Click points on the face.\n2   Click the first point to close.\n3   Drag the arrow and release.\n\nRight click   Remove last point\nMiddle drag   Orbit    •    Wheel   Zoom")
	panel=detail_panel
	detail_panel.visible=false
	advanced.toggled.connect(func(on):
		cancel_path()
		simple_panel.visible=not on
		detail_panel.visible=on
		refresh())
	note("Vertex    /    X   Y   Z")
	option(panel,points,[])
	points.item_selected.connect(func(_i): sync_vertex())
	r=row()
	for i in 3:
		var spin:=SpinBox.new()
		decimal(r,spin)
		fields.append(spin)
		spin.value_changed.connect(move_vertex.bind(i))
	r=row()
	host.button(r,"Add vertex",add_vertex)
	host.button(r,"Delete",delete_vertex)
	host.button(r,"Clear layer",clear_layer)
	note("Face    /    Shift-click 3 or 4 points in order")
	option(panel,polygons,[])
	polygons.item_selected.connect(func(_i): refresh())
	r=row()
	host.button(r,"Make face",make_face)
	host.button(r,"Flip",flip_face)
	host.button(r,"Remove",delete_face)
	note("New lathe    /    sides, base % and top %")
	r=row()
	field(r,radial,3,48,12)
	field(r,lower,1,100,100)
	field(r,upper,1,100,65)
	r=row()
	host.button(r,"Tapered cylinder",lathe)
	host.button(r,"Round cube",round_cube)
	note("Horizontal cut Y   /   Ring scale %")
	r=row()
	decimal(r,level)
	level.value=0.5
	level.value_changed.connect(func(_value): handles.queue_redraw())
	field(r,factor,1,200,90)
	host.button(r,"Cut",cut)
	host.button(r,"Scale",scale_ring)
	panel=panels[0]
	r=row()
	host.button(r,"Undo",func(): restore(undo,redo))
	host.button(r,"Redo",func(): restore(redo,undo))
	host.button(r,"Visual → collision",copy_collision)
	host.button(panel,"Save shape",save_shape)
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
	host.button(r,"New",func():
		voxel_id.text=""
		change_shape())
	panel.add_child(voxel_id)
	voxel_id.placeholder_text="Voxel ID"
	note("Shape")
	option(panel,voxel_shapes,Lib.shapes.keys())
	voxel_shapes.item_selected.connect(func(_i): change_shape())
	note("Face and vertex")
	option(panel,face,[])
	face.item_selected.connect(func(_i): sync_face())
	option(panel,corner,[])
	corner.item_selected.connect(func(_i): sync_uv())
	note("Tile   /   U   /   V")
	r=row()
	field(r,tile,0,63,1)
	decimal(r,u)
	decimal(r,v)
	tile.value_changed.connect(func(_value): set_face())
	u.value_changed.connect(func(_value): set_face())
	v.value_changed.connect(func(_value): set_face())
	r=row()
	host.button(r,"Apply to all",all_faces)
	host.button(r,"Rotate",rotate_uv)
	host.button(r,"Flip U",flip_uv)
	r=row()
	host.button(r,"Copy face",func(): mapper.copied=faces[face.selected].duplicate(true))
	host.button(r,"Paste face",paste_face)
	host.button(r,"Reset",reset_face)
	r=row()
	host.button(r,"Undo",func(): mapper.restore(mapper.remembered,mapper.undone))
	host.button(r,"Redo",func(): mapper.restore(mapper.undone,mapper.remembered))
	host.button(panel,"Auto UV   •   project sprite on all faces",project_all)
	host.button(panel,"Save voxel",save_voxel)
	note("Click a face in 3D.\nPick a tile or a region on the sheet.\nEdit UV to move individual points.\n\nMiddle drag   Orbit model\nWheel   Zoom")
	host.hud.add_child(mapper)
	mapper.setup(self)
	handles.mouse_filter=Control.MOUSE_FILTER_IGNORE
	handles.size=Vector2(1280,720)
	handles.draw.connect(draw_handles)
	host.hud.add_child(handles)
	canvas.draw.connect(draw_canvas)
	canvas.gui_input.connect(paint_canvas)
	host.hud.add_child(canvas)
	status.position=Vector2(15,665)
	status.size=Vector2(294,54)
	status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	status.mouse_filter=Control.MOUSE_FILTER_IGNORE
	host.hud.add_child(status)
	draft=Lib.atlas.duplicate()
	sheet_view.texture=ImageTexture.create_from_image(draft)
	load_shape("")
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
	handles.visible=index in [0,2]
	mapper.visible=index==2
	canvas.visible=index==1
	canvas.position=Vector2(525,118)
	canvas.size=Vector2.ONE*480
	status.text=""
	if index==3:
		host.frame()
		host.rebuild()
	else:
		host.focus=Vector3.ZERO
		host.distance=3.0 if index==0 else 3.25
		host.orient()
		refresh()

func draw_canvas()->void:
	var width:=canvas.size.x/16.0
	for z in 16:
		for x in 16:
			var color:Color
			color=draft.get_pixelv(Lib.tile_pos(int(tile_id.value))+Vector2i(x,z))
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
		if event.button_index==1: remember_sprite()
	elif not event is InputEventMouseMotion or not stroke: return
	var pixel:=Vector2i(event.position*16/canvas.size.x)
	if not Rect2i(0,0,16,16).has_point(pixel) or pixel==last_pixel: return
	last_pixel=pixel
	var erase:bool=event.button_mask&MOUSE_BUTTON_MASK_RIGHT!=0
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
	Lib.rebuild_texture()
	status.text="Saved sprites.png"

func decimal(r:Control,spin:SpinBox)->void:
	field(r,spin,0,1,0)
	spin.step=0.001
	spin.custom_minimum_size.x=92

func mesh()->Dictionary:
	return meshes[layer.selected]

func load_shape(id:String)->void:
	shape_id.text=id
	if id!="": select_id(shape_list,id)
	meshes=[Poly.empty(),Poly.empty()] if id=="" else [Lib.shapes[id].visual.duplicate(true),Lib.shapes[id].collision.duplicate(true)]
	layer.select(0)
	undo.clear()
	redo.clear()
	update_mesh()

func remember()->void:
	undo.append(meshes.duplicate(true))
	if undo.size()>48: undo.pop_front()
	redo.clear()

func restore(source:Array,target:Array)->void:
	if source.is_empty(): return
	target.append(meshes.duplicate(true))
	meshes=source.pop_back()
	update_mesh()

func copy_collision()->void:
	remember()
	meshes[1]=meshes[0].duplicate(true)
	layer.select(1)
	update_mesh()

func clear_layer()->void:
	remember()
	meshes[layer.selected]=Poly.empty()
	update_mesh()

func lathe()->void:
	remember()
	meshes[layer.selected]=Poly.revolve([[0,lower.value*0.005],[1,upper.value*0.005]],int(radial.value))
	update_mesh()

func round_cube(amount:=1.0)->void:
	var result:=Poly.round_box(mesh(),int(radial.value),amount)
	if result.is_empty():
		status.text="Use a unit cube and a multiple of four sides."
		return
	remember()
	meshes[layer.selected]=result
	update_mesh()

func cut()->void:
	if level.value<=0 or level.value>=1: return
	var result:=Poly.cut(mesh(),level.value)
	if not Poly.valid(result): return
	remember()
	meshes[layer.selected]=result
	update_mesh()

func scale_ring()->void:
	remember()
	Poly.scale_ring(mesh(),level.value,factor.value/100.0)
	update_mesh()

func update_mesh()->void:
	cut_ticket+=1
	preview_mesh={}
	sketch.clear()
	chosen.clear()
	points.clear()
	polygons.clear()
	for i in mesh().vertices.size(): points.add_item("Vertex %d"%i)
	for i in mesh().faces.size(): polygons.add_item("F%d   %s"%[i,mesh().faces[i]])
	sync_vertex()

func sync_vertex()->void:
	if points.selected>=0:
		var p:=Poly.vertex(mesh(),points.selected)
		for i in 3: fields[i].set_value_no_signal(p[i])
	refresh()

func move_vertex(value:float,axis:int)->void:
	if points.selected<0: return
	remember()
	mesh().vertices[points.selected][axis]=value
	refresh()

func add_vertex()->void:
	remember()
	var i:=Poly.add(mesh(),Vector3(fields[0].value,fields[1].value,fields[2].value))
	update_mesh()
	points.select(i)
	sync_vertex()

func delete_vertex()->void:
	var n:=points.selected
	if n<0: return
	remember()
	mesh().vertices.remove_at(n)
	var keep:=[]
	for f in mesh().faces:
		if f.has(n): continue
		for i in f.size():
			if f[i]>n: f[i]-=1
		keep.append(f)
	mesh().faces=keep
	update_mesh()

func make_face()->void:
	if chosen.size() not in [3,4]:
		status.text="Shift-click 3 or 4 different vertices in order."
		return
	remember()
	mesh().faces.append(chosen.duplicate())
	update_mesh()
	polygons.select(polygons.item_count-1)
	refresh()

func flip_face()->void:
	if polygons.selected<0: return
	remember()
	var n:=polygons.selected
	mesh().faces[n].reverse()
	update_mesh()
	polygons.select(n)
	refresh()

func delete_face()->void:
	if polygons.selected<0: return
	remember()
	mesh().faces.remove_at(polygons.selected)
	update_mesh()

func save_shape()->void:
	if not sketch.path.is_empty():
		status.text="Finish the extrusion or cancel the outline first."
		return
	var id:=shape_id.text
	if not Store.valid_id(id) or meshes[0].faces.is_empty() or not Poly.valid(meshes[0]) or not Poly.valid(meshes[1]):
		status.text="Check the ID, missing faces or degenerate triangles."
		return
	Lib.shapes[id]={"visual":meshes[0].duplicate(true),"collision":meshes[1].duplicate(true)}
	for spec in Lib.voxels.values():
		if spec.shape==id and not Poly.compatible(meshes[0],spec.faces): spec.faces=Poly.mappings(meshes[0],0)
	select_id(shape_list,id)
	select_id(voxel_shapes,id)
	voxel_id.text=id+"_voxel"
	change_shape()
	status.text="Saved shape "+id if Lib.save()==OK else "Could not write shape."

func refresh()->void:
	handles.queue_redraw()
	canvas.queue_redraw()
	mapping_view.queue_redraw()
	if tabs.current_tab not in [0,2]: return
	var volume:=Volume.new()
	var editing:=tabs.current_tab==0
	var m:Dictionary=mesh() if editing else Lib.shapes[selected(voxel_shapes)].visual
	if editing:
		if not sketch.cutting: m=sketch.build(mesh())
		elif not preview_mesh.is_empty(): m=preview_mesh
	if not editing and not Poly.compatible(m,faces): return
	var tint:="ffffff"
	if editing: tint="67c5b6" if layer.selected==0 else "ffab57"
	volume.custom({"visual":m,"collision":Poly.empty()},Poly.mappings(m,0) if editing else faces,Vector3.ZERO,Vector3.ONE,0,tint)
	host.model.mesh=volume.surface.commit() if not m.faces.is_empty() else null
	if editing:
		status.text="%d vertices   •   %d faces"%[m.vertices.size(),m.faces.size()]
		if advanced.button_pressed: status.text+="   %s"%[chosen]
		elif sketch.closed: status.text="Drag the arrow    •    %.5f m"%(-sketch.depth if sketch.cutting else sketch.depth)
		elif operation.selected>=2 and not sketch.on_model: status.text="Click a planar model face."

func screen(m:Dictionary,i:int)->Vector2:
	return host.camera.unproject_position(Poly.vertex(m,i)-Vector3.ONE*0.5)

func draw_handles()->void:
	if tabs.current_tab not in [0,2]: return
	var editing:=tabs.current_tab==0
	var m:Dictionary=mesh() if editing else Lib.shapes[selected(voxel_shapes)].visual
	for axis in 3:
		for x in [-0.5,0.5]:
			for y in [-0.5,0.5]:
				var p:=Vector3.ZERO
				p[axis]=-0.5
				p[(axis+1)%3]=x
				p[(axis+2)%3]=y
				var a:Vector2=host.camera.unproject_position(p)
				p[axis]=0.5
				handles.draw_dashed_line(a,host.camera.unproject_position(p),Color("8cc0d077"),1,5)
	if editing and not advanced.button_pressed:
		if operation.selected<2 or sketch.on_model: sketch.draw(handles,host.camera)
		return
	if editing:
		for polygon in m.faces:
			for j in polygon.size():
				var a:int=polygon[j]
				var b:int=polygon[(j+1)%polygon.size()]
				var highlight:bool=absf(m.vertices[a][1]-level.value)<0.00001 and absf(m.vertices[b][1]-level.value)<0.00001
				handles.draw_line(screen(m,a),screen(m,b),Color("ffb64f") if highlight else Color("10395536"),2 if highlight else 1,true)
	var n:=polygons.selected if editing else face.selected
	if n>=0 and n<m.faces.size():
		var f:Array=m.faces[n]
		for i in f.size():
			var p:=screen(m,f[i])
			handles.draw_line(p,screen(m,f[(i+1)%f.size()]),Color("ffbb3c"),2,true)
			if not editing: point_label(handles,p,f[i],i==corner.selected)
	if editing:
		for i in m.vertices.size():
			var p:=screen(m,i)
			if p.x<330: continue
			if chosen.has(i) or points.selected==i: point_label(handles,p,i,true)
			else: handles.draw_circle(p,3,Color("d4f7ff"))

func point_label(control:Control,p:Vector2,index:int,active:bool)->void:
	control.draw_circle(p,6,Color("ffac2e") if active else Color.WHITE)
	control.draw_string(ThemeDB.fallback_font,p+Vector2(8,-6),"V%d"%index,HORIZONTAL_ALIGNMENT_LEFT,-1,15,Color.WHITE)

func pointer(event:InputEvent)->void:
	if not advanced.button_pressed:
		sketch_pointer(event)
		return
	if event is InputEventMouseButton and event.button_index==1:
		dragging=false
		if not event.pressed: return
		var distance:=14.0
		var best:=-1
		for i in mesh().vertices.size():
			var d:=screen(mesh(),i).distance_to(event.position)
			if d<distance:
				distance=d
				best=i
		if best<0: return
		points.select(best)
		if event.shift_pressed:
			if chosen.has(best): chosen.erase(best)
			elif chosen.size()<4: chosen.append(best)
		else:
			var p:=Poly.vertex(mesh(),best)-Vector3.ONE*0.5
			drag_plane=Plane(host.camera.basis.z,p)
			var hit:Variant=drag_plane.intersects_ray(host.camera.project_ray_origin(event.position),host.camera.project_ray_normal(event.position))
			if hit!=null:
				remember()
				drag_offset=p-hit
				dragging=true
		sync_vertex()
	if event is InputEventMouseMotion and dragging and event.button_mask&MOUSE_BUTTON_MASK_LEFT:
		var hit:Variant=drag_plane.intersects_ray(host.camera.project_ray_origin(event.position),host.camera.project_ray_normal(event.position))
		if hit==null or points.selected<0: return
		var p:Vector3=(hit+drag_offset+Vector3.ONE*0.5).clamp(Vector3.ZERO,Vector3.ONE)
		mesh().vertices[points.selected]=[p.x,p.y,p.z]
		sync_vertex()

func load_voxel(id:String)->void:
	voxel_id.text=id
	select_id(voxel_list,id)
	select_id(voxel_shapes,Lib.voxels[id].shape)
	faces=Lib.voxels[id].faces.duplicate(true)
	mapper.change_source(1 if faces[0][0]<0 and Lib.imported else 0)
	update_faces()

func change_shape()->void:
	faces=Poly.mappings(Lib.shapes[selected(voxel_shapes)].visual,int(tile.value))
	update_faces()

func update_faces()->void:
	mapper.remembered.clear()
	mapper.undone.clear()
	face.clear()
	for i in faces.size(): face.add_item("Face %d"%i)
	sync_face()

func sync_face()->void:
	corner.clear()
	if face.selected<0: return
	var f:Array=Lib.shapes[selected(voxel_shapes)].visual.faces[face.selected]
	for n in f: corner.add_item("Vertex %d"%n)
	var external:bool=faces[face.selected][0]<0
	tile.editable=not external
	tile.set_value_no_signal(maxi(0,faces[face.selected][0]))
	var index:=1 if external and Lib.imported else 0
	if mapper.source.selected!=index and mapper.mode.selected==1:
		mapper.change_source(index)
		mapper.mode.select(1)
	sync_uv()

func sync_uv()->void:
	var uv:Array=faces[face.selected][1][corner.selected]
	u.set_value_no_signal(uv[0])
	v.set_value_no_signal(uv[1])
	refresh()

func set_face()->void:
	if face.selected<0 or corner.selected<0: return
	mapper.remember()
	var item:Array=faces[face.selected]
	if item[0]>=0 and item[0]!=int(tile.value): item[0]=int(tile.value)
	else:
		item[1][corner.selected]=[u.value,v.value]
	refresh()

func all_faces()->void:
	mapper.remember()
	var source:Array=faces[face.selected]
	for i in faces.size():
		var count:int=faces[i][1].size()
		var result:=source.duplicate(true)
		if count==4 and result[1].size()==3:
			var a:Array=result[1]
			a.append([clampf(a[0][0]+a[2][0]-a[1][0],0,1),clampf(a[0][1]+a[2][1]-a[1][1],0,1)])
		result[1].resize(count)
		faces[i]=result
	refresh()

func project_all()->void:
	mapper.remember()
	var item:Array=faces[face.selected]
	var bounds:=Rect2(Vector2(item[1][0][0],item[1][0][1]),Vector2.ZERO)
	for uv in item[1]: bounds=bounds.expand(Vector2(uv[0],uv[1]))
	var geometry:Dictionary=Lib.shapes[selected(voxel_shapes)].visual
	for i in faces.size():
		faces[i]=[item[0],Poly.project_face(geometry,i,bounds)]
	sync_uv()

func rotate_uv()->void:
	mapper.remember()
	var coords:Array=faces[face.selected][1]
	coords.push_front(coords.pop_back())
	sync_uv()

func flip_uv()->void:
	mapper.remember()
	var coords:Array=faces[face.selected][1]
	var bounds:=Rect2(Vector2(coords[0][0],coords[0][1]),Vector2.ZERO)
	for uv in coords: bounds=bounds.expand(Vector2(uv[0],uv[1]))
	for uv in coords: uv[0]=clampf(bounds.position.x+bounds.end.x-uv[0],0,1)
	sync_uv()

func paste_face()->void:
	if mapper.copied.is_empty() or mapper.copied[1].size()!=faces[face.selected][1].size():
		status.text="Copy a face with the same vertex count."
		return
	mapper.remember()
	faces[face.selected]=mapper.copied.duplicate(true)
	sync_face()

func reset_face()->void:
	mapper.remember()
	var f:Array=Lib.shapes[selected(voxel_shapes)].visual.faces[face.selected]
	faces[face.selected]=Poly.mapping(f,int(tile.value))
	sync_face()

func save_voxel()->void:
	var id:=voxel_id.text
	if not Store.valid_id(id):
		status.text="Use a lowercase voxel ID."
		return
	if not Poly.compatible(Lib.shapes[selected(voxel_shapes)].visual,faces):
		status.text="Invalid UV coordinates. Check the face mappings."
		return
	var old:Variant=Lib.voxels.get(id)
	Lib.voxels[id]={"shape":selected(voxel_shapes),"faces":faces.duplicate(true)}
	if Lib.save()!=OK:
		if old==null: Lib.voxels.erase(id)
		else: Lib.voxels[id]=old
		status.text="Could not write voxel."
		return
	select_id(voxel_list,id)
	host.reload_voxels(id)
	status.text="Saved to Prefabs catalog."

func pick_face(pos:Vector2)->void:
	var m:Dictionary=Lib.shapes[selected(voxel_shapes)].visual
	var ray:Vector3=host.camera.project_ray_normal(pos)
	var origin:Vector3=host.camera.project_ray_origin(pos)+Vector3.ONE*0.5
	var nearest:=INF
	var index:=-1
	for i in m.faces.size():
		var f:Array=m.faces[i]
		for k in range(1,f.size()-1):
			var hit:Variant=Geometry3D.ray_intersects_triangle(origin,ray,Poly.vertex(m,f[0]),Poly.vertex(m,f[k]),Poly.vertex(m,f[k+1]))
			if hit!=null and origin.distance_squared_to(hit)<nearest:
				nearest=origin.distance_squared_to(hit)
				index=i
	if index>=0:
		face.select(index)
		sync_face()

func select_operation(index:int)->void:
	operation.select(index)
	plane_choice.disabled=index>=2
	sketch.cutting=index!=0
	cancel_path()

func select_plane(index:int)->void:
	plane_choice.select(index)
	sketch.face=index
	cancel_path()
	host.pitch=[0.78,-0.78,0.3,0.3,0.3,0.3][index]
	host.yaw=[0.45,0.45,0.5,PI+0.5,-PI/2+0.5,PI/2+0.5][index]
	host.orient()
	handles.queue_redraw()

func close_path()->void:
	if sketch.closed: return
	if not sketch.close():
		status.text="Draw a simple outline with at least three corners."
		return
	refresh()

func cancel_path()->void:
	cut_ticket+=1
	preview_mesh={}
	sketch.clear()
	refresh()

func finish_pull()->void:
	if not sketch.pulling: return
	sketch.pulling=false
	if sketch.depth<0.0001: return
	var result:Dictionary
	if sketch.cutting:
		cut_ticket+=1
		var token:=cut_ticket
		result=await Cut.subtract(host,mesh(),sketch.build(Poly.empty()))
		if token!=cut_ticket: return
		if result.is_empty():
			cancel_path()
			status.text="Cut failed or removed everything. Check the closed mesh."
			return
	else: result=sketch.build(mesh())
	if not Poly.valid(result):
		status.text="Invalid extrusion. Adjust the outline."
		return
	remember()
	meshes[layer.selected]=result
	update_mesh()

func sketch_pointer(event:InputEvent)->void:
	var camera:Camera3D=host.camera
	if event is InputEventMouseMotion:
		if sketch.pulling:
			var before:=sketch.depth
			sketch.drag(camera,event.position)
			if before!=sketch.depth and sketch.cutting: preview_cut()
			refresh()
		else: sketch.hover=sketch.hit(camera,event.position)
	if not event is InputEventMouseButton: return
	if not event.pressed:
		if event.button_index==1: finish_pull()
		return
	if event.button_index==2:
		cut_ticket+=1
		preview_mesh={}
		if operation.selected==3:
			cancel_path()
			return
		if sketch.closed:
			sketch.closed=false
			sketch.pulling=false
			sketch.depth=0
		elif not sketch.path.is_empty(): sketch.path.resize(sketch.path.size()-1)
		refresh()
	if event.button_index!=1: return
	if operation.selected>=2 and not sketch.on_model:
		if sketch.pick_surface(mesh(),camera,event.position,operation.selected==3): refresh()
		else: status.text="Select a planar face on the model."
		return
	if sketch.closed:
		var tip:=sketch.tip(camera)
		var base:=sketch.screen(camera,sketch.center(),sketch.depth)
		if Geometry2D.get_closest_point_to_segment(event.position,base,tip).distance_to(event.position)<=16:
			sketch.pulling=true
			sketch.start=event.position
			sketch.previous=sketch.depth
		return
	var p:=sketch.hit(camera,event.position)
	if sketch.path.size()>=3 and ((not sketch.snap and sketch.screen(camera,sketch.path[0]).distance_to(event.position)<8) or p==sketch.path[0]):
		close_path()
	elif not sketch.append(p): status.text="Choose a new point inside the highlighted face."
	else: refresh()

func preview_cut()->void:
	cut_ticket+=1
	var token:=cut_ticket
	if sketch.depth<0.0001:
		preview_mesh={}
		return
	var result:=await Cut.subtract(host,mesh(),sketch.build(Poly.empty()))
	if token!=cut_ticket or not sketch.pulling: return
	preview_mesh=result
	refresh()
