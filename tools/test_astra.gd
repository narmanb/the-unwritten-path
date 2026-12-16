extends SceneTree
# Astra v0.16 wiring checks. Run: godot --headless --path . --script res://tools/test_astra.gd
# Prints "Astra checks PASSED" only if every check succeeds.

var failures: Array[String] = []
var main: Node

func check(ok: bool, what: String) -> void:
	if not ok:
		failures.append(what)
		print("FAIL: ", what)

func motion_values() -> Array:
	var out := []
	for m in main.world._active_solid_materials():
		out.append(int(m.get_shader_parameter("grain_motion")))
	return out

func all_equal(values: Array, v: int) -> bool:
	for x in values:
		if x != v:
			return false
	return values.size() > 0

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await process_frame
	await process_frame
	# Defaults: preferred look unchanged.
	check(main.style_mode == 0, "default style Painted")
	check(main.effect_mode == 6, "default Art Close Grain")
	check(main.quality_index == 1 and main.heights[main.quality_index] == 180, "default 180p")
	check(main.sampling_mode == 0, "default Ground Original")
	check(main.grain_motion == 2, "default Motion Even 2")
	check(all_equal(motion_values(), 2), "Even 2 default sets grain_motion 2 on every active material")
	check(main.motion_button.text == "Motion: Even 2", "motion button label")
	main._cycle_motion()
	check(main.grain_motion == 0 and all_equal(motion_values(), 0), "Native still selectable")
	check(main.motion_button.text == "Motion: Native", "Native label")
	# Motion cycles and reaches every style's active materials.
	for style in range(3):
		main.style_mode = style
		main._apply_style()
		main.grain_motion = 0
		main._cycle_motion()
		check(main.grain_motion == 1 and all_equal(motion_values(), 1), "Even applied in style %d" % style)
		main._toggle_style()
		main.style_mode = style
		main._apply_style()
		check(all_equal(motion_values(), 1), "Even survives style re-apply %d" % style)
		main._cycle_motion()
		check(main.grain_motion == 2 and all_equal(motion_values(), 2), "Even 2 applied in style %d" % style)
		check(main.motion_button.text == "Motion: Even 2", "Even 2 label in style %d" % style)
		main._toggle_style()
		main.style_mode = style
		main._apply_style()
		check(all_equal(motion_values(), 2), "Even 2 survives style re-apply %d" % style)
		main._cycle_motion()
		check(main.grain_motion == 0 and all_equal(motion_values(), 0), "back to Native in style %d" % style)
	main.style_mode = 0
	main._apply_style()
	# Visible Art cycle: Off, Near Paint, Close Grain, Fixed Grain; ids unchanged.
	var seen := []
	main.effect_mode = 6
	for i in range(4):
		main._cycle_effect()
		seen.append(main.effect_mode)
	seen.sort()
	check(seen == [0, 5, 6, 10], "visible Art presets are Off/Near Paint/Close Grain/Fixed Grain, got %s" % str(seen))
	check(main.EFFECT_NAMES[6] == "Close Grain" and main.EFFECT_NAMES[10] == "Fixed Grain", "Art ids stable")
	main.effect_mode = 10
	main._apply_effect()
	check(int(main.world._active_solid_materials()[0].get_shader_parameter("motion_paint")) == 4, "Fixed Grain -> motion_paint 4")
	main.effect_mode = 6
	main._apply_effect()
	check(int(main.world._active_solid_materials()[0].get_shader_parameter("motion_paint")) == 1, "Close Grain -> motion_paint 1")
	# Ground cycle includes Scene flat and restores materials.
	var ground_seen := []
	for i in range(3):
		main._cycle_sampling()
		ground_seen.append(main.sampling_mode)
	ground_seen.sort()
	check(ground_seen == [0, 3, 4], "visible Ground modes Original/Flat test/Scene flat, got %s" % str(ground_seen))
	main.grain_motion = 2
	main._apply_motion()
	main.sampling_mode = 4
	main._apply_sampling()
	main._apply_effect()
	check(main.world.scene_flat, "Scene flat enabled")
	main.sampling_mode = 0
	main._apply_sampling()
	main._apply_effect()
	check(not main.world.scene_flat, "Scene flat restored")
	check(all_equal(motion_values(), 2), "Even 2 kept through Scene flat round trip")
	var restored_ok := true
	for entry in main.world.swaps:
		var node := entry["node"] as GeometryInstance3D
		if node.material_override is StandardMaterial3D:
			restored_ok = false
	check(restored_ok, "no flat materials left after restore")
	main.grain_motion = 0
	main._apply_motion()
	# Camera: Standard by default (camera rides the player as before); Smooth
	# detaches it and draws it between the last two physics positions.
	check(not main.smooth_camera and not main.camera.top_level, "default Camera Standard")
	check(main.camera_button.text == "Camera: Standard", "camera button label")
	check(main.camera.position.is_equal_approx(Vector3(0, 1.62, 0)), "standard camera at eye height on the player")
	main.yaw = 0.7
	main.pitch = -0.3
	main.player.rotation.y = main.yaw
	main.camera.rotation.x = main.pitch
	var standard_basis: Basis = main.camera.global_transform.basis
	main._toggle_camera()
	check(main.smooth_camera and main.camera.top_level and main.camera_button.text == "Camera: Smooth", "Smooth camera on")
	main.eye_prev = Vector3(1, 2, 3)
	main.eye_curr = Vector3(1, 2, 2.932)
	var mid: Transform3D = main.smooth_camera_transform(0.5)
	check(mid.origin.is_equal_approx(Vector3(1, 2, 2.966)), "smooth camera interpolates halfway, got %s" % str(mid.origin))
	check(mid.basis.is_equal_approx(standard_basis), "smooth camera faces the same way as standard")
	main._toggle_camera()
	check(not main.smooth_camera and not main.camera.top_level, "back to Camera Standard")
	check(main.camera.position.is_equal_approx(Vector3(0, 1.62, 0)) and is_equal_approx(main.camera.rotation.x, -0.3), "standard camera restored on the player")
	check(main.camera.global_transform.basis.is_equal_approx(standard_basis), "standard camera orientation restored")
	main.yaw = 0.0
	main.pitch = -0.08
	# Shaders expose the uniforms (compile-time presence).
	for path in ["res://painterly.gdshader", "res://classic.gdshader", "res://surface.gdshader"]:
		var sh: Shader = load(path)
		var names := []
		for u in sh.get_shader_uniform_list():
			names.append(u["name"])
		check(names.has("grain_motion"), "%s declares grain_motion" % path)
	if failures.is_empty():
		print("Astra checks PASSED")
	else:
		print("Astra checks FAILED: ", failures.size())
	quit(0 if failures.is_empty() else 1)
