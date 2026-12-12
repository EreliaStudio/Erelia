extends Control
const Lib=preload("res://voxel_library.gd")
var editor
var source:=OptionButton.new()
var mode:=OptionButton.new()
var snap:=CheckBox.new()
var pixel_width:=SpinBox.new()
var pixel_height:=SpinBox.new()
var dialog:=FileDialog.new()
var zoom:=1.0
var pan:=Vector2.ZERO
var handle:=-1
var region_start:=Vector2.INF
var region_end:=Vector2.ZERO
var remembered:=[]
var undone:=[]
var copied:=[]
var info:=Label.new()

func setup(owner)->void:
	editor=owner
	position=Vector2(812,58)
	size=Vector2(456,646)
	var bg:=ColorRect.new()
	bg.color=Color("101c29")
	bg.size=size
	add_child(bg)
	var controls:=VBoxContainer.new()
	controls.position=Vector2(12,10)
	controls.custom_minimum_size.x=432
	add_child(controls)
	var bar:=HBoxContainer.new()
	controls.add_child(bar)
	editor.option(bar,source,["Built-in sheet","Imported PNG"])
	source.set_item_disabled(1,not Lib.imported)
	source.item_selected.connect(change_source)
	editor.host.button(bar,"Import PNG",browse)
	editor.host.button(bar,"Fit",fit)
	var view:Control=editor.mapping_view
	view.custom_minimum_size=Vector2(432,432)
	view.clip_contents=true
	view.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
	view.draw.connect(draw_sheet)
	view.gui_input.connect(input_sheet)
	controls.add_child(view)
	controls.add_child(info)
	bar=HBoxContainer.new()
	controls.add_child(bar)
	editor.option(bar,mode,["Select tile","Edit UV","Box UV"])
	mode.item_selected.connect(func(_i): view.queue_redraw())
	snap.text="Pixel snap"
	snap.button_pressed=true
	bar.add_child(snap)
	bar=HBoxContainer.new()
	controls.add_child(bar)
	var label:=Label.new()
	label.text="Tile W / H"
	bar.add_child(label)
	for spin in [pixel_width,pixel_height]:
		editor.field(bar,spin,1,2048,16)
		spin.value_changed.connect(func(_n): view.queue_redraw())
		spin.editable=false
	var help:=Label.new()
	help.text="Wheel   Zoom     •     Middle drag   Pan"
	controls.add_child(help)
	dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	dialog.access=FileDialog.ACCESS_FILESYSTEM
	dialog.filters=PackedStringArray(["*.png ; PNG spritesheet"])
	dialog.title="Import a shared spritesheet"
	dialog.file_selected.connect(import_file)
	editor.host.hud.add_child(dialog)

func browse()->void:
	dialog.popup_centered_ratio(0.75)

func import_file(path:String)->void:
	var image:=Lib.read_sheet(path)
	if not image:
		editor.status.text="Choose a valid PNG, up to 2048 × 2048."
		return
	if Lib.imported:
		editor.host.ask("Replace the shared PNG for all imported mappings?",install.bind(image))
	else: install(image)

func install(image:Image)->void:
	if Lib.install_sheet(image)!=OK:
		editor.status.text="Could not save the image."
		return
	source.set_item_disabled(1,false)
	if editor.tabs.current_tab!=2: editor.tabs.current_tab=2
	change_source(1)
	editor.status.text="Sheet imported. Choose a tile or draw a UV box."

func change_source(index:int)->void:
	source.select(index)
	for spin in [pixel_width,pixel_height]: spin.editable=index==1
	mode.select(0)
	fit()

func fit()->void:
	zoom=1
	pan=Vector2.ZERO
	editor.mapping_view.queue_redraw()

func dimensions()->Vector2:
	return Vector2(Lib.imported.get_size()) if source.selected==1 and Lib.imported else Vector2(128,128)

func tile_size()->Vector2:
	return Vector2(pixel_width.value,pixel_height.value) if source.selected==1 else Vector2(16,16)

func scale_factor()->float:
	var extent:=dimensions()
	return 416.0/maxf(extent.x,extent.y)*zoom

func origin()->Vector2:
	return editor.mapping_view.size/2+pan-dimensions()*scale_factor()/2

func mapping()->Array:
	return editor.faces[editor.face.selected]

func applies()->bool:
	return editor.face.selected>=0 and (mapping()[0]<0)==(source.selected==1)

func coords(uv:Array)->Vector2:
	var pixel:=Vector2(uv[0],uv[1])
	if source.selected==1: return pixel*(dimensions()-Vector2.ONE)
	return Vector2(Lib.tile_pos(int(mapping()[0])))+pixel*15

func project(uv:Array)->Vector2:
	return origin()+(coords(uv)+Vector2.ONE*0.5)*scale_factor()

