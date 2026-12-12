extends RefCounted

# Normalized XYZ coordinates. Faces reference shared vertex indices in perimeter order.
static func empty()->Dictionary:
	return {"vertices":[],"faces":[]}

static func vertex(mesh:Dictionary,i:int)->Vector3:
	var p:Array=mesh.vertices[i]
	return Vector3(p[0],p[1],p[2])

static func add(mesh:Dictionary,p:Vector3)->int:
	p=p.clamp(Vector3.ZERO,Vector3.ONE)
	mesh.vertices.append([p.x,p.y,p.z])
	return mesh.vertices.size()-1

static func box(mesh:Dictionary,lo:Vector3,hi:Vector3)->void:
	var start:int=mesh.vertices.size()
	for i in 8:
		add(mesh,lo+(hi-lo)*Vector3(i&1,(i>>1)&1,i>>2))
	for quad in [[0,2,3,1],[4,5,7,6],[0,4,6,2],[1,3,7,5],[2,6,7,3],[0,1,5,4]]:
		var f:=[]
		for k in quad: f.append(start+k)
		mesh.faces.append(f)

static func revolve(profile:Array,sides:int)->Dictionary:
	var mesh:=empty()
	for ring in profile.size():
		var radius:float=profile[ring][1]
		var y:float=profile[ring][0]
		for k in sides:
			var a:=k*TAU/sides
			add(mesh,Vector3(0.5+radius*cos(a),y,0.5+radius*sin(a)))
		if ring>0:
			for k in sides:
				var p:=(ring-1)*sides+k
				var q:=(ring-1)*sides+(k+1)%sides
				mesh.faces.append([p,p+sides,q+sides,q])
	var end:=(profile.size()-1)*sides
	for k in range(1,sides-1):
		mesh.faces.append([0,k,k+1])
		mesh.faces.append([end,end+k+1,end+k])
	return mesh

static func examples()->Dictionary:
	var cube:=empty()
	box(cube,Vector3.ZERO,Vector3.ONE)
	var wedge:={"vertices":[[0,0,0],[1,0,0],[0,0,1],[1,0,1],[0,1,0],[1,1,0]],"faces":[[0,4,5,1],[0,2,4],[1,5,3],[4,2,3,5],[0,1,3,2]]}
	var window:=empty()
	for x in [0.0,0.86]: box(window,Vector3(x,0,0.32),Vector3(x+0.14,1,0.68))
	for y in [0.0,0.86]:
		box(window,Vector3(0.14,y,0.32),Vector3(0.86,y+0.14,0.68))
	box(window,Vector3(0.47,0.14,0.45),Vector3(0.53,0.86,0.55))
	box(window,Vector3(0.14,0.47,0.45),Vector3(0.86,0.53,0.55))
	var stairs:=empty()
	for k in 4: box(stairs,Vector3(0,0,k*0.25),Vector3(1,1-k*0.25,(k+1)*0.25))
	var base:=revolve([[0.16,0.48],[0.25,0.48],[0.48,0.31],[0.58,0.35],[0.66,0.31],[1,0.31]],12)
	box(base,Vector3.ZERO,Vector3(1,0.16,1))
	return {"cube":cube,"slope":wedge,"stairs":stairs,"column_base":base,"column":revolve([[0,0.31],[1,0.31]],12),"barrel":revolve([[0,0.39],[0.18,0.46],[0.5,0.5],[0.82,0.46],[1,0.39]],12),"window":window}

static func valid(mesh:Variant)->bool:
	if not mesh is Dictionary or not mesh.get("vertices") is Array or not mesh.get("faces") is Array: return false
	for p in mesh.vertices:
		if not p is Array or p.size()!=3: return false
		for n in p:
			if typeof(n) not in [TYPE_INT,TYPE_FLOAT] or n<0 or n>1: return false
	for f in mesh.faces:
		if not f is Array or f.size() not in [3,4]: return false
		for i in f.size():
			var n:Variant=f[i]
			if typeof(n) not in [TYPE_INT,TYPE_FLOAT] or n<0 or n>=mesh.vertices.size() or floorf(n)!=n: return false
			f[i]=int(n)
		for j in range(1,f.size()-1):
			var a:=vertex(mesh,f[0])
			if (vertex(mesh,f[j])-a).cross(vertex(mesh,f[j+1])-a).length_squared()<1e-14: return false
	return true

static func mapping(face:Array,tile:int)->Array:
	var uv:=[]
	for i in face.size(): uv.append([[0,1],[0,0],[1,0],[1,1]][i].duplicate())
	return [tile,uv]

