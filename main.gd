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
var heights := [144, 180, 240, 270, 360, 480, 540, 720, 900, 1080]
var music_button: Button
var style_button: Button
var effect_button: Button
var effect_view: SubViewport
var effect_screen: TextureRect
var effect_material: ShaderMaterial
var effect_mode := 6
var sampling_mode := 0
var sampling_button: Button
const SAMPLING_NAMES = ["Original", "Near", "Stable", "Flat test", "Scene flat"]
# Shown in the Art / Ground cycles; hidden modes keep their stable ids and code.
const VISIBLE_EFFECT_IDS = [0,5,6,10]
const VISIBLE_GROUND_IDS = [0,3,4]
# Astra grain motion: Native = unchanged sampling; Even = fixed per-pixel
# sample offsets that stop calm/scintillating stripes alternating in motion;
# Even 2 = the same with independent (hashed) offsets, no row-to-row pattern.
const MOTION_NAMES = ["Native", "Even", "Even 2"]
var grain_motion := 2  # Astra 0.16.3: Even 2 by default (owner choice); Native and Even still selectable
var motion_button: Button
# Astra camera test. Standard = the camera moves with the 60 Hz physics step,
# so a 120 Hz screen shows every position twice. Smooth = the camera is drawn
# every frame between the last two physics positions (up to one physics step
# behind) and look input is applied every frame. Player physics is unchanged.
const EYE_HEIGHT := 1.62
var smooth_camera := false
var camera_button: Button
var eye_prev := Vector3.ZERO
var eye_curr := Vector3.ZERO
const EFFECT_NAMES = ["Off", "Soft Painted", "Dreamy", "Brushwork", "Near 72p", "Near Paint", "Close Grain", "Calm Distance", "FX Check", "Seamless Grain", "Fixed Grain"]
const ART_EFFECT = preload("res://art_canvas.gdshader")
var style_mode := 0
const STYLE_NAMES = ["Painted", "Classic", "Modern", "Van Gogh"]
const VAN_GOGH := 3
var music: AudioStreamPlayer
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
	player.position = Vector3(19, world.mesh_height(19, 54) + 0.15, 54)
	camera = Camera3D.new()
	camera.position.y = 1.62
	camera.fov = 77
	camera.near = 0.09
	camera.far = 190
	player.add_child(camera)
	camera.current = true
	_setup_art_effect()
	_build_hud()
	_apply_effect()
	_apply_style()
	_apply_motion()
	camera_button.text = "Camera: Standard"
	_start_music()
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
	quality.text = "Quality: %dp" % heights[quality_index]
	quality.custom_minimum_size = Vector2(210, 64)
	quality.add_theme_font_size_override("font_size", 23)
	quality.focus_mode = Control.FOCUS_NONE
	hud.add_child(quality)
	quality.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	quality.offset_left = -260
	quality.offset_right = -38
	quality.offset_top = 22
	quality.offset_bottom = 90
	quality.pressed.connect(_cycle_quality)
	music_button = Button.new()
	music_button.text = "Music: on"
	music_button.focus_mode = Control.FOCUS_NONE
	music_button.add_theme_font_size_override("font_size", 17)
	hud.add_child(music_button)
	music_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	music_button.offset_left = -190
	music_button.offset_right = -38
	music_button.offset_top = 100
	music_button.offset_bottom = 146
	music_button.pressed.connect(_toggle_music)
	style_button = Button.new()
	style_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(style_button)
	style_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	style_button.pressed.connect(_toggle_style)
	effect_button = Button.new()
	effect_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(effect_button)
	effect_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	effect_button.pressed.connect(_cycle_effect)
	sampling_button = Button.new()
	sampling_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(sampling_button)
	sampling_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	sampling_button.pressed.connect(_cycle_sampling)
	motion_button = Button.new()
	motion_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(motion_button)
	motion_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	motion_button.pressed.connect(_cycle_motion)
	camera_button = Button.new()
	camera_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(camera_button)
	camera_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	camera_button.pressed.connect(_toggle_camera)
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
	if is_instance_valid(effect_view):
		effect_view.size = view.size
	# Use the system safe area as well as a generous rounded-corner margin.
	var margin_x := maxf(32.0, sz.x * 0.025)
	var margin_y := maxf(20.0, sz.y * 0.03)
	if OS.has_feature("mobile"):
		var safe := DisplayServer.get_display_safe_area()
		var window_size := DisplayServer.window_get_size()
		if safe.size.x > 0 and window_size.x > 0:
			margin_x = maxf(margin_x, float(window_size.x - safe.end.x) * sz.x / float(window_size.x) + 20.0)
		if safe.size.y > 0 and window_size.y > 0:
			margin_y = maxf(margin_y, float(safe.position.y) * sz.y / float(window_size.y) + 12.0)
	var bw := maxf(200.0, sz.y * 0.30)
	var bh := maxf(62.0, sz.y * 0.09)
	quality.offset_right = -margin_x
	quality.offset_left = -margin_x - bw
	quality.offset_top = margin_y
	quality.offset_bottom = margin_y + bh
	quality.add_theme_font_size_override("font_size", roundi(bh * 0.35))
	music_button.offset_right = -margin_x
	music_button.offset_left = -margin_x - bw * 0.8
	music_button.offset_top = margin_y + bh + 8
	music_button.offset_bottom = margin_y + bh + 8 + maxf(44.0, bh * 0.70)
	style_button.offset_right = -margin_x
	style_button.offset_left = -margin_x - bw
	style_button.offset_top = music_button.offset_bottom + 8
	style_button.offset_bottom = style_button.offset_top + bh
	style_button.add_theme_font_size_override("font_size", roundi(bh * 0.35))
	effect_button.offset_right = -margin_x
	effect_button.offset_left = -margin_x - bw * 1.12
	effect_button.offset_top = style_button.offset_bottom + 8
	effect_button.offset_bottom = effect_button.offset_top + bh
	effect_button.add_theme_font_size_override("font_size", roundi(bh * 0.30))
	sampling_button.offset_right = -margin_x
	sampling_button.offset_left = -margin_x - bw * 1.12
	sampling_button.offset_top = effect_button.offset_bottom + 8
	sampling_button.offset_bottom = sampling_button.offset_top + bh
	sampling_button.add_theme_font_size_override("font_size", roundi(bh * 0.30))
	motion_button.offset_right = -margin_x
	motion_button.offset_left = -margin_x - bw * 1.12
	motion_button.offset_top = sampling_button.offset_bottom + 8
	motion_button.offset_bottom = motion_button.offset_top + bh
	motion_button.add_theme_font_size_override("font_size", roundi(bh * 0.30))
	camera_button.offset_right = -margin_x
	camera_button.offset_left = -margin_x - bw * 1.12
	camera_button.offset_top = motion_button.offset_bottom + 8
	camera_button.offset_bottom = camera_button.offset_top + bh
	camera_button.add_theme_font_size_override("font_size", roundi(bh * 0.30))
	status.position = Vector2(maxf(26.0, sz.x * 0.025), margin_y)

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
		elif music_button.get_global_rect().has_point(event.position):
			_toggle_music()
			get_viewport().set_input_as_handled()
		elif style_button.get_global_rect().has_point(event.position):
			_toggle_style()
			get_viewport().set_input_as_handled()
		elif effect_button.get_global_rect().has_point(event.position):
			_cycle_effect()
			get_viewport().set_input_as_handled()
		elif sampling_button.get_global_rect().has_point(event.position):
			_cycle_sampling()
			get_viewport().set_input_as_handled()
		elif motion_button.get_global_rect().has_point(event.position):
			_cycle_motion()
			get_viewport().set_input_as_handled()
		elif camera_button.get_global_rect().has_point(event.position):
			_toggle_camera()
			get_viewport().set_input_as_handled()
	if event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_BUTTON_Y:
			_cycle_quality()
		elif event.button_index == JOY_BUTTON_X:
			_toggle_style()
		elif event.button_index == JOY_BUTTON_LEFT_SHOULDER:
			_cycle_effect()
		elif event.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			_cycle_sampling()
		elif event.button_index == JOY_BUTTON_RIGHT_STICK:
			_cycle_motion()
		elif event.button_index == JOY_BUTTON_BACK:
			_toggle_camera()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		if event.keycode == KEY_F11 and not OS.has_feature("mobile"):
			var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		if event.keycode == KEY_F2:
			_cycle_quality()
		if event.keycode == KEY_F3:
			_toggle_style()
		if event.keycode == KEY_F4:
			_cycle_effect()
		if event.keycode == KEY_F5:
			_cycle_sampling()
		if event.keycode == KEY_F6:
			_cycle_motion()
		if event.keycode == KEY_F7:
			_toggle_camera()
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
		if look.length() > 0.15 and not smooth_camera:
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
	if not smooth_camera:
		camera.rotation.x = pitch
	if effect_view.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		effect_material.set_shader_parameter("camera_pitch", pitch)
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
	var respawned := false
	if absf(player.position.x) > 96 or absf(player.position.z) > 96 or player.position.y < -12:
		player.position = Vector3(19, world.mesh_height(19, 54) + 0.2, 54)
		player.velocity = Vector3.ZERO
		respawned = true
	eye_prev = eye_curr
	eye_curr = player.global_position + Vector3.UP * EYE_HEIGHT
	if respawned:
		eye_prev = eye_curr
	fps_timer += delta
	if fps_timer >= 0.4:
		fps_timer = 0
		world.update_painted_lod(player.global_position)
		status.text = "THE UNWRITTEN PATH   |   %d FPS  •  %.1f ms\n%s  /  %.0f, %.0f" % [Engine.get_frames_per_second(), 1000.0 / maxf(1.0, Engine.get_frames_per_second()), (str(STYLE_NAMES[style_mode]) + " / " + str(EFFECT_NAMES[effect_mode]) + (" / " + str(MOTION_NAMES[grain_motion]) + " motion" if grain_motion > 0 else "") + (" / smooth camera" if smooth_camera else "")).to_upper(), player.position.x, player.position.z]