func draw_sheet()->void:
	var view:Control=editor.mapping_view
	var origin_px:=origin()
	var extent:=dimensions()
	var scale_px:=scale_factor()
	var bounds:=Rect2(origin_px,extent*scale_px)
	view.draw_rect(Rect2(Vector2.ZERO,view.size),Color("273847"))
	view.draw_texture_rect(Lib.imported_texture if source.selected==1 else Lib.texture,bounds,false)
	var step:=tile_size()
	for axis in 2:
		if step[axis]*scale_px<5: continue
		var p:=origin_px
		for i in range(0,int(extent[axis])+1,int(step[axis])):
			p[axis]=origin_px[axis]+i*scale_px
			var q:=p
			q[1-axis]+=bounds.size[1-axis]
			view.draw_line(p,q,Color("19334477"))
	info.text="%d × %d px     •     %.1f×     •     %s"%[extent.x,extent.y,zoom,mode.get_item_text(mode.selected)]
	if region_start.is_finite(): view.draw_rect(Rect2(region_start,region_end-region_start).abs(),Color("ffb747"),false,2)
	if not applies(): return
	var uv:Array=mapping()[1]
	var f:Array=Lib.shapes[editor.selected(editor.voxel_shapes)].visual.faces[editor.face.selected]
	for i in uv.size():
		var p:=project(uv[i])
		var q:=project(uv[(i+1)%uv.size()])
		view.draw_line(p,q,Color("172333"),4)
		view.draw_line(p,q,Color("ffbf43"),2)
	for i in uv.size():
		var p:=project(uv[i])
		view.draw_circle(p,7,Color("142337"))
		view.draw_circle(p,5,Color("ffb741") if editor.corner.selected==i else Color.WHITE)
		var offset:=Vector2(8 if p.x<380 else -44,-8 if p.y>20 else 22)
		view.draw_string_outline(ThemeDB.fallback_font,p+offset,"V%d"%f[i],HORIZONTAL_ALIGNMENT_LEFT,-1,14,4,Color("132433"))
		view.draw_string(ThemeDB.fallback_font,p+offset,"V%d"%f[i],HORIZONTAL_ALIGNMENT_LEFT,-1,14)

func remember()->void:
	remembered.append([editor.face.selected,editor.faces.duplicate(true)])
	if remembered.size()>48: remembered.pop_front()
	undone.clear()

func restore(from:Array,to:Array)->void:
	if from.is_empty(): return
	to.append([editor.face.selected,editor.faces.duplicate(true)])
	var state:Array=from.pop_back()
	editor.faces=state[1]
	editor.face.select(state[0])
	editor.sync_face()

func apply_region(lo:Vector2,hi:Vector2)->void:
	if source.selected!=1: return
	var extent:=dimensions()
	var a:=lo.floor().clamp(Vector2.ZERO,extent-Vector2.ONE)
	var b:Vector2=(hi.ceil()-Vector2.ONE).clamp(a,extent-Vector2.ONE)
	var denom:=(extent-Vector2.ONE).max(Vector2.ONE)
	remember()
	var region:=Rect2(a/denom,(b-a)/denom)
	var mesh:Dictionary=Lib.shapes[editor.selected(editor.voxel_shapes)].visual
	var vertices:=Lib.Poly.project_face(mesh,editor.face.selected,region)
	editor.faces[editor.face.selected]=[-1,vertices]
	editor.sync_face()

func set_point(position_px:Vector2)->void:
	var p:Vector2=(position_px-origin())/scale_factor()-Vector2.ONE*0.5
	if snap.button_pressed: p=p.round()
	if source.selected==0: p=(p-Vector2(Lib.tile_pos(int(mapping()[0]))))/15
	else: p=p/(dimensions()-Vector2.ONE).max(Vector2.ONE)
	p=p.clamp(Vector2.ZERO,Vector2.ONE)
	mapping()[1][handle]=[p.x,p.y]
	editor.sync_uv()

func input_sheet(event:InputEvent)->void:
	if event is InputEventMouseMotion:
		if event.button_mask&MOUSE_BUTTON_MASK_MIDDLE:
			pan+=event.relative
		elif handle>=0 and event.button_mask&MOUSE_BUTTON_MASK_LEFT: set_point(event.position)
		elif region_start.is_finite(): region_end=event.position
		editor.mapping_view.queue_redraw()
		return
	if not event is InputEventMouseButton: return
	var pixel:Vector2=(event.position-origin())/scale_factor()
	if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		zoom=clampf(zoom*(1.3 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.3),1,64)
		pan+=event.position-(origin()+pixel*scale_factor())
		editor.mapping_view.queue_redraw()
		return
	if event.button_index!=1: return
	if not event.pressed:
		handle=-1
		if region_start.is_finite():
			var first:Vector2=(region_start-origin())/scale_factor()
			region_start=Vector2.INF
			apply_region(first.min(pixel),first.max(pixel))
		return
	if mode.selected==1 and not applies():
		editor.status.text="Select a sprite on this sheet first."
		return
	if mode.selected==1 and applies():
		handle=editor.corner.selected
		for i in mapping()[1].size():
			if project(mapping()[1][i]).distance_to(event.position)<10:
				handle=i
				editor.corner.select(i)
				editor.sync_uv()
				remember()
				return
		remember()
		set_point(event.position)
		return
	if not Rect2(Vector2.ZERO,dimensions()).has_point(pixel): return
	if mode.selected==2:
		if source.selected==0:
			editor.status.text="Box UV requires an imported PNG."
			return
		region_start=event.position
		region_end=region_start
		return
	if source.selected==0:
		remember()
		mapping()[0]=floori(pixel.x/16)+8*floori(pixel.y/16)
		mapping()[1]=Lib.Poly.project_face(Lib.shapes[editor.selected(editor.voxel_shapes)].visual,editor.face.selected,Rect2(0,0,1,1))
		editor.sync_face()
	else:
		var low:Vector2=(pixel/tile_size()).floor()*tile_size()
		apply_region(low,low+tile_size())