static func mappings(mesh:Dictionary,tile:int)->Array:
	var result:=[]
	for f in mesh.faces: result.append(mapping(f,tile))
	return result

static func compatible(mesh:Dictionary,maps:Variant)->bool:
	if not maps is Array or maps.size()!=mesh.faces.size(): return false
	for i in maps.size():
		var entry:Variant=maps[i]
		if not entry is Array or entry.size()!=2 or typeof(entry[0]) not in [TYPE_INT,TYPE_FLOAT] or entry[0]< -1 or entry[0]>=64 or floorf(entry[0])!=entry[0]: return false
		if not entry[1] is Array or entry[1].size()!=mesh.faces[i].size(): return false
		for uv in entry[1]:
			if not uv is Array or uv.size()!=2: return false
			for n in uv:
				if typeof(n) not in [TYPE_INT,TYPE_FLOAT] or n<0 or n>1: return false
	return true

# Subdivide the four vertical panels of a unit cube before circularizing both rims.
static func round_box(mesh:Dictionary,sides:int,amount:float)->Dictionary:
	if sides%4!=0 or mesh.vertices.size()!=8 or mesh.faces.size()!=6: return {}
	var corners:={}
	for p in mesh.vertices:
		for n in p:
			if n!=0 and n!=1: return {}
		corners[Vector3(p[0],p[1],p[2])]=true
	if corners.size()!=8: return {}
	var result:=empty()
	for y in 2:
		for k in sides:
			var angle:=k*TAU/sides+PI/4
			var radial:=Vector3(cos(angle),0,sin(angle))
			var edge:=radial*0.5/maxf(absf(radial.x),absf(radial.z))
			add(result,Vector3(0.5,y,0.5)+edge.lerp(radial*0.5,clampf(amount,0,1)))
	for k in sides:
		var j:=(k+1)%sides
		result.faces.append([k,k+sides,j+sides,j])
	for k in range(1,sides-1):
		result.faces.append([0,k,k+1])
		result.faces.append([sides,sides+k+1,sides+k])
	return result

static func cut(mesh:Dictionary,height:float)->Dictionary:
	var out:Dictionary=mesh.duplicate(true)
	var edges:={}
	out.faces=[]
	for f in mesh.faces:
		var bottom:=[]
		var top:=[]
		for j in f.size():
			var first:int=f[j]
			var second:int=f[(j+1)%f.size()]
			var a:=vertex(mesh,first)
			var b:=vertex(mesh,second)
			if a.y<=height: bottom.append(first)
			if a.y>=height: top.append(first)
			if (a.y-height)*(b.y-height)<0:
				var key:=Vector2i(mini(first,second),maxi(first,second))
				if not edges.has(key): edges[key]=add(out,a.lerp(b,(height-a.y)/(b.y-a.y)))
				bottom.append(edges[key])
				top.append(edges[key])
		if top.size()<3 or bottom.size()<3 or top==bottom:
			out.faces.append(f.duplicate())
			continue
		for part in [bottom,top]:
			if part.size()<=4: out.faces.append(part)
			else:
				for j in range(1,part.size()-1): out.faces.append([part[0],part[j],part[j+1]])
	return out

static func scale_ring(mesh:Dictionary,height:float,factor:float)->void:
	for p in mesh.vertices:
		if absf(p[1]-height)<0.00001:
			for i in [0,2]: p[i]=clampf(0.5+(p[i]-0.5)*factor,0,1)

# Project onto the dominant axis and fit the result to the selected sprite.
static func project_face(mesh:Dictionary,index:int,region:Rect2)->Array:
	var face:Array=mesh.faces[index]
	var a:=vertex(mesh,face[0])
	var n:Vector3=(vertex(mesh,face[1])-a).cross(vertex(mesh,face[2])-a)
	var axis:=n.abs().max_axis_index()
	var points:Array[Vector2]=[]
	var bounds:=Rect2()
	for i in face:
		var p:=vertex(mesh,i)
		var q:Vector2
		match axis:
			0: q=Vector2(-signf(n.x)*p.z,-p.y)
			1: q=Vector2(p.x,signf(n.y)*p.z)
			_: q=Vector2(signf(n.z)*p.x,-p.y)
		bounds=Rect2(q,Vector2.ZERO) if points.is_empty() else bounds.expand(q)
		points.append(q)
	var coords:=[]
	for p in points:
		var uv:=region.position+region.size*((p-bounds.position)/bounds.size.max(Vector2.ONE*0.000001))
		coords.append([clampf(uv.x,0,1),clampf(uv.y,0,1)])
	return coords