# Smooth camera only: draw the eye between the last two physics positions.
func _process(delta: float) -> void:
	if not smooth_camera:
		return
	var pads := Input.get_connected_joypads()
	if not pads.is_empty():
		var id: int = pads[0]
		var look := Vector2(Input.get_joy_axis(id, JOY_AXIS_RIGHT_X), Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y))
		if look.length() > 0.15:
			yaw -= look.x * delta * 2.8
			pitch -= look.y * delta * 2.3
	pitch = clampf(pitch, -1.42, 1.42)
	camera.global_transform = smooth_camera_transform(Engine.get_physics_interpolation_fraction())
	if effect_view.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		effect_material.set_shader_parameter("camera_pitch", pitch)

func smooth_camera_transform(fraction: float) -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(pitch, yaw, 0.0)), eye_prev.lerp(eye_curr, clampf(fraction, 0.0, 1.0)))

func _toggle_camera() -> void:
	smooth_camera = not smooth_camera
	camera.top_level = smooth_camera
	if smooth_camera:
		eye_curr = player.global_position + Vector3.UP * EYE_HEIGHT
		eye_prev = eye_curr
		camera.global_transform = smooth_camera_transform(1.0)
	else:
		camera.position = Vector3(0, EYE_HEIGHT, 0)
		camera.rotation = Vector3(pitch, 0, 0)
	camera_button.text = "Camera: %s" % ("Smooth" if smooth_camera else "Standard")

