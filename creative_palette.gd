extends Control
const Volume=preload("res://volume.gd")
const Lib=preload("res://voxel_library.gd")
var ids=["brick","stone_stairs","slope","slab","column_base","column","window","barrel","brass_barrel"]
var active:=0
var icons:={}
var favorites:=[]
var recent:=[]
var buttons:=[]
var search:=LineEdit.new()
var category:=OptionButton.new()
var tiles:=GridContainer.new()
var panel:=Panel.new()
var caption:=Label.new()
var cross:=Label.new()
var host

class Tile extends Button:
	var voxel:String
	var slot:=-1
	var palette
	func _get_drag_data(_pos:Vector2)->Variant:
		var preview:=TextureRect.new()
		preview.texture=icon
		set_drag_preview(preview)
		return voxel
	func _can_drop_data(_pos:Vector2,data:Variant)->bool:
		return slot>=0 and data is String and palette.icons.has(data)
	func _drop_data(_pos:Vector2,data:Variant)->void:
		palette.assign(slot,data)

func place(parent:Control,node:Control,x:int,y:int,width:int,height:int)->void:
	parent.add_child(node)
	node.position=Vector2(x,y)
	node.size=Vector2(width,height)

func setup(owner_node)->void:
	host=owner_node
	mouse_filter=MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	place(self,panel,340,65,912,476)
	var backdrop:=StyleBoxFlat.new()
	backdrop.bg_color=Color("122332f8")
	backdrop.set_corner_radius_all(10)
	panel.add_theme_stylebox_override("panel",backdrop)
	var title:=Label.new()
	title.text="CREATIVE INVENTORY     /     Click to equip   •   Drag to a slot   •   Right click to star"
	place(panel,title,24,12,850,32)
	search.placeholder_text="Search voxels"
	place(panel,search,24,54,484,40)
	for id in ["All voxels","Structure","Decor","Favorites","Recent"]: category.add_item(id)
	category.select(0)
	place(panel,category,525,54,190,40)
	var back:=Button.new()
	back.text="Build   [E]"
	back.pressed.connect(func(): host.set_building(true))
	place(panel,back,735,54,152,40)
	var scroll:=ScrollContainer.new()
	place(panel,scroll,24,110,866,350)
	tiles.columns=7
	scroll.add_child(tiles)
	search.text_changed.connect(func(_s): filter_tiles())
	category.item_selected.connect(func(_i): filter_tiles())
	for i in 9:
		var b:=Tile.new()
		b.palette=self
		b.slot=i
		b.expand_icon=true
		b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER
		b.focus_mode=FOCUS_NONE
		b.pressed.connect(select.bind(i))
		place(self,b,310+i*74,624,70,72)
		var number:=Label.new()
		number.text=str(i+1)
		number.mouse_filter=MOUSE_FILTER_IGNORE
		place(b,number,4,0,15,20)
		buttons.append(b)
	caption.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	caption.mouse_filter=MOUSE_FILTER_IGNORE
	caption.add_theme_constant_override("outline_size",6)
	place(self,caption,150,577,980,40)
	cross.text="+"
	cross.visible=false
	cross.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	cross.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	cross.mouse_filter=MOUSE_FILTER_IGNORE
	cross.add_theme_constant_override("outline_size",5)
	place(self,cross,625,345,30,30)
	var config:=ConfigFile.new()
	if config.load("user://creative.cfg")==OK:
		var saved=config.get_value("bar","ids",[])
		if saved is Array and saved.size()==9:
			for i in 9:
				if Lib.voxels.has(saved[i]): ids[i]=saved[i]
		favorites=config.get_value("bar","stars",[])

func persist()->void:
	var config:=ConfigFile.new()
	config.set_value("bar","ids",ids)
	config.set_value("bar","stars",favorites)
	config.save("user://creative.cfg")

func thumbnail(id:String)->Texture2D:
	var view:=SubViewport.new()
	view.size=Vector2i(96,96)
	view.transparent_bg=true
	view.own_world_3d=true
	view.render_target_update_mode=SubViewport.UPDATE_ONCE
	add_child(view)
	var cam:=Camera3D.new()
	view.add_child(cam)
	cam.projection=Camera3D.PROJECTION_ORTHOGONAL
	cam.size=1.84
	cam.position=Vector3(2,1.6,3)
	cam.look_at(Vector3.ZERO)
	var light:=DirectionalLight3D.new()
	view.add_child(light)
	light.rotation_degrees=Vector3(-50,28,0)
	var volume:=Volume.new()
	volume.voxel(id,Vector3.ZERO,Vector3.ONE,0,"ffffff")
	var mesh:=MeshInstance3D.new()
	mesh.mesh=volume.surface.commit()
	view.add_child(mesh)
	return view.get_texture()

func refresh()->void:
	for child in get_children():
		if child is SubViewport: child.queue_free()
	icons.clear()
	for id in Lib.voxels: icons[id]=thumbnail(id)
	select(active)
	filter_tiles()

func filter_tiles()->void:
	for child in tiles.get_children():
		tiles.remove_child(child)
		child.queue_free()
	for id in (recent if category.selected==4 else Lib.voxels.keys()):
		var shape:String=Lib.voxels[id].shape
		var structure:=shape in ["cube","stairs","slope","slab","column","column_base","window"]
		if category.selected==1 and not structure: continue
		if category.selected==2 and structure: continue
		if category.selected==3 and not favorites.has(id): continue
		if not search.text.strip_edges().is_empty() and not (id+" "+shape).contains(search.text.strip_edges().to_lower().replace(" ","_")): continue
		var tile:=Tile.new()
		tile.palette=self
		tile.voxel=id
		tile.text=("★ " if favorites.has(id) else "")+id.capitalize()
		tile.tooltip_text=id
		tile.clip_text=true
		tile.add_theme_font_size_override("font_size",13)
		tile.custom_minimum_size=Vector2(116,109)
		tile.icon=icons[id]
		tile.expand_icon=true
		tile.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER
		tile.vertical_icon_alignment=VERTICAL_ALIGNMENT_TOP
		tile.pressed.connect(equip.bind(id))
		tile.gui_input.connect(star.bind(id))
		tiles.add_child(tile)

func star(event:InputEvent,id:String)->void:
	if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_RIGHT:
		if id in favorites: favorites.erase(id)
		else: favorites.append(id)
		persist()
		filter_tiles.call_deferred()

func equip(id:String)->void:
	assign(active,id)

func assign(slot:int,id:String)->void:
	ids[slot]=id
	recent.erase(id)
	recent.push_front(id)
	select(slot)
	persist()
	if category.selected==4: filter_tiles.call_deferred()

func select(index:int)->void:
	active=posmod(index,9)
	for i in 9:
		var b:Tile=buttons[i]
		b.voxel=ids[i]
		b.tooltip_text=ids[i]
		b.icon=icons.get(ids[i])
		var style:=StyleBoxFlat.new()
		style.bg_color=Color("205866" if i==active else "102030ed")
		style.border_color=Color("ffcc67" if i==active else "45657b")
		style.set_border_width_all(3 if i==active else 1)
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override("normal",style)
	update_caption()

func update_caption()->void:
	caption.text="%s   •   %d°      |      E  Inventory     R  Rotate     G  Grid     A  Anchor     •     %d blocks"%[ids[active].capitalize(),host.turns*90,host.blocks.size()]
