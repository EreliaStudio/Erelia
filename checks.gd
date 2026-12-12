extends SceneTree

func _initialize() -> void:
 var scene = preload("res://frontier.gd").new()
 assert(scene.floor_at(Vector2(-2,-3))==0.5)
 assert(scene.floor_at(Vector2(2,-3))==0.5)
 for step in 4:
  assert(scene.floor_at(Vector2(0,-2.625-step*0.25))==(step+1)*0.25)
 assert(scene.floor_at(Vector2(0,-4))==1.0)
 assert(scene.floor_at(Vector2(0,0))==0.0)
 scene.camera.free()
 scene.hud.free()
 scene.free()
 print("Terrain height checks passed")
 quit()
