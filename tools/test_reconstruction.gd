extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
	return ok

func _run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	await process_frame
	var ok := true
	game.quality_index = 1
	game.sampling_mode = 0
	for mode in range(7):
		game.recon_mode = mode
		game._apply_effect()
		var expected := 1 if mode == 0 else (2 if mode in [1,2,5] else 4)
		ok = _check(game.output_size.y == 180,"Output must stay 180p") and ok
		ok = _check(game.view.size == game.output_size*expected,"3D source must match exact supersampling scale") and ok
		ok = _check(game.effect_view.size == game.output_size,"2D target must match final pixel grid") and ok
		ok = _check(game.screen.texture == (game.view.get_texture() if mode == 0 else game.effect_view.get_texture()),"Incorrect display source") and ok
		if mode != 0:
			ok = _check(game.effect_material.get_shader_parameter("sample_scale") == expected,"Incorrect shader scale") and ok
			ok = _check(game.effect_material.get_shader_parameter("retain_grain") == (mode == 2 or mode == 4),"Incorrect reconstruction mode") and ok
			ok = _check(game.effect_material.get_shader_parameter("selective_paint") == (mode >= 5),"Incorrect selective paint mode") and ok
		for mat in game.world._active_solid_materials():
			ok = _check(is_equal_approx(float(mat.get_shader_parameter("output_footprint_scale")),float(expected)),"Material footprint must match actual scale") and ok
	game.recon_mode = 6
	game._apply_effect()
	for i in range(5):
		game.strength_index = i
		game._apply_effect()
		ok = _check(is_equal_approx(float(game.effect_material.get_shader_parameter("reconstruction_strength")),float(i)*.25),"Incorrect blend strength") and ok
	game.strength_index = 2
	game.quality_index = 9
	game._apply_effect()
	ok = _check(game.view.size.y == 1080 and game.recon_scale == 1,"1080p cap failed") and ok
	game.quality_index = 1
	game.sampling_mode = 4
	game._apply_sampling()
	game._apply_effect()
	ok = _check(game.recon_scale == 1 and game.screen.texture == game.view.get_texture(),"Scene flat must bypass reconstruction") and ok
	game.sampling_mode = 0
	game._apply_sampling()
	game._apply_effect()
	ok = _check(game.recon_scale == 4,"Restore failed") and ok
	for style in range(3):
		game.style_mode = style
		game._apply_style()
		ok = _check(game.view.size.y == 720,"Style switch changed reconstruction resolution") and ok
		for mat in game.world._active_solid_materials():
			ok = _check(is_equal_approx(float(mat.get_shader_parameter("output_footprint_scale")),4.0),"Style switch lost footprint scale") and ok
	print("Reconstruction pipeline checks ", "PASSED" if ok else "FAILED")
	quit(0 if ok else 1)
