extends Node3D

const Volume = preload("res://volume.gd")
var camera:=Camera3D.new()
var heroes: Array[Node3D]=[]
var limbs: Array[Array]=[]
var trail: Array[Vector2]=[]
var pos:=Vector2(0,4)
var yaw:=0.28
var zoom:=6.0
var distance:=0.0
var frame:=0
var demo:=OS.get_cmdline_user_args().has("--capture")
var started:=Time.get_ticks_msec()
var hud:=CanvasLayer.new()

func ground(x:int,z:int)->float:
 if x < -4 and x > -9: return 0.0 if abs(z-1)<=1 else -0.75
 if z< -3 and abs(x)<5: return 1.0
 if z==-3 and x==2: return 0.5
 if abs(x)>9 or z< -8: return 1.0+floorf((sin(x*0.67)+cos(z*0.64)+2.0)*0.85)
 return 0.0

func floor_at(p:Vector2)->float:
 var x:=roundi(p.x)
 var z:=roundi(p.y)
 if z==-3:
  var f:=clampf(-p.y-2.5,0,1)
  if x==-2: return f
  if abs(x)<=1: return ceilf(f*4)*0.25
 return ground(x,z)

func chunk(cx:int,cz:int)->void:
 var v:=Volume.new()
 for x in range(cx*16,cx*16+16):
  for z in range(cz*16,cz*16+16):
   var h:=ground(x,z)
   var path:bool=abs(x)<=1 or abs(z-1)<=1
   var water:=h<0
   var col:String=["78a451","84af5b","91b85e","7fa952"].pick_random()
   if path: col=["d4ab72","ce9b60","e1b982"].pick_random()
   if water: col=["288e9c","38a8ae","349fad"].pick_random()
   if x< -4 and x> -9 and path: col="945839"
   v.block(Vector3(x,(h-3)*0.5,-z),Vector3(1,h+3,1),col)
   if z==-3 and x==-2: v.block(Vector3(x,0.5,3),Vector3.ONE,"af9985",true)
   if z==-3 and abs(x)<=1:
    for s in 4: v.block(Vector3(x,s*0.25+0.125,2.625+s*0.25),Vector3(1,0.25,0.25),"bfa58b")
   if water or path or (abs(x)<5 and z>=-8): continue
   if randf()<0.13:
    v.block(Vector3(x,h+1,-z),Vector3(0.4,2,0.4),"633a26")
    for j in 4:
     v.block(Vector3(x,h+1.6+j*0.78,-z),Vector3(2.4-j*0.54,1.05,2.4-j*0.54),["194c41","22634a","367e4a","67a451"][j])
   elif randf()<0.45:
    v.block(Vector3(x,h+0.15,-z),Vector3(0.13,0.3,0.13),"e5ae38")
 v.attach(self)

func barrel(x:float,z:float)->void:
 var data:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://barrel.json"))
 var v:=Volume.new()
 for y in data.layers.size():
  for i in 8:
   for j in 8:
    if Vector2(i-3.5,j-3.5).length()>data.layers[y]*0.5: continue
    var c:String="374555" if y in data.hoops else data.oak[(i+j)%3]
    v.block(Vector3(i-3.5,y+0.5,j-3.5)*float(data.pitch),Vector3.ONE*float(data.pitch),c)
 v.attach(self,Vector3(x,ground(roundi(x),roundi(z)),-z))

func hero(color:String)->void:
 var body:=Node3D.new()
 add_child(body)
 heroes.append(body)
 var v:=Volume.new()
 v.block(Vector3(0,0.86,0),Vector3(0.55,0.67,0.35),color)
 v.block(Vector3(0,0.71,0),Vector3(0.58,0.12,0.4),"58392c")
 v.block(Vector3(0,1.44,0),Vector3(0.56,0.51,0.51),"d99563")
 v.block(Vector3(0,1.67,0),Vector3(0.61,0.2,0.58),"442a24")
 v.block(Vector3(0,1.46,-0.23),Vector3(0.61,0.38,0.18),"442a24")
 v.block(Vector3(0,1.19,0),Vector3(0.62,0.13,0.45),"e7ac4d")
 v.block(Vector3(0,0.95,-0.23),Vector3(0.52,0.46,0.22),"8f512e")
 for side in [-1,1]:
  v.block(Vector3(side*0.13,1.43,0.26),Vector3(0.07,0.1,0.025),"322439")
 v.attach(body)
 var parts: Array=[]
 for side in [-1,1]:
  for arm in [false,true]:
   var piece:=Volume.new()
   piece.block(Vector3(0,-0.21,0),Vector3(0.2,0.43,0.26),color if arm else "3e4351")
   piece.block(Vector3(0,-0.49,0.02),Vector3(0.22,0.2,0.3),"543632")
   if arm and side==1:
    piece.block(Vector3(0,-0.48,0.52),Vector3(0.09,0.105,0.82),"c9e6ef")
    piece.block(Vector3(0,-0.48,0.2),Vector3(0.12,0.39,0.09),"f4b24f")
   parts.append(piece.attach(body,Vector3(side*(0.39 if arm else 0.15),1.14 if arm else 0.59,0)))
 limbs.append(parts)

