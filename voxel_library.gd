extends RefCounted
const Poly=preload("res://poly.gd")
const FILE:="user://polygon_library.json"
const SHEET:="user://sprites.png"
static var shapes:Dictionary={}
static var voxels:Dictionary={}
static var atlas:Image
static var texture:ImageTexture
static func initialize()->void:
	if atlas: return
	atlas=Image.create(128,128,false,Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	for y in 16:
		for x in 16:
			var shade:=0.88+0.12*(hash(Vector2i(x,y))%17)/16.0
			atlas.set_pixel(x,y,Color(shade,shade,shade))
			for i in range(1,5):
				var color:=Color(["bc7944","8298a7","66a15b","e9ba62"][i-1])
				if y%8==0 or (x+8*(y/8))%16==0: color=color.darkened(0.35)
				atlas.set_pixel(i*16+x,y,color.darkened(1-shade))
			var wood:=Color("ad6532").darkened((x%4)*0.043+(1-shade))
			if x%4==0: wood=Color("734021")
			if y in [2,3,12,13]: wood=Color("586775") if y in [2,12] else Color("37454f")
			atlas.set_pixel(80+x,y,wood)
			var r:=Vector2(x-7.5,y-7.5).length()
			atlas.set_pixel(96+x,y,Color("d19a54").darkened(0.19 if int(r)%3==0 else 0.04))
	if FileAccess.file_exists(SHEET):
		var saved:=Image.load_from_file(SHEET)
		if saved and saved.get_size()==atlas.get_size():
			saved.convert(Image.FORMAT_RGBA8)
			atlas=saved
	texture=ImageTexture.create_from_image(atlas)
	var examples:=Poly.examples()
	for id in examples:
		var mesh:Dictionary=examples[id]
		shapes[id]={"visual":mesh,"collision":mesh.duplicate(true)}
		var name:String={"cube":"brick","stairs":"stone_stairs"}.get(id,id)
		var tile:=1 if id in ["cube","window"] else 2
		var maps:=Poly.mappings(mesh,tile)
		if id=="barrel":
			for i in maps.size():
				var f:Array=mesh.faces[i]
				maps[i][0]=5 if f.size()==4 else 6
				for j in f.size():
					var p:=Poly.vertex(mesh,f[j])
					maps[i][1][j]=[float(j>=2),1-p.y] if f.size()==4 else [p.x,p.z]
		voxels[name]={"shape":id,"faces":maps}
	if not FileAccess.file_exists(FILE): return
	var data:Variant=JSON.parse_string(FileAccess.get_file_as_string(FILE))
	if not data is Dictionary or not data.get("shapes") is Dictionary or not data.get("voxels") is Dictionary: return
	for id in data.shapes:
		var item:Variant=data.shapes[id]
		if item is Dictionary and Poly.valid(item.get("visual")) and Poly.valid(item.get("collision")): shapes[id]=item
	for id in data.voxels:
		var spec:Variant=data.voxels[id]
		if spec is Dictionary and shapes.has(spec.get("shape")) and Poly.compatible(shapes[spec.shape].visual,spec.get("faces")): voxels[id]=spec
	for spec in voxels.values():
		var mesh:Dictionary=shapes[spec.shape].visual
		if not Poly.compatible(mesh,spec.faces): spec.faces=Poly.mappings(mesh,0)

static func save()->Error:
	var file:=FileAccess.open(FILE+".tmp",FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_string(JSON.stringify({"shapes":shapes,"voxels":voxels}))
	file.flush()
	var error:=file.get_error()
	file.close()
	if error!=OK: return error
	return DirAccess.rename_absolute(FILE+".tmp",FILE)

static func tile_pos(id:int)->Vector2i:
	return Vector2i(id%8,id/8)*16
