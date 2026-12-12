extends RefCounted

static func create(camera:Camera3D)->DirectionalLight3D:
	var env:=Environment.new()
	var sky:=Sky.new()
	var colors:=ProceduralSkyMaterial.new()
	colors.sky_top_color=Color("4986cb")
	colors.sky_horizon_color=Color("f9e8cf")
	colors.ground_horizon_color=colors.sky_horizon_color
	colors.ground_bottom_color=Color("719fdd")
	colors.ground_curve=0.36
	colors.sky_curve=0.38
	sky.sky_material=colors
	env.sky=sky
	env.background_mode=Environment.BG_SKY
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("d4e5ff")
	env.ambient_light_energy=0.46
	env.fog_enabled=true
	env.fog_density=0.00022
	env.fog_light_color=Color("b1d0e6")
	camera.environment=env
	camera.far=3200
	camera.fov=58
	var sun:=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-42,-32,0)
	sun.shadow_enabled=true
	sun.directional_shadow_max_distance=60
	sun.light_energy=0.54
	return sun
