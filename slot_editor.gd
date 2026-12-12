extends RefCounted

const Lib=preload("res://voxel_library.gd")
const Slots=preload("res://surface_slots.gd")
const Poly=preload("res://poly.gd")
const Store=preload("res://prefab_store.gd")
var owner_ref:WeakRef
var editor:
	get: return owner_ref.get_ref()
var keys:=[]
var key:=LineEdit.new()
var slot_list:=OptionButton.new()
var local:=Control.new()
var preview:=OptionButton.new()
var material_id:=LineEdit.new()
var materials:=OptionButton.new()
var shape:=OptionButton.new()
var rows:=VBoxContainer.new()
var bindings:Dictionary={}
var history:=[]
var future:=[]
var copied:=[]
var dragging:=-1

func setup(parent)->void:
	owner_ref=weakref(parent)
	editor.panel=editor.panels[2]
	var r=editor.row()
	editor.option(r,editor.voxel_shapes,Lib.shapes.keys())
	editor.voxel_shapes.item_selected.connect(func(_i): load_layout())
	editor.note("Face    /    geometric slot")
	editor.option(editor.panel,editor.face,[])
	editor.face.item_selected.connect(func(_i): editor.sync_face())
	r=editor.row()
	editor.option(r,slot_list,[])
	slot_list.item_selected.connect(func(i): assign(slot_list.get_item_text(i)))
	r=editor.row()
	key.placeholder_text="New slot ID"
	key.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	r.add_child(key)
	editor.host.button(r,"Assign",func(): assign(key.text))
	editor.note("Vertex    /    local U and V")
	editor.option(editor.panel,editor.corner,[])
	editor.corner.item_selected.connect(func(_i): editor.sync_uv())
	r=editor.row()
	editor.decimal(r,editor.u)
	editor.decimal(r,editor.v)
	editor.u.value_changed.connect(func(_v): editor.set_face())
	editor.v.value_changed.connect(func(_v): editor.set_face())
	r=editor.row()
	editor.host.button(r,"Rotate",editor.rotate_uv)
	editor.host.button(r,"Flip U",editor.flip_uv)
	editor.host.button(r,"Project",editor.reset_face)
	r=editor.row()
	editor.host.button(r,"Copy UV",func(): copied=editor.faces[editor.face.selected][1].duplicate(true))
	editor.host.button(r,"Paste UV",editor.paste_face)
	r=editor.row()
	editor.host.button(r,"Undo",func(): restore(history,future))
	editor.host.button(r,"Redo",func(): restore(future,history))
	editor.note("Preview material only")
	editor.option(editor.panel,preview,Lib.materials.keys())
	preview.item_selected.connect(func(_i): editor.refresh())
	editor.host.button(editor.panel,"Save shape UV and slots",save_layout)
	editor.note("Saving changes every voxel using this shape.")
	local.position=Vector2(830,120)
	local.size=Vector2(430,470)
	local.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
	local.draw.connect(draw_uv)
	local.gui_input.connect(uv_input)
	editor.host.hud.add_child(local)
	editor.panel=editor.panels[3]
	editor.note("MATERIALS    /    Shared palette")
	editor.option(editor.panel,materials,Lib.materials.keys())
	materials.item_selected.connect(func(_i): load_material())
	editor.panel.add_child(material_id)
	editor.host.button(editor.panel,"Save material",save_material)
	editor.note("Pick a tile or import a PNG.\nChange the ID to create a variant.\nEditing a shared material affects\nevery voxel that uses it.")
	editor.host.button(editor.panel,"New material",func(): material_id.text="")
	editor.panel=editor.panels[4]
	editor.note("VOXELS    /    Definitions")
	r=editor.row()
	editor.option(r,editor.voxel_list,Lib.voxels.keys())
	editor.host.button(r,"Load",func(): editor.load_voxel(editor.selected(editor.voxel_list)))
	editor.host.button(r,"New",func():
		editor.voxel_id.text=""
		bindings={}
		change_shape())
	editor.panel.add_child(editor.voxel_id)
	editor.voxel_id.placeholder_text="Voxel ID"
	editor.note("Shape")
	editor.option(editor.panel,shape,Lib.shapes.keys())
	shape.item_selected.connect(func(_i):
		bindings={}
		change_shape())
	editor.note("Slot   →   Material")
	var scroll:=ScrollContainer.new()
	scroll.custom_minimum_size=Vector2(290,344)
	editor.panel.add_child(scroll)
	rows.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	editor.host.button(editor.panel,"Save voxel",editor.save_voxel)
	editor.note("Change the ID to save a variant.\nMiddle drag to orbit.")
	load_material()
	load_layout()

func load_material()->void:
	material_id.text=editor.selected(materials)
	var m:Dictionary=Lib.materials[material_id.text]
	editor.mapper.change_source(1 if m.tile<0 and Lib.imported else 0)
	editor.mapper.select_region(m)

func save_material()->void:
	var id:=material_id.text.strip_edges()
	if not Store.valid_id(id):
		editor.status.text="Use a lowercase material ID."
		return
	var old:Variant=Lib.materials.get(id)
	Lib.materials[id]=editor.mapper.region.duplicate(true)
	if Lib.save()!=OK:
		if old==null: Lib.materials.erase(id)
		else: Lib.materials[id]=old
		Lib.rebuild_bindings()
		editor.status.text="Material save failed."
		return
	editor.select_id(materials,id)
	editor.select_id(preview,id)
	change_shape()
	editor.status.text="Saved "+id

