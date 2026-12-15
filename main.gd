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
var recon_mode := 5
var strength_index := 2
var strength_button: Button
const RECON_STRENGTHS = [0.0,0.25,0.5,0.75,1.0]
var render_button: Button
var output_size := Vector2i(320,180)
var recon_scale := 1
const RECON_NAMES = ["Native", "2x Average", "2x Grain", "4x Average", "4x Grain", "2x Paint", "4x Paint"]
const RECON_SHADER = preload("res://pixel_reconstruct.gdshader")
const VISIBLE_EFFECT_IDS = [0,5,6,10]
const VISIBLE_GROUND_IDS = [0,3,4]
var sampling_mode := 0
var sampling_button: Button
const SAMPLING_NAMES = ["Original", "Near", "Stable", "Flat test", "Scene flat"]
const EFFECT_NAMES = ["Off", "Soft Painted", "Dreamy", "Brushwork", "Near 72p", "Near Paint", "Close Grain", "Calm Distance", "FX Check", "Seamless Grain", "Fixed Grain"]
const ART_EFFECT = preload("res://art_canvas.gdshader")
var style_mode := 0
const STYLE_NAMES = ["Painted", "Classic", "Modern"]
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
	render_button = Button.new()
	render_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(render_button)
	render_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	render_button.pressed.connect(_cycle_reconstruction)
	strength_button = Button.new()
	strength_button.focus_mode = Control.FOCUS_NONE
	hud.add_child(strength_button)
	strength_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	strength_button.pressed.connect(_cycle_strength)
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
	_resize_render_targets()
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
	status.position = Vector2(maxf(26.0, sz.x * 0.025), margin_y)
	render_button.offset_left = status.position.x
	render_button.offset_right = render_button.offset_left + maxf(250.0, bw * 1.15)
	render_button.offset_top = margin_y + maxf(86.0, sz.y * .14)
	render_button.offset_bottom = render_button.offset_top + bh
	render_button.add_theme_font_size_override("font_size", roundi(bh * .30))
	strength_button.offset_left = render_button.offset_left
	strength_button.offset_right = render_button.offset_right
	strength_button.offset_top = render_button.offset_bottom + 8
	strength_button.offset_bottom = strength_button.offset_top + bh
	strength_button.add_theme_font_size_override("font_size", roundi(bh * .30))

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
		elif render_button.get_global_rect().has_point(event.position):
			_cycle_reconstruction()
			get_viewport().set_input_as_handled()
		elif strength_button.visible and strength_button.get_global_rect().has_point(event.position):
			_cycle_strength()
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
		elif event.button_index == JOY_BUTTON_B:
			_cycle_reconstruction()
		elif event.button_index == JOY_BUTTON_BACK and recon_mode >= 5 and sampling_mode != 4:
			_cycle_strength()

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
			_cycle_reconstruction()
		if event.keycode == KEY_F7 and recon_mode >= 5 and sampling_mode != 4:
			_cycle_strength()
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
	if effect_view.render_target_update_mode != SubViewport.UPDATE_DISABLED and effect_material.shader == ART_EFFECT:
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
	if absf(player.position.x) > 96 or absf(player.position.z) > 96 or player.position.y < -12:
		player.position = Vector3(19, world.mesh_height(19, 54) + 0.2, 54)
		player.velocity = Vector3.ZERO
	fps_timer += delta
	if fps_timer >= 0.4:
		fps_timer = 0
		world.update_painted_lod(player.global_position)
		status.text = "THE UNWRITTEN PATH   |   %d FPS  •  %.1f ms\n%s  /  %.0f, %.0f" % [Engine.get_frames_per_second(), 1000.0 / maxf(1.0, Engine.get_frames_per_second()), (str(STYLE_NAMES[style_mode]) + " / " + str(EFFECT_NAMES[effect_mode])).to_upper(), player.position.x, player.position.z]
		status.text += "\n3D %dp -> output %dp" % [view.size.y, output_size.y]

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
	world.set_style(style_mode)
	_apply_sampling()
	world.set_near_detail(effect_mode >= 5 and effect_mode <= 7)
	world.set_motion_paint(4 if effect_mode == 10 else (3 if effect_mode == 9 else (1 if effect_mode == 6 else (2 if effect_mode == 7 else 0))))
	world.set_output_footprint_scale(float(recon_scale))
	world.update_painted_lod(player.global_position)
	camera.far = 350.0 if style_mode != 2 else 190.0
	style_button.text = "Style: %s" % STYLE_NAMES[style_mode]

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

func _requested_scale() -> int:
	if recon_mode == 0:
		return 1
	return 2 if recon_mode in [1,2,5] else 4

