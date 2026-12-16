extends SceneTree
# Van Gogh style wiring checks. Run: godot --headless --path . --script res://tools/test_vangogh.gd
# Prints "Van Gogh checks PASSED" only if every check succeeds.

var failures: Array[String] = []
var main: Node

func check(ok: bool, what: String) -> void:
	if not ok:
		failures.append(what)
		print("FAIL: ", what)

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await process_frame
	await process_frame
	var env: Environment = main.world.scene_environment
	var painted_sky = env.sky.sky_material
	# Default is unchanged: Painted, Close Grain, canvas pass off, original sky.
	check(main.style_mode == 0 and main.effect_mode == 6, "default Painted / Close Grain")
	check(main.screen.texture == main.view.get_texture(), "default draws the 3D view directly")
	check(painted_sky is PanoramaSkyMaterial, "default sky is the painted panorama")
	# The Style button reaches Van Gogh after Painted, Classic, Modern.
	for i in range(3):
		main._toggle_style()
	check(main.style_mode == 3 and main.style_button.text == "Style: Van Gogh", "fourth style is Van Gogh")
	check(env.sky.sky_material == main.world.van_gogh_sky, "Van Gogh sky active")
	check(main.screen.texture == main.effect_view.get_texture(), "Van Gogh colour pass active")
	check(bool(main.effect_material.get_shader_parameter("van_gogh")), "van_gogh uniform set")
	check(main.world.style_mode == 0, "Van Gogh draws the Painted world")
	var all_on := true
	for m in main.world._active_solid_materials():
		all_on = all_on and bool(m.get_shader_parameter("van_gogh"))
	check(all_on, "every world material paints strokes")
	# Every visible Art preset keeps the colour pass on.
	for i in range(4):
		main._cycle_effect()
		check(main.screen.texture == main.effect_view.get_texture(), "colour pass with Art %d" % main.effect_mode)
	# Back to Painted restores everything.
	main._toggle_style()
	check(main.style_mode == 0, "cycles back to Painted")
	check(env.sky.sky_material == painted_sky, "painted sky restored")
	check(not bool(main.effect_material.get_shader_parameter("van_gogh")), "van_gogh uniform cleared")
	var all_off := true
	for m in main.world._active_solid_materials():
		all_off = all_off and not bool(m.get_shader_parameter("van_gogh"))
	check(all_off, "world strokes off again in Painted")
	check(main.screen.texture == main.view.get_texture(), "Painted draws the 3D view directly again")
	var names := []
	for u in (load("res://vangogh_sky.gdshader") as Shader).get_shader_uniform_list():
		names.append(u["name"])
	check(names.has("drift"), "sky shader compiled with its uniform")
	if failures.is_empty():
		print("Van Gogh checks PASSED")
	else:
		print("Van Gogh checks FAILED: ", failures.size())
	quit(0 if failures.is_empty() else 1)
