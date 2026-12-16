extends SceneTree
# Astra smooth-camera motion check. Run with a fixed 120 fps so that the
# 60 Hz physics step lands on every other frame, as on a 120 Hz phone:
#   godot --headless --path . --fixed-fps 120 --script res://tools/test_smooth_camera.gd
# Standard: the camera moves every other frame by a whole physics step.
# Smooth: it moves every frame by about half a step, at the same walking speed.

var main: Node
var failures := []

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if not ok:
		failures.append(what)
		print("FAIL: ", what)

func walk(frames: int) -> Array:
	var steps := []
	var last: Vector3 = main.camera.global_position
	for i in frames:
		await process_frame
		var p: Vector3 = main.camera.global_position
		steps.append(p.distance_to(last))
		last = p
	return steps

func summary(steps: Array) -> Dictionary:
	var moving := steps.filter(func(d): return d > 0.005)
	var total := 0.0
	for d in steps:
		total += d
	var lo := 1e9
	var hi := 0.0
	for d in moving:
		lo = minf(lo, d)
		hi = maxf(hi, d)
	return {"frames": steps.size(), "moving": moving.size(), "total": total, "min": lo, "max": hi}

func _run() -> void:
	await process_frame
	if main.music:
		main.music.stop()
	check(Engine.physics_ticks_per_second == 60, "physics stays at 60 Hz")
	main.touch_move = Vector2(0, -1)
	await walk(80)
	var std := summary(await walk(40))
	print("Standard: ", std)
	main._toggle_camera()
	await walk(6)
	var smo := summary(await walk(40))
	print("Smooth:   ", smo)
	# process_frame fires before main._process, so ask for the transform that
	# main._process is about to draw this frame and compare with the eye.
	var lag := 0.0
	for i in 8:
		await process_frame
		var drawn: Transform3D = main.smooth_camera_transform(Engine.get_physics_interpolation_fraction())
		lag = maxf(lag, drawn.origin.distance_to(main.player.global_position + Vector3.UP * 1.62))
	print("Smooth lag behind the player's eye: at most %.3f m" % lag)
	check(std["moving"] >= 18 and std["moving"] <= 22, "Standard moves on every other frame")
	check(smo["moving"] == 40, "Smooth moves on every frame")
	check(smo["max"] < 0.045 and smo["min"] > 0.025, "Smooth steps are about half a physics step")
	check(absf(smo["total"] - std["total"]) < 0.05 * std["total"], "same walking speed")
	check(lag < 0.075, "Smooth lags at most about one physics step")
	main._toggle_camera()
	await walk(4)
	check(main.camera.position.is_equal_approx(Vector3(0, 1.62, 0)), "Standard restored")
	main.touch_move = Vector2.ZERO
	if failures.is_empty():
		print("Smooth camera checks PASSED")
	else:
		print("Smooth camera checks FAILED: ", failures.size())
	quit(0 if failures.is_empty() else 1)