func _start_music() -> void:
	music = AudioStreamPlayer.new()
	add_child(music)
	music.volume_db = -9.0
	if ResourceLoader.exists("res://music/woodland.wav"):
		var track := load("res://music/woodland.wav") as AudioStreamWAV
		if track != null:
			track.loop_mode = AudioStreamWAV.LOOP_FORWARD
			track.loop_begin = 0
			track.loop_end = roundi(track.get_length() * track.mix_rate)
			music.stream = track
			music.play()
	if music.stream == null:
		music_button.text = "Music unavailable"

func _toggle_music() -> void:
	if music == null or music.stream == null:
		return
	music.stream_paused = not music.stream_paused
	music_button.text = "Music: off" if music.stream_paused else "Music: on"

func _apply_style() -> void:
	world.set_scene_flat(false)
	# Van Gogh draws the Painted world; only the sky and the final colour pass differ.
	world.set_style(0 if style_mode == VAN_GOGH else style_mode)
	world.set_van_gogh(style_mode == VAN_GOGH)
	_apply_sampling()
	world.set_near_detail(effect_mode >= 5 and effect_mode <= 7)
	world.set_motion_paint(4 if effect_mode == 10 else (3 if effect_mode == 9 else (1 if effect_mode == 6 else (2 if effect_mode == 7 else 0))))
	world.set_grain_motion(grain_motion)
	world.update_painted_lod(player.global_position)
	camera.far = 350.0 if style_mode != 2 else 190.0
	style_button.text = "Style: %s" % STYLE_NAMES[style_mode]
	_apply_effect()

