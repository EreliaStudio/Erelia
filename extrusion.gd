extends RefCounted

const Poly=preload("res://poly.gd")
const NORMALS:=[Vector3.UP,Vector3.DOWN,Vector3.FORWARD,Vector3.BACK,Vector3.RIGHT,Vector3.LEFT]
var face:=0
var divisions:=8
var snap:=true
var path:=PackedVector2Array()
var closed:=false
var depth:=0.0
var pulling:=false
var hover:=Vector2.INF
var start:=Vector2.ZERO
var previous:=0.0

func clear()->void:
	path.clear()
	closed=false
	depth=0
	pulling=false
	hover=Vector2.INF

func normal()->Vector3:
	return NORMALS[face]

# Orthonormal work plane. The cross product points into the unit cube.
func point(p:Vector2,h:=0.0)->Vector3:
	var n:=normal()
	var u:=Vector3.RIGHT if n.x==0 else Vector3.BACK
	return Vector3.ONE*0.5+n*(h-0.5)+u*(p.x-0.5)+n.cross(u)*(p.y-0.5)

func hit(camera:Camera3D,pos:Vector2)->Vector2:
	var n:=normal()
	var hit_point:Variant=Plane(n,-0.5).intersects_ray(camera.project_ray_origin(pos),camera.project_ray_normal(pos))
	if hit_point==null: return Vector2.INF
	var origin:=point(Vector2.ZERO)
	var offset:Vector3=hit_point+Vector3.ONE*0.5-origin
	var p:=Vector2(offset.dot(point(Vector2.RIGHT)-origin),offset.dot(point(Vector2.DOWN)-origin))
	if p.x< -0.0001 or p.x>1.0001 or p.y< -0.0001 or p.y>1.0001: return Vector2.INF
	if snap: p=p.snapped(Vector2.ONE/divisions)
	return p.clamp(Vector2.ZERO,Vector2.ONE)

func append(p:Vector2)->bool:
	if closed or not p.is_finite() or p.x<0 or p.y<0 or p.x>1 or p.y>1: return false
	for q in path:
		if p.distance_to(q)<0.0001: return false
	if path.size()>1:
		for i in range(path.size()-2):
			if Geometry2D.segment_intersects_segment(path[i],path[i+1],path[-1],p)!=null: return false
	path.append(p)
	return true

func close()->bool:
	if path.size()<3 or closed: return false
	var clean:=PackedVector2Array()
	for i in path.size():
		var a:=path[i]-path[i-1]
		var b:=path[(i+1)%path.size()]-path[i]
		if absf(a.cross(b))<0.000001:
			if a.dot(b)<=0: return false
		else: clean.append(path[i])
	if clean.size()<3: return false
	for i in clean.size():
		for j in range(i+2,clean.size()):
			if i==0 and j==clean.size()-1: continue
			if Geometry2D.segment_intersects_segment(clean[i],clean[(i+1)%clean.size()],clean[j],clean[(j+1)%clean.size()])!=null: return false
	if Geometry2D.triangulate_polygon(clean).size()!=3*(clean.size()-2): return false
	if Geometry2D.is_polygon_clockwise(clean): clean.reverse()
	path=clean
	closed=true
	return true

func set_depth(distance:float)->void:
	depth=clampf(snappedf(distance,1.0/divisions) if snap else distance,0,1)

func build(base:Dictionary)->Dictionary:
	if not closed or depth<0.0001: return base
	var m:=base.duplicate(true)
	var offset:int=m.vertices.size()
	var count:=path.size()
	for h in [0.0,depth]:
		for p in path: Poly.add(m,point(p,h))
	var indices:=Geometry2D.triangulate_polygon(path)
	for i in range(0,indices.size(),3):
		var a:=indices[i]+offset
		var b:=indices[i+1]+offset
		var c:=indices[i+2]+offset
		m.faces.append([c,b,a])
		m.faces.append([a+count,b+count,c+count])
	for i in count:
		var a:=offset+i
		var b:=offset+(i+1)%count
		m.faces.append([a,b,b+count,a+count])
	return m

func screen(camera:Camera3D,p:Vector2,h:=0.0)->Vector2:
	return camera.unproject_position(point(p,h)-Vector3.ONE*0.5)

func center()->Vector2:
	var sum:=Vector2.ZERO
	for p in path: sum+=p
	return sum/maxi(1,path.size())

func axis(camera:Camera3D)->Vector2:
	var p:=center()
	var d:=screen(camera,p,1)-screen(camera,p)
	return Vector2.UP*200 if d.length()<65 else d

func tip(camera:Camera3D)->Vector2:
	return screen(camera,center(),depth)+axis(camera).normalized()*65

func drag(camera:Camera3D,pos:Vector2)->void:
	var direction:=axis(camera)
	var p:=center()
	var d0:=screen(camera,p)
	var d1:=screen(camera,p,1)
	var delta:=(pos-start).dot(direction)/direction.length_squared()
	if d0.distance_to(d1)<65:
		set_depth(previous+delta)
		return
	var t:=clampf((screen(camera,p,previous)-d0).dot(direction)/direction.length_squared()+delta,0,1)
	var eye:=camera.get_camera_transform()
	var z0:float=-(eye.affine_inverse()*(point(p)-Vector3.ONE*0.5)).z
	var z1:float=-(eye.affine_inverse()*(point(p,1)-Vector3.ONE*0.5)).z
	set_depth(t*z0/lerpf(z1,z0,t))

func draw(out:Control,camera:Camera3D)->void:
	var frame:=PackedVector2Array()
	for p in [Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.DOWN]: frame.append(screen(camera,p))
	if absf((frame[1]-frame[0]).cross(frame[2]-frame[0]))>1: out.draw_colored_polygon(frame,Color("65d9ce17"))
	for i in 4: out.draw_line(frame[i],frame[(i+1)%4],Color("72e4d6"),2,true)
	if snap:
		for x in divisions+1:
			for y in divisions+1:
				out.draw_circle(screen(camera,Vector2(x,y)/divisions),2.3,Color("b1e6e3aa"))
	var ring:=PackedVector2Array()
	for p in path: ring.append(screen(camera,p,depth))
	if closed:
		if absf((frame[1]-frame[0]).cross(frame[2]-frame[0]))>1: out.draw_colored_polygon(ring,Color("efab4244"))
		for i in ring.size(): out.draw_line(ring[i],ring[i-1],Color("ffbf50"),3,true)
		var d:=axis(camera).normalized()
		var end:=tip(camera)
		var base:=screen(camera,center(),depth)
		out.draw_line(base,end-d*10,Color("152539"),9,true)
		out.draw_line(base,end-d*10,Color("ffbb3c"),5,true)
		out.draw_circle(base,6,Color("ffbb3c"))
		out.draw_colored_polygon(PackedVector2Array([end,end-d*22+d.orthogonal()*11,end-d*22-d.orthogonal()*11]),Color("ffbb3c"))
		out.draw_string(ThemeDB.fallback_font,end+Vector2(12,-5),"%.3f m"%depth,HORIZONTAL_ALIGNMENT_LEFT,-1,18)
	else:
		if ring.size()>1: out.draw_polyline(ring,Color("ffbf50"),3,true)
		if hover.is_finite():
			var cursor:=screen(camera,hover)
			if not ring.is_empty(): out.draw_dashed_line(ring[-1],cursor,Color.WHITE,2,6)
			out.draw_circle(cursor,6,Color.WHITE,false,2,true)
		for p in ring: out.draw_circle(p,5,Color("ffbf50"))
		if ring.size()>=3: out.draw_circle(ring[0],11,Color("ffbf50"),false,2,true)
