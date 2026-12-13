extends Node

const WorldScript = preload("res://valley.gd")
var view: SubViewport
var world: WorldScript
var player: CharacterBody3D
var camera: Camera3D
var screen: TextureRect
var hud: Control
var status: Label
var quality: Button
var move_id := -1
var look_id := -1
var touch_start := Vector2.ZERO
var touch_move := Vector2.ZERO
var yaw := 0.0
var pitch := -0.08
var quality_index := 1
var heights := [270, 360, 480, 640]
var fps_timer := 0.0

func _ready() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.size = Vector2i(640, 360)
	add_child(view)
	screen = TextureRect.new()
	screen.texture = view.get_texture()
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_SCALE
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	world = WorldScript.new()
	view.add_child(world)
	player = CharacterBody3D.new()
	player.floor_snap_length = 0.8
	player.floor_max_angle = deg_to_rad(48.0)
	var collision := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.32
	capsule.height = 1.75
	collision.shape = capsule
	collision.position.y = 0.875
	player.add_child(collision)
	world.add_child(player)
	player.position = Vector3(15, world.ground_height(15, 54) + 0.15, 54)
	camera = Camera3D.new()
	camera.position.y = 1.62
	camera.fov = 77
	camera.near = 0.09
	camera.far = 190
	player.add_child(camera)
	camera.current = true
	_build_hud()
	get_viewport().size_changed.connect(_resize)
	_resize()
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Control.new()
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status = Label.new()
	status.position = Vector2(16, 10)
	status.add_theme_font_size_override("font_size", 17)
	status.add_theme_color_override("font_shadow_color", Color.BLACK)
	status.add_theme_constant_override("shadow_offset_x", 2)
	status.add_theme_constant_override("shadow_offset_y", 2)
	hud.add_child(status)
	quality = Button.new()
	quality.text = "Quality: 360p"
	quality.custom_minimum_size = Vector2(145, 44)
	hud.add_child(quality)
	quality.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	quality.offset_left = -164
	quality.offset_right = -12
	quality.offset_top = 10
	quality.offset_bottom = 54
	quality.pressed.connect(_cycle_quality)
	var hint := Label.new()
	hint.text = "WASD / stick · mouse / right stick · Shift / A sprint"
	if OS.has_feature("mobile"):
		hint.text = "LEFT: move   •   RIGHT: look"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 17)
	hint.add_theme_color_override("font_shadow_color", Color.BLACK)
	hint.add_theme_constant_override("shadow_offset_y", 2)
	hud.add_child(hint)
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	hint.offset_top = -38
	hint.offset_bottom = -8
	var reticle := Label.new()
	reticle.text = "·"
	reticle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	reticle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	reticle.add_theme_font_size_override("font_size", 25)
	hud.add_child(reticle)
	reticle.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	reticle.offset_left = -12
	reticle.offset_right = 12
	reticle.offset_top = -12
	reticle.offset_bottom = 12

func _resize() -> void:
	var sz := get_viewport().get_visible_rect().size
	var h: int = heights[quality_index]
	view.size = Vector2i(maxi(1, roundi(h * sz.x / maxf(1.0, sz.y))), h)

func _cycle_quality() -> void:
	quality_index = (quality_index + 1) % heights.size()
	quality.text = "Quality: %dp" % heights[quality_index]
	_resize()

# Explicit touch handling keeps multitouch independent of mouse emulation.
func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed and is_instance_valid(quality):
		if quality.get_global_rect().has_point(event.position):
			_cycle_quality()
			get_viewport().set_input_as_handled()
	if event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_Y:
		_cycle_quality()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		if event.keycode == KEY_F11 and not OS.has_feature("mobile"):
			var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		if event.keycode == KEY_F2:
			_cycle_quality()
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * 0.0026
		pitch -= event.relative.y * 0.0026
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if event is InputEventScreenTouch:
		if event.pressed:
			if event.position.x < get_viewport().get_visible_rect().size.x * 0.48 and move_id < 0:
				move_id = event.index
				touch_start = event.position
			elif look_id < 0:
				look_id = event.index
		else:
			if event.index == move_id:
				move_id = -1
				touch_move = Vector2.ZERO
			if event.index == look_id:
				look_id = -1
	if event is InputEventScreenDrag:
		var scale_factor := 720.0 / maxf(360.0, get_viewport().get_visible_rect().size.y)
		if event.index == move_id:
			touch_move = ((event.position - touch_start) * scale_factor / 86.0).limit_length()
		elif event.index == look_id:
			yaw -= event.relative.x * 0.0032 * scale_factor
			pitch -= event.relative.y * 0.0032 * scale_factor

func _physics_process(delta: float) -> void:
	var motion := touch_move
	motion.x += float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	motion.y += float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
	var pads := Input.get_connected_joypads()
	var sprint := Input.is_physical_key_pressed(KEY_SHIFT)
	if not pads.is_empty():
		var id: int = pads[0]
		var stick := Vector2(Input.get_joy_axis(id, JOY_AXIS_LEFT_X), Input.get_joy_axis(id, JOY_AXIS_LEFT_Y))
		var look := Vector2(Input.get_joy_axis(id, JOY_AXIS_RIGHT_X), Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y))
		if stick.length() > 0.15:
			motion += stick
		if look.length() > 0.15:
			yaw -= look.x * delta * 2.8
			pitch -= look.y * delta * 2.3
		sprint = sprint or Input.is_joy_button_pressed(id, JOY_BUTTON_A)
		if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_UP):
			motion.y -= 1.0
		if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_DOWN):
			motion.y += 1.0
		if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_LEFT):
			motion.x -= 1.0
		if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_RIGHT):
			motion.x += 1.0
	pitch = clampf(pitch, -1.42, 1.42)
	player.rotation.y = yaw
	camera.rotation.x = pitch
	motion = motion.limit_length()
	var dir := player.transform.basis * Vector3(motion.x, 0, motion.y)
	var speed := 7.0 if sprint else 4.1
	player.velocity.x = move_toward(player.velocity.x, dir.x * speed, delta * 25.0)
	player.velocity.z = move_toward(player.velocity.z, dir.z * speed, delta * 25.0)
	if not player.is_on_floor():
		player.velocity.y -= 18.0 * delta
	else:
		player.velocity.y = -0.3
	# Negotiate small ledges (castle thresholds and bridge approaches).
	var horizontal := Vector3(player.velocity.x, 0, player.velocity.z) * delta
	if player.is_on_floor() and horizontal.length_squared() > 0.00001 and player.test_move(player.global_transform, horizontal):
		var raised := player.global_transform.translated(Vector3.UP * 0.35)
		if not player.test_move(player.global_transform, Vector3.UP * 0.35) and not player.test_move(raised, horizontal):
			player.global_position.y += 0.35
	player.move_and_slide()
	if absf(player.position.x) > 96 or absf(player.position.z) > 96 or player.position.y < -12:
		player.position = Vector3(15, world.ground_height(15, 54) + 0.2, 54)
		player.velocity = Vector3.ZERO
	fps_timer += delta
	if fps_timer >= 0.4:
		fps_timer = 0
		status.text = "THE UNWRITTEN PATH   |   %d FPS  •  %.1f ms\nWoodland valley   /   %.0f, %.0f" % [Engine.get_frames_per_second(), 1000.0 / maxf(1.0, Engine.get_frames_per_second()), player.position.x, player.position.z]
