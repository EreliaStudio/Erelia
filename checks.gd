extends SceneTree

const Valley = preload("res://valley.gd")
const Volume = preload("res://volume.gd")
const Traveler = preload("res://traveler.gd")

func _initialize()->void:
	var a:=Valley.new()
	var b:=Valley.new()
	a.generate()
	b.generate(true)
	assert(a.chunks.size()==16)
	for key:Vector2i in a.chunks:
		assert(a.chunks[key].size()==4096)
		assert(a.chunks[key]==b.chunks[key])
	for x in [5,6,8,10]:
		var y:=0.0
		for direction in [1,-1]:
			for i in 81:
				var p:=Vector2(x,6.0+direction*(4-i*0.1))
				assert(a.can_walk(p,y))
				y=a.floor_at(p,y)
			assert(y==(3.0 if direction==1 else 0.0))
	for i in 4:
		assert(a.floor_at(Vector2(5,6.375-i*0.25),0)==(i+1)*0.25)
	assert(a.floor_at(Vector2(8,6),0)==0.5)
	assert(a.floor_at(Vector2(10,9),0)==0.5)
	assert(not a.can_walk(Vector2(7,3),0))
	assert(not a.can_walk(Vector2(-2,0),0))
	assert(not a.can_walk(Vector2(0,1.3),3))
	for z in range(-4,5): assert(a.floor_at(Vector2(1,z),0)==0)
	for x in range(-8,9): assert(a.floor_at(Vector2(x,0),3)==3)
	var hero:=Traveler.new()
	hero.create("147776")
	var count:=Volume.builds
	for i in 120: hero.stride(0.06,0.016)
	assert(Volume.builds==count)
	assert(hero.equipment.get_parent()==hero.limbs[3])
	hero.free()
	print("Terrain height checks passed")
	quit()