func _toggle_style() -> void:
	style_mode = (style_mode + 1) % STYLE_NAMES.size()
	_apply_style()

# Filter the completed 3D viewport through a low-resolution 2D target.
# Explicit texture input avoids the unreliable spatial screen/depth pass.
func _setup_art_effect() -> void:
	effect_view = SubViewport.new()
	effect_view.disable_3d = true
	effect_view.size = view.size
	effect_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(effect_view)
	effect_screen = TextureRect.new()
	effect_screen.texture = view.get_texture()
	effect_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	effect_screen.stretch_mode = TextureRect.STRETCH_SCALE
	effect_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	effect_view.add_child(effect_screen)
	effect_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	effect_material = ShaderMaterial.new()
	effect_material.shader = ART_EFFECT
	effect_material.set_shader_parameter("world_image", view.get_texture())
	effect_material.set_shader_parameter("vertical_fov", deg_to_rad(camera.fov))
	effect_screen.material = effect_material

func _apply_effect() -> void:
	world.set_near_detail(effect_mode >= 5 and effect_mode <= 7)
	world.set_motion_paint(4 if effect_mode == 10 else (3 if effect_mode == 9 else (1 if effect_mode == 6 else (2 if effect_mode == 7 else 0))))
	var canvas_enabled := sampling_mode != 4 and ((effect_mode >= 1 and effect_mode <= 4) or effect_mode == 8 or style_mode == VAN_GOGH)
	effect_material.set_shader_parameter("preset", effect_mode)
	effect_material.set_shader_parameter("van_gogh", style_mode == VAN_GOGH)
	effect_material.set_shader_parameter("camera_pitch", pitch)
	effect_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if canvas_enabled else SubViewport.UPDATE_DISABLED
	screen.texture = effect_view.get_texture() if canvas_enabled else view.get_texture()
	effect_button.text = "Art: bypassed" if sampling_mode == 4 else "Art: %s" % EFFECT_NAMES[effect_mode]

func _cycle_effect() -> void:
	var i := VISIBLE_EFFECT_IDS.find(effect_mode)
	effect_mode = VISIBLE_EFFECT_IDS[(i + 1) % VISIBLE_EFFECT_IDS.size()]
	_apply_effect()

func _apply_motion() -> void:
	world.set_grain_motion(grain_motion)
	motion_button.text = "Motion: %s" % MOTION_NAMES[grain_motion]

func _cycle_motion() -> void:
	grain_motion = (grain_motion + 1) % MOTION_NAMES.size()
	_apply_motion()

func _apply_sampling() -> void:
	world.set_scene_flat(false)
	world.set_ground_sampling(0 if sampling_mode == 4 else sampling_mode)
	world.set_scene_flat(sampling_mode == 4)
	sampling_button.text = "Ground: %s" % SAMPLING_NAMES[sampling_mode]

func _cycle_sampling() -> void:
	var i := VISIBLE_GROUND_IDS.find(sampling_mode)
	sampling_mode = VISIBLE_GROUND_IDS[(i + 1) % VISIBLE_GROUND_IDS.size()]
	_apply_sampling()
	_apply_effect()
