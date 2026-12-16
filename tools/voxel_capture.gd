extends SceneTree
# Capture frames of the voxel prototype at fixed poses (real GPU needed).
# godot --path . --script res://tools/voxel_capture.gd -- out=/tmp/x x0=.. z0=.. yaw=deg pitch=rad step=m frames=n height=180

var main: Node
var frame := 0
var args := {}

func arg(key: String, fallback: String) -> String:
	return args.get(key, fallback)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	main = load("res://voxel/voxel_main.tscn").instantiate()
	root.add_child(main)

func _pose(i: int) -> void:
	var yaw := deg_to_rad(float(arg("yaw", "0")))
	var stepm := float(arg("step", "0.068"))
	var x := float(arg("x0", "-2.27")) - sin(yaw) * stepm * i
	var z := float(arg("z0", "92")) - cos(yaw) * stepm * i
	main.yaw = yaw
	main.pitch = float(arg("pitch", "-0.06"))
	main.pos = Vector3(x, main.world.ground_height(x, z), z)
	main.eye_y = main.pos.y + main.EYE_HEIGHT
	main._place_camera()
	main.set_wind_time(float(arg("t0", "0")) + i / float(arg("fps", "60")))

func _process(_delta: float) -> bool:
	if main == null or not main.is_node_ready():
		return false
	if frame == 0:
		main.quality_index = main.heights.find(int(arg("height", "180")))
		main._resize()
		main.set_process(false)
		main.set_soft_mode(int(arg("soft", "3")))
		main.set_near_level(int(arg("near", "1")))
		main.set_far_level(int(arg("far", "0")))
		main.set_wind_level(int(arg("wind", "2")))
		main.set_smooth(int(arg("smooth", "0")), int(arg("area", "0")))
		for k in ["graze_columns", "graze_color"]:
			if args.has(k):
				main.world.terrain_material.set_shader_parameter(k, float(args[k]))
		if arg("debug_sides", "0") == "1":
			main.world.terrain_material.set_shader_parameter("debug_sides", true)
		DirAccess.make_dir_recursive_absolute(arg("out", "/tmp/voxel"))
	var warm := 6
	var total := int(arg("frames", "2"))
	if frame >= warm:
		var i := frame - warm
		if i > 0:
			main.screen.texture.get_image().save_png("%s/f%03d.png" % [arg("out", "/tmp/voxel"), i - 1])
		if i >= total:
			print("VOXEL capture done ", total)
			quit()
			return true
		_pose(i)
	else:
		_pose(0)
	frame += 1
	return false