func _ready()->void:
 seed(42)
 for cx in [-1,0]:
  for cz in [-1,0]: chunk(cx,cz)
 barrel(2,0)
 barrel(2.9,0.3)
 barrel(-2.8,-5)
 for color in ["ad4033","3367a1","684c94"]: hero(color)
 for i in 60: trail.append(pos+Vector2(0,i*0.05))
 var env:=Environment.new()
 env.background_mode=Environment.BG_COLOR
 env.background_color=Color("accfdb")
 env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
 env.ambient_light_color=Color("e2ecff")
 env.ambient_light_energy=0.46
 env.fog_enabled=true
 env.fog_density=0.009
 env.fog_light_color=Color("b1d6dc")
 camera.environment=env
 camera.fov=52
 add_child(camera)
 var sun:=DirectionalLight3D.new()
 sun.rotation_degrees=Vector3(-50,-45,0)
 sun.shadow_enabled=true
 sun.light_energy=0.36
 add_child(sun)
 add_child(hud)
 var label:=Label.new()
 label.text="ERELIA     /     FRONTIER     •     01"
 label.position=Vector2(26,20)
 label.add_theme_font_size_override("font_size",22)
 label.add_theme_constant_override("outline_size",7)
 hud.add_child(label)
 var help:=Label.new()
 help.text="ZQSD / WASD    Move       •       RMB    Orbit       •       Wheel    Zoom       •       R    Reset       •       F2    HUD"
 help.position=Vector2(26,664)
 help.add_theme_constant_override("outline_size",6)
 hud.add_child(help)

func _input(event:InputEvent)->void:
 if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
  yaw-=event.relative.x*0.006
 if event is InputEventMouseButton and event.pressed:
  if event.button_index==MOUSE_BUTTON_WHEEL_UP: zoom=maxf(4.0,zoom-0.5)
  if event.button_index==MOUSE_BUTTON_WHEEL_DOWN: zoom=minf(9.0,zoom+0.5)
 if event is InputEventKey and event.pressed:
  if event.keycode==KEY_F2: hud.visible=not hud.visible
  if event.keycode==KEY_R: get_tree().reload_current_scene()
  if event.keycode==KEY_ESCAPE: get_tree().quit()

func _process(delta:float)->void:
 var dir:=Vector2(int(Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_Q))-int(Input.is_key_pressed(KEY_D)),int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_Z))).normalized().rotated(-yaw)
 if demo: dir=Vector2.UP
 var step:=dir*(0.1 if demo else minf(delta*3.4,0.12))
 var target:=pos+step
 if abs(target.x)<4.4 and abs(target.y)<7.8 and absf(floor_at(target)-floor_at(pos))<=0.51 and target.distance_to(Vector2(2,0))>0.74 and target.distance_to(Vector2(2.9,0.3))>0.74 and target.distance_to(Vector2(-2.8,-5))>0.74:
  distance+=step.length()
  pos=target
 if pos.distance_to(trail[0])>=0.05:
  trail.push_front(pos)
  trail.pop_back()
 var idx:=0
 var length:=0.0
 for i in 3:
  while idx<trail.size()-1 and length<1.6:
   length+=trail[idx].distance_to(trail[idx+1])
   idx+=1
  var p:=pos if i==0 else trail[idx]
  if i>0: p.x+=(-1.03 if i==1 else 1.03)
  var body:=heroes[i]
  var dest:=Vector3(p.x,floor_at(p),-p.y)
  var diff:=dest-body.position
  if diff.length_squared()>0.00001: body.rotation.y=atan2(diff.x,diff.z)
  body.position=dest
  for j in 4:
   limbs[i][j].rotation.x=sin(distance*4-i)*0.55*(1 if j in [0,3] else -1) if dir!=Vector2.ZERO else 0.0
 var focus:=heroes[0].position+Vector3(0,0.86,0)
 camera.position=focus+Vector3(sin(yaw),0.74,-cos(yaw))*zoom
 camera.look_at(focus)
 frame+=1
 if demo and frame in [11,84,104]:
  if frame==104: assert(heroes[2].position.y==1.0)
  var shot:=frame
  await RenderingServer.frame_post_draw
  print("Frame ",shot," at ",pos," time_ms ",Time.get_ticks_msec()-started)
  get_viewport().get_texture().get_image().save_png("res://Erelia-%d.png"%shot)
  if shot==104: get_tree().quit()
