extends RefCounted

const Poly=preload("res://poly.gd")

static func defaults(mesh:Dictionary)->Array:
	var result:=[]
	for i in mesh.faces.size():
		var f:Array=mesh.faces[i]
		var a:=Poly.vertex(mesh,f[0])
		var n:Vector3=(Poly.vertex(mesh,f[1])-a).cross(Poly.vertex(mesh,f[2])-a).normalized()
		var key:="side"
		if n.y>0.999: key="top"
		elif n.y< -0.999: key="bottom"
		result.append({"slot":key,"uv":Poly.project_face(mesh,i,Rect2(0,0,1,1))})
	return result

static func valid(mesh:Dictionary,surfaces:Variant)->bool:
	if not surfaces is Array or surfaces.size()!=mesh.faces.size() or surfaces.is_empty(): return false
	var maps:=[]
	for s in surfaces:
		if not s is Dictionary or not s.get("slot") is String or not s.slot.is_valid_identifier(): return false
		maps.append([0,s.get("uv")])
	return Poly.compatible(mesh,maps)

static func bindings(surfaces:Array,previous:Dictionary={},fallback:="stone")->Dictionary:
	var result:={}
	for s in surfaces: result[s.slot]=previous.get(s.slot,fallback)
	return result

static func valid_material(m:Variant)->bool:
	if not m is Dictionary or typeof(m.get("tile")) not in [TYPE_INT,TYPE_FLOAT]: return false
	if m.tile< -1 or m.tile>=64 or floorf(m.tile)!=m.tile: return false
	if not m.get("region") is Array or m.region.size()!=4: return false
	for n in m.region:
		if typeof(n) not in [TYPE_INT,TYPE_FLOAT] or n<0 or n>1: return false
	return m.region[0]<=m.region[2] and m.region[1]<=m.region[3]

static func material(tile:int)->Dictionary:
	return {"tile":tile,"region":[0,0,1,1]}

# The resolved per-corner values live only in the render cache.
static func resolve(surfaces:Array,slots:Dictionary,palette:Dictionary)->Array:
	var result:=[]
	for s in surfaces:
		var id:String=slots.get(s.slot,"")
		if not palette.has(id): return []
		var m:Dictionary=palette[id]
		var r:Array=m.region
		var coords:=[]
		for p in s.uv:
			coords.append([lerpf(r[0],r[2],p[0]),lerpf(r[1],r[3],p[1])])
		result.append([int(m.tile),coords])
	return result

# Preserve legacy per-face overrides. Incompatible UV layouts get their own
# shape, never a rewrite of a shared layout or a change to the original file.
static func migrate(data:Dictionary,palette:Dictionary)->Dictionary:
	var shapes:={}
	var voxels:={}
	var layouts:={}
	for id in data.shapes:
		var shape:Variant=data.shapes[id]
		if not shape is Dictionary or not Poly.valid(shape.get("visual")) or not Poly.valid(shape.get("collision")): continue
		shapes[id]=shape.duplicate(true)
		shapes[id].surfaces=defaults(shape.visual)
	for id in data.voxels:
		var spec:Variant=data.voxels[id]
		if not spec is Dictionary or not shapes.has(spec.get("shape")): continue
		var base:String=spec.shape
		var mesh:Dictionary=shapes[base].visual
		if not Poly.compatible(mesh,spec.get("faces")): continue
		var surfaces:=[]
		var slots:={}
		for i in spec.faces.size():
			var entry:Array=spec.faces[i]
			var key:="face_%d"%i
			var index:=int(entry[0])
			var name:="legacy_sheet" if index<0 else "legacy_tile_%d"%index
			palette[name]=material(index)
			slots[key]=name
			surfaces.append({"slot":key,"uv":entry[1].duplicate(true)})
		var target:=base
		if layouts.has(base) and shapes[base].surfaces!=surfaces:
			target=base+"_"+id
			while shapes.has(target): target+="_copy"
			shapes[target]=shapes[base].duplicate(true)
		layouts[base]=true
		shapes[target].surfaces=surfaces
		voxels[id]={"shape":target,"slots":slots}
	return {"shapes":shapes,"voxels":voxels,"materials":palette}