func change_shape()->void:
	if shape.selected<0: return
	var spec:Dictionary=Lib.shapes[editor.selected(shape)]
	bindings=Slots.bindings(spec.surfaces,bindings)
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	for id in bindings:
		var r:=HBoxContainer.new()
		rows.add_child(r)
		var label:=Label.new()
		label.text=id
		label.tooltip_text=id
		label.custom_minimum_size.x=104
		label.clip_text=true
		r.add_child(label)
		var choices:=OptionButton.new()
		editor.option(r,choices,Lib.materials.keys())
		editor.select_id(choices,bindings[id])
		choices.item_selected.connect(bind_material.bind(id,choices))
	editor.refresh()

func bind_material(index:int,id:String,choices:OptionButton)->void:
	bindings[id]=choices.get_item_text(index)
	editor.refresh()

func load_layout()->void:
	keys.clear()
	editor.faces=[]
	for surface in Lib.shapes[editor.selected(editor.voxel_shapes)].surfaces:
		keys.append(surface.slot)
		editor.faces.append([0,surface.uv.duplicate(true)])
	history.clear()
	future.clear()
	editor.update_faces()

func sync()->void:
	slot_list.clear()
	var seen:={}
	for id in keys:
		if not seen.has(id): slot_list.add_item(id)
		seen[id]=true
	var name:String=keys[editor.face.selected]
	editor.select_id(slot_list,name)
	key.text=name
	local.queue_redraw()

func assign(id:String)->void:
	if not Store.valid_id(id):
		editor.status.text="Use a lowercase slot ID."
		return
	remember()
	keys[editor.face.selected]=id
	sync()
	editor.refresh()

func snapshot()->Array:
	return [editor.face.selected,editor.faces.duplicate(true),keys.duplicate()]

func remember()->void:
	history.append(snapshot())
	if history.size()>48: history.pop_front()
	future.clear()

func restore(source:Array,target:Array)->void:
	if source.is_empty(): return
	target.append(snapshot())
	var value:Array=source.pop_back()
	editor.faces=value[1]
	keys=value[2]
	editor.face.select(value[0])
	editor.sync_face()

func surfaces()->Array:
	var result:=[]
	for i in keys.size(): result.append({"slot":keys[i],"uv":editor.faces[i][1].duplicate(true)})
	return result

func save_layout()->void:
	var id:String=editor.selected(editor.voxel_shapes)
	var result:=surfaces()
	if not Slots.valid(Lib.shapes[id].visual,result): return
	var old:Array=Lib.shapes[id].surfaces
	var definitions:=Lib.voxels.duplicate(true)
	Lib.shapes[id].surfaces=result
	if Lib.save()!=OK:
		Lib.shapes[id].surfaces=old
		Lib.voxels=definitions
		Lib.rebuild_bindings()
		editor.status.text="Save failed."
		return
	change_shape()
	editor.status.text="Saved "+id+". New slots default to stone."

func point(uv:Array)->Vector2:
	return Vector2(24,46)+Vector2(uv[0],uv[1])*374

func draw_uv()->void:
	if editor.face.selected<0: return
	var m:Dictionary=Lib.materials[editor.selected(preview)]
	var size:=Vector2(Lib.GPU_SIZE)
	var lo:=Lib.texture_uv(m.tile,Vector2(m.region[0],m.region[1]))*size-Vector2.ONE*0.5
	var hi:=Lib.texture_uv(m.tile,Vector2(m.region[2],m.region[3]))*size+Vector2.ONE*0.5
	local.draw_rect(Rect2(Vector2.ZERO,local.size),Color("10202e"))
	local.draw_texture_rect_region(Lib.gpu_texture,Rect2(24,46,374,374),Rect2(lo,hi-lo))
	var i:int=editor.face.selected
	local.draw_string(ThemeDB.fallback_font,Vector2(24,27),"LOCAL UV     /     "+str(keys[i]),HORIZONTAL_ALIGNMENT_LEFT,380,16)
	var f:Array=Lib.shapes[editor.selected(editor.voxel_shapes)].visual.faces[i]
	var coords:Array=editor.faces[i][1]
	for j in f.size():
		local.draw_line(point(coords[j]),point(coords[(j+1)%f.size()]),Color("ffbc50"),3)
		editor.point_label(local,point(coords[j]),f[j],editor.corner.selected==j)

func uv_input(event:InputEvent)->void:
	if event is InputEventMouseButton and event.button_index==1:
		dragging=-1
		if not event.pressed: return
		var coords:Array=editor.faces[editor.face.selected][1]
		remember()
		dragging=editor.corner.selected
		for i in coords.size():
			if point(coords[i]).distance_to(event.position)<12:
				dragging=i
				editor.corner.select(i)
				editor.sync_uv()
				return
	elif not (event is InputEventMouseMotion and dragging>=0 and event.button_mask&MOUSE_BUTTON_MASK_LEFT): return
	var uv:Vector2=((event.position-Vector2(24,46))/374.0).clamp(Vector2.ZERO,Vector2.ONE)
	editor.faces[editor.face.selected][1][dragging]=[uv.x,uv.y]
	editor.sync_uv()
