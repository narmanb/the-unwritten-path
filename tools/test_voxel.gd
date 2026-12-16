extends SceneTree
# Voxel Paint prototype checks. Run: godot --headless --path . --script res://tools/test_voxel.gd
# Prints "Voxel checks PASSED" only if every check succeeds.

var failures: Array[String] = []
var main: Node

func check(ok: bool, what: String) -> void:
	if not ok:
		failures.append(what)
		print("FAIL: ", what)

func _initialize() -> void:
	main = load("res://voxel/voxel_main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await process_frame
	await process_frame
	main.set_process(false)
	var w = main.world
	# Painted maps and strokes loaded.
	check(w.heights.size() == 1024 * 1024, "height map loaded (%d)" % w.heights.size())
	check(w.max_height > 40.0 and w.max_height < 64.0, "mountain rim height %.1f" % w.max_height)
	check(w.trees.size() > 300, "trees loaded (%d)" % w.trees.size())
	var expected := 0
	var idx := FileAccess.open("res://voxel/maps/dabs_index.txt", FileAccess.READ)
	while not idx.eof_reached():
		var line := idx.get_line().strip_edges()
		if not line.is_empty() and not line.begins_with("#"):
			expected += int(line.split(" ", false)[2])
	check(w.dab_count == expected and expected > 50000, "all stroke dabs loaded (%d of %d)" % [w.dab_count, expected])
	check(FileAccess.get_file_as_bytes("res://voxel/maps/dabs.f32").size() == expected * 80, "dab file matches index")
	check(w.terrain_material.get_shader_parameter("height_tex") != null, "terrain has its height texture")
	check(w.terrain_material.get_shader_parameter("color_tex") != null, "terrain has its painted colour map")
	var tex: ImageTexture = w.terrain_material.get_shader_parameter("height_tex")
	check(tex.get_image().has_mipmaps(), "height texture has coarse column levels")
	# Starts on the trail, feet on the ground.
	check(absf(main.pos.y - w.ground_height(main.pos.x, main.pos.z)) < 0.001, "starts on the ground")
	check(absf(main.camera.global_position.y - main.pos.y - main.EYE_HEIGHT) < 0.01, "eye height")
	# Walking forward for one second at 120 Hz covers about 4 m and follows the ground.
	var start: Vector3 = main.pos
	for i in range(120):
		main.step(Vector2(0, -1), false, 1.0 / 120.0)
	var walked := Vector2(main.pos.x - start.x, main.pos.z - start.z).length()
	check(walked > 3.2 and walked < 4.2, "walks about 4 m per second (%.2f)" % walked)
	check(main.pos.z < start.z, "forward is toward -z at yaw 0")
	check(absf(main.pos.y - w.ground_height(main.pos.x, main.pos.z)) < 0.001, "follows the ground")
	# Tree trunks block the way.
	var t: Array = w.trees[0]
	main.pos = Vector3(float(t[0]) + 0.05, 0.0, float(t[1]))
	main.velocity = Vector2.ZERO
	main.step(Vector2.ZERO, false, 1.0 / 120.0)
	var d := Vector2(main.pos.x - float(t[0]), main.pos.z - float(t[1])).length()
	check(d > 0.3, "pushed out of a tree trunk (%.2f m)" % d)
	# The mountain rim is too steep to walk up.
	main.pos = Vector3(-2.0, w.ground_height(-2.0, 60.0), 60.0)
	main.yaw = PI  # face +z, toward the southern rim
	main.velocity = Vector2.ZERO
	for i in range(120 * 30):
		main.step(Vector2(0, -1), false, 1.0 / 120.0)
	check(main.pos.y < w.max_height - 5.0, "cannot climb onto the rim (%.1f m)" % main.pos.y)
	check(absf(main.pos.x) < 118.0 and absf(main.pos.z) < 118.0, "stays inside the valley")
	# Default is the low 240p picture with distance softening on.
	check(main.heights[main.quality_index] == 240, "default quality 240p")
	check(main.soften.visible and main.distance_button.text == "Soft: Even+Near", "Even+Near softening on by default")
	main._toggle_distance()
	check(main.distance_button.text == "Soft: Far", "button goes to Far")
	main.set_soft_mode(0)
	check(not main.soften.visible and main.distance_button.text == "Soft: Sharp", "softening can be switched off")
	main.set_soft_mode(3)
	check(main.near_button.visible and main.near_button.text == "Near: Medium", "Near button shows with Even+Near")
	main._cycle_near()
	check(main.near_button.text == "Near: Strong" and main.soften.material_override.get_shader_parameter("near3") == Vector2(8, 22), "Near button changes strength")
	main.set_soft_mode(2)
	check(not main.near_button.visible, "Near button hidden for other Soft settings")
	main.set_soft_mode(3)
	main.set_near_level(1)
	check(main.wind_button.text == "Wind: Breezy" and is_equal_approx(w.dab_material.get_shader_parameter("wind_strength"), 1.0), "wind Breezy by default")
	main._cycle_wind()
	check(main.wind_button.text == "Wind: Stormy" and is_equal_approx(w.dab_material.get_shader_parameter("wind_strength"), 2.6), "Wind button goes to Stormy")
	main._cycle_wind()
	check(main.wind_button.text == "Wind: Off" and w.dab_material.get_shader_parameter("wind_strength") == 0.0, "wind can be switched off")
	check(w.sky_material.get_shader_parameter("swirl") == 0.0 and w.terrain_material.get_shader_parameter("water_motion") == 0.0, "Wind Off stills the sky and the lake")
	main.set_wind_level(2)
	check(w.sky_material.get_shader_parameter("swirl") == 1.0 and w.terrain_material.get_shader_parameter("water_motion") > 0.0, "wind swirls the sky and moves the lake")
	check(w.lake_texture != null and w.lake_texture.get_width() == 512, "lake depth map loaded")
	var t0: float = main.wind_time
	main._process(0.1)
	check(main.wind_time > t0, "wind time advances")
	check(main.far_button.visible and main.far_button.text == "Far: Even", "Far button shows with Even+Near")
	main._cycle_far()
	check(main.far_button.text == "Far: Sharper" and main.soften.material_override.get_shader_parameter("far2") == Vector2(25, 60), "Far button changes the distance")
	main.set_far_level(0)
	check(main.smooth_button.text == "Smooth: Off" and not main.area_button.visible and main.screen.texture == main.view.get_texture(), "smoothing off by default")
	main._cycle_smooth()
	check(main.smooth_button.text == "Smooth: Soft" and main.area_button.visible and main.screen.texture == main.smooth_view.get_texture(), "Smooth on shows the smoothed picture")
	main._cycle_area()
	check(main.area_button.text == "Area: Sky" and main.smooth_rect.material.get_shader_parameter("area") == 1, "Area button")
	main.set_smooth(0, 0)
	check(main.screen.texture == main.view.get_texture(), "smoothing off again")
	check(main.steady_ground and is_equal_approx(w.terrain_material.get_shader_parameter("graze_color"), 0.5), "steady ground on by default")
	main._toggle_ground()
	check(not main.steady_ground and w.terrain_material.get_shader_parameter("graze_color") == 0.0 and main.ground_button.text == "Ground: original", "ground can go back to original")
	main.set_steady_ground(true)
	# Quality changes the pixel size but not the world's column or stroke
	# sizes (those never get finer than at 180p), so mountains match at every
	# quality setting.
	var before: float = w.terrain_material.get_shader_parameter("pixel_angle")
	var lod_before: float = w.terrain_material.get_shader_parameter("lod_pixel_angle")
	main._cycle_quality()
	var after: float = w.terrain_material.get_shader_parameter("pixel_angle")
	var lod_after: float = w.terrain_material.get_shader_parameter("lod_pixel_angle")
	check(after < before, "higher quality, smaller pixel angle")
	check(is_equal_approx(lod_before, lod_after), "column size the same at 240p and 270p")
	check(is_equal_approx(w.dab_material.get_shader_parameter("pixel_angle"), lod_after), "strokes use the same size rule")
	if failures.is_empty():
		print("Voxel checks PASSED")
	else:
		print("Voxel checks FAILED: ", failures.size())
	quit(0 if failures.is_empty() else 1)