# Keep a fixed final pixel grid; only the 3D source changes resolution.
func _resize_render_targets() -> void:
	var sz := get_viewport().get_visible_rect().size
	var h: int = heights[quality_index]
	output_size = Vector2i(maxi(1,roundi(h*sz.x/maxf(1.0,sz.y))),h)
	recon_scale = 1
	if sampling_mode != 4 and recon_mode != 0:
		recon_scale = _requested_scale()
		# Bound workload and texture dimensions, keeping exact integer blocks.
		while recon_scale > 1 and (output_size.y*recon_scale > 1080 or output_size.x*recon_scale > 4096):
			recon_scale = int(recon_scale/2)
	view.size = output_size*recon_scale
	effect_view.size = output_size
	world.set_output_footprint_scale(float(recon_scale))
	if effect_material.shader == RECON_SHADER:
		effect_material.set_shader_parameter("output_size",Vector2(output_size))
		effect_material.set_shader_parameter("source_size",Vector2(view.size))
		effect_material.set_shader_parameter("sample_scale",recon_scale)
	if is_instance_valid(render_button):
		var suffix := ""
		if sampling_mode == 4:
			suffix = " (flat)"
		elif recon_mode != 0 and recon_scale != _requested_scale():
			suffix = " (%dx)" % recon_scale
		render_button.text = "Render: %s%s" % [RECON_NAMES[recon_mode],suffix]
	_update_strength_button()

func _apply_effect() -> void:
	world.set_near_detail(effect_mode >= 5 and effect_mode <= 7)
	world.set_motion_paint(4 if effect_mode == 10 else (3 if effect_mode == 9 else (1 if effect_mode == 6 else (2 if effect_mode == 7 else 0))))
	var reconstruct := recon_mode != 0 and sampling_mode != 4
	var legacy_canvas := not reconstruct and sampling_mode != 4 and ((effect_mode >= 1 and effect_mode <= 4) or effect_mode == 8)
	var canvas_enabled := reconstruct or legacy_canvas
	var next_shader: Shader = RECON_SHADER if reconstruct else ART_EFFECT
	if effect_material.shader != next_shader:
		effect_material.shader = next_shader
	effect_material.set_shader_parameter("world_image",view.get_texture())
	if reconstruct:
		effect_material.set_shader_parameter("retain_grain",recon_mode == 2 or recon_mode == 4)
		effect_material.set_shader_parameter("selective_paint",recon_mode >= 5)
		effect_material.set_shader_parameter("reconstruction_strength",RECON_STRENGTHS[strength_index])
	else:
		effect_material.set_shader_parameter("preset",effect_mode)
		effect_material.set_shader_parameter("camera_pitch",pitch)
		effect_material.set_shader_parameter("vertical_fov",deg_to_rad(camera.fov))
	_resize_render_targets()
	effect_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if canvas_enabled else SubViewport.UPDATE_DISABLED
	screen.texture = effect_view.get_texture() if canvas_enabled else view.get_texture()
	effect_button.text = "Art: bypassed" if sampling_mode == 4 else "Art: %s" % EFFECT_NAMES[effect_mode]

func _cycle_effect() -> void:
	var i := VISIBLE_EFFECT_IDS.find(effect_mode)
	effect_mode = VISIBLE_EFFECT_IDS[(i+1)%VISIBLE_EFFECT_IDS.size()]
	_apply_effect()

func _cycle_reconstruction() -> void:
	recon_mode = (recon_mode+1)%RECON_NAMES.size()
	_apply_effect()

func _update_strength_button() -> void:
	if is_instance_valid(strength_button):
		strength_button.visible = recon_mode >= 5 and sampling_mode != 4 and recon_scale > 1
		strength_button.text = "Blend: %d%%" % roundi(float(RECON_STRENGTHS[strength_index])*100.0)

func _cycle_strength() -> void:
	strength_index = (strength_index+1)%RECON_STRENGTHS.size()
	if effect_material.shader == RECON_SHADER:
		effect_material.set_shader_parameter("reconstruction_strength",RECON_STRENGTHS[strength_index])
	_update_strength_button()

func _apply_sampling() -> void:
	world.set_scene_flat(false)
	world.set_ground_sampling(0 if sampling_mode == 4 else sampling_mode)
	world.set_scene_flat(sampling_mode == 4)
	sampling_button.text = "Ground: %s" % SAMPLING_NAMES[sampling_mode]

func _cycle_sampling() -> void:
	var i := VISIBLE_GROUND_IDS.find(sampling_mode)
	sampling_mode = VISIBLE_GROUND_IDS[(i+1)%VISIBLE_GROUND_IDS.size()]
	_apply_sampling()
	_apply_effect()
