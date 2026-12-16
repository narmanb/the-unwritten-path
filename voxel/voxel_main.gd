extends Node
# Voxel Paint prototype: walk a painted voxel-column valley with brush-stroke
# trees. Controls match the main game: left half of the screen moves, right
# half looks; WASD/mouse; controller sticks. Movement and look are applied
# every displayed frame.

const WorldScript = preload("res://voxel/voxel_world.gd")
const EYE_HEIGHT := 1.62
const START := Vector2(-2.27, 92.0)
const SOFTEN_SHADER = preload("res://voxel/distance_soften.gdshader")

var view: SubViewport
var world: WorldScript
var camera: Camera3D
var screen: TextureRect
var hud: Control
var status: Label
var quality: Button
var music_button: Button
var distance_button: Button
var soften: MeshInstance3D
const SOFT_NAMES := ["Sharp", "Near", "Even", "Even+Near", "Far"]
const SOFT_SHADER_MODES := [0, 1, 2, 4, 3]
var soft_mode := 3
# Even+Near strengths: name, 3x3 blocks (full to, gone by), 4x4 blocks.
const NEAR_LEVELS := [
	["Light", Vector2(3, 8), Vector2.ZERO],
	["Medium", Vector2(5, 14), Vector2.ZERO],
	["Strong", Vector2(8, 22), Vector2.ZERO],
	["Wide", Vector2(12, 35), Vector2.ZERO],
	["Bold", Vector2(8, 22), Vector2(3, 8)],
	["Boldest", Vector2(12, 35), Vector2(5, 14)],
]
var near_level := 1
var near_button: Button
# Even+Near distance: name, 2x2 fade-out, 3x3 fade-in, 4x4 fade-in (metres).
const FAR_LEVELS := [
	["Even", Vector2.ZERO, Vector2.ZERO, Vector2.ZERO],
	["Sharper", Vector2(25, 60), Vector2.ZERO, Vector2.ZERO],
	["Soft", Vector2.ZERO, Vector2(40, 90), Vector2.ZERO],
	["Softer", Vector2.ZERO, Vector2(18, 45), Vector2.ZERO],
	["Hazy", Vector2.ZERO, Vector2(18, 45), Vector2(45, 100)],
]
var far_level := 0
var far_button: Button
const SMOOTH_SHADER = preload("res://voxel/smooth.gdshader")
const SMOOTH_NAMES := ["Off", "Soft", "Paint", "Strong"]
const AREA_NAMES := ["All", "Sky", "Far", "Near"]
var smooth_style := 0
var smooth_area := 0
var smooth_button: Button
var area_button: Button
var smooth_view: SubViewport
var smooth_rect: TextureRect
var ground_button: Button
const WIND_LEVELS := [["Off", 0.0], ["Light", 0.45], ["Breezy", 1.0], ["Stormy", 2.6]]
var wind_level := 2
var wind_button: Button
var wind_time := 0.0
var steady_ground := true
var music: AudioStreamPlayer
var heights := [144, 180, 240, 270, 360, 480, 540, 720]
var quality_index := 2
var move_id := -1
var look_id := -1
var touch_start := Vector2.ZERO
var touch_move := Vector2.ZERO
var yaw := 0.0
var pitch := -0.06
var pos := Vector3.ZERO      # feet position
var velocity := Vector2.ZERO # horizontal, m/s
var eye_y := 0.0
var fps_timer := 0.0

func _ready() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.size = Vector2i(390, 180)
	add_child(view)
	# Optional smoothing at render resolution: the world view drawn through
	# the smoothing shader into a second view of the same size.
	smooth_view = SubViewport.new()
	smooth_view.disable_3d = true
	smooth_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	smooth_view.size = view.size
	add_child(smooth_view)
	smooth_rect = TextureRect.new()
	smooth_rect.texture = view.get_texture()
	smooth_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	smooth_rect.stretch_mode = TextureRect.STRETCH_SCALE
	smooth_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var smooth_material := ShaderMaterial.new()
	smooth_material.shader = SMOOTH_SHADER
	smooth_rect.material = smooth_material
	smooth_view.add_child(smooth_rect)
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
	camera = Camera3D.new()
	camera.fov = 77
	camera.near = 0.09
	camera.far = 400
	world.add_child(camera)
	camera.current = true
	# Full-screen distance softening pass (near sharp, far in soft blocks).
	soften = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	soften.mesh = quad
	soften.position = Vector3(0, 0, -1)
	soften.custom_aabb = AABB(Vector3(-1e4, -1e4, -1e4), Vector3(2e4, 2e4, 2e4))
	soften.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var soften_material := ShaderMaterial.new()
	soften_material.shader = SOFTEN_SHADER
	soften_material.render_priority = 100
	soften.material_override = soften_material
	camera.add_child(soften)
	reset_position()
	_build_hud()
	set_steady_ground(true)
	set_wind_level(wind_level)
	set_soft_mode(soft_mode)
	set_near_level(near_level)
	set_far_level(far_level)
	set_smooth(smooth_style, smooth_area)
	_start_music()
	get_viewport().size_changed.connect(_resize)
	_resize()
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func reset_position() -> void:
	pos = Vector3(START.x, world.ground_height(START.x, START.y), START.y)
	velocity = Vector2.ZERO
	eye_y = pos.y + EYE_HEIGHT
	_place_camera()

func _place_camera() -> void:
	camera.global_transform = Transform3D(Basis.from_euler(Vector3(pitch, yaw, 0.0)), Vector3(pos.x, eye_y, pos.z))
	if smooth_rect != null:
		(smooth_rect.material as ShaderMaterial).set_shader_parameter("camera_pitch", pitch)

func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	hud.add_child(b)
	b.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	return b

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Control.new()
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status = Label.new()
	status.add_theme_font_size_override("font_size", 17)
	status.add_theme_color_override("font_shadow_color", Color.BLACK)
	status.add_theme_constant_override("shadow_offset_x", 2)
	status.add_theme_constant_override("shadow_offset_y", 2)
	hud.add_child(status)
	quality = _button("Quality: %dp" % heights[quality_index])
	quality.pressed.connect(_cycle_quality)
	music_button = _button("Music: on")
	music_button.pressed.connect(_toggle_music)
	distance_button = _button("Soft: Even+Near")
	distance_button.pressed.connect(_toggle_distance)
	near_button = _button("Near: Medium")
	near_button.pressed.connect(_cycle_near)
	far_button = _button("Far: Even")
	far_button.pressed.connect(_cycle_far)
	smooth_button = _button("Smooth: Off")
	smooth_button.pressed.connect(_cycle_smooth)
	area_button = _button("Area: All")
	area_button.pressed.connect(_cycle_area)
	wind_button = _button("Wind: Breezy")
	wind_button.pressed.connect(_cycle_wind)
	ground_button = _button("Ground: steady")
	ground_button.pressed.connect(_toggle_ground)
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
	smooth_view.size = view.size
	smooth_rect.position = Vector2.ZERO
	smooth_rect.size = Vector2(view.size)
	(smooth_rect.material as ShaderMaterial).set_shader_parameter("vertical_fov", deg_to_rad(camera.fov))
	world.set_pixel_angle(camera.fov, h)
	var margin_x := maxf(32.0, sz.x * 0.025)
	var margin_y := maxf(20.0, sz.y * 0.03)
	if OS.has_feature("mobile"):
		var safe := DisplayServer.get_display_safe_area()
		var window_size := DisplayServer.window_get_size()
		if safe.size.x > 0 and window_size.x > 0:
			margin_x = maxf(margin_x, float(window_size.x - safe.end.x) * sz.x / float(window_size.x) + 20.0)
		if safe.size.y > 0 and window_size.y > 0:
			margin_y = maxf(margin_y, float(safe.position.y) * sz.y / float(window_size.y) + 12.0)
	# Four big buttons in a 2x2 grid in the top-right corner.
	var bw := maxf(230.0, sz.y * 0.30)
	var bh := maxf(64.0, sz.y * 0.095)
	var gap := maxf(10.0, sz.y * 0.012)
	# The Near button sits under Soft and shows only with Even+Near.
	# Near and Far show only with Even+Near; Area only while smoothing.
	var grid := [[distance_button, quality], [near_button, far_button], [smooth_button, area_button], [wind_button, ground_button], [null, music_button]]
	for row in range(5):
		for col in range(2):
			var b: Button = grid[row][col]
			if b == null:
				continue
			b.offset_right = -margin_x - float(1 - col) * (bw + gap)
			b.offset_left = b.offset_right - bw
			b.offset_top = margin_y + float(row) * (bh + gap)
			b.offset_bottom = b.offset_top + bh
			b.add_theme_font_size_override("font_size", roundi(bh * 0.32))
	status.position = Vector2(maxf(26.0, sz.x * 0.025), margin_y)

func _cycle_quality() -> void:
	quality_index = (quality_index + 1) % heights.size()
	quality.text = "Quality: %dp" % heights[quality_index]
	_resize()

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed and is_instance_valid(quality):
		if quality.get_global_rect().has_point(event.position):
			_cycle_quality()
			get_viewport().set_input_as_handled()
		elif music_button.get_global_rect().has_point(event.position):
			_toggle_music()
			get_viewport().set_input_as_handled()
		elif distance_button.get_global_rect().has_point(event.position):
			_toggle_distance()
			get_viewport().set_input_as_handled()
		elif near_button.visible and near_button.get_global_rect().has_point(event.position):
			_cycle_near()
			get_viewport().set_input_as_handled()
		elif far_button.visible and far_button.get_global_rect().has_point(event.position):
			_cycle_far()
			get_viewport().set_input_as_handled()
		elif smooth_button.get_global_rect().has_point(event.position):
			_cycle_smooth()
			get_viewport().set_input_as_handled()
		elif area_button.visible and area_button.get_global_rect().has_point(event.position):
			_cycle_area()
			get_viewport().set_input_as_handled()
		elif wind_button.get_global_rect().has_point(event.position):
			_cycle_wind()
			get_viewport().set_input_as_handled()
		elif ground_button.get_global_rect().has_point(event.position):
			_toggle_ground()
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
		if event.keycode == KEY_F3:
			_toggle_distance()
		if event.keycode == KEY_F5 and near_button.visible:
			_cycle_near()
		if event.keycode == KEY_F6 and far_button.visible:
			_cycle_far()
		if event.keycode == KEY_F7:
			_cycle_smooth()
		if event.keycode == KEY_F8 and area_button.visible:
			_cycle_area()
		if event.keycode == KEY_F9:
			_cycle_wind()
		if event.keycode == KEY_F4:
			_toggle_ground()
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

func _process(delta: float) -> void:
	delta = minf(delta, 0.05)
	var motion := touch_move
	motion.x += float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	motion.y += float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
	var sprint := Input.is_physical_key_pressed(KEY_SHIFT)
	var pads := Input.get_connected_joypads()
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
	pitch = clampf(pitch, -1.42, 1.42)
	step(motion.limit_length(), sprint, delta)
	set_wind_time(wind_time + delta)
	fps_timer += delta
	if fps_timer >= 0.4:
		fps_timer = 0.0
		status.text = "THE UNWRITTEN PATH - VOXEL PAINT TEST   |   %d FPS  •  %.1f ms\n%.0f, %.0f" % [Engine.get_frames_per_second(), 1000.0 / maxf(1.0, Engine.get_frames_per_second()), pos.x, pos.z]

# One movement step: accelerate toward the input direction, refuse ground that
# is too steep, push out of tree trunks, follow the ground smoothly.
func step(motion: Vector2, sprint: bool, delta: float) -> void:
	var fwd := Vector2(-sin(yaw), -cos(yaw))
	var right := Vector2(cos(yaw), -sin(yaw))
	var wish := (right * motion.x - fwd * motion.y) * (7.0 if sprint else 4.1)
	velocity = velocity.move_toward(wish, delta * 25.0)
	var move := velocity * delta
	if move.length_squared() > 0.0:
		var here := world.ground_height(pos.x, pos.z)
		for attempt in [move, Vector2(move.x, 0.0), Vector2(0.0, move.y)]:
			var nx: float = pos.x + attempt.x
			var nz: float = pos.z + attempt.y
			var rise := world.ground_height(nx, nz) - here
			if attempt.length() > 1e-6 and rise / attempt.length() < 1.1 and absf(nx) < 118.0 and absf(nz) < 118.0:
				pos.x = nx
				pos.z = nz
				break
	pos = world.push_out_of_trees(pos, 0.3)
	pos.y = world.ground_height(pos.x, pos.z)
	# Ease the eye over small bumps so walking does not jitter.
	eye_y = lerpf(eye_y, pos.y + EYE_HEIGHT, 1.0 - exp(-delta * 18.0))
	_place_camera()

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
	if music.playing:
		music.stop()
		music_button.text = "Music: off"
	else:
		music.play()
		music_button.text = "Music: on"

# Index into SOFT_NAMES: 0 Sharp (pass off), 1 Near, 2 Even, 3 Even+Near, 4 Far.
func set_soft_mode(m: int) -> void:
	soft_mode = m
	soften.visible = m != 0
	if m != 0:
		(soften.material_override as ShaderMaterial).set_shader_parameter("mode", SOFT_SHADER_MODES[m])
	distance_button.text = "Soft: " + SOFT_NAMES[m]
	near_button.visible = m == 3
	far_button.visible = m == 3

func set_near_level(n: int) -> void:
	near_level = n
	var mat := soften.material_override as ShaderMaterial
	mat.set_shader_parameter("near3", NEAR_LEVELS[n][1])
	mat.set_shader_parameter("near4", NEAR_LEVELS[n][2])
	near_button.text = "Near: " + NEAR_LEVELS[n][0]

func set_far_level(n: int) -> void:
	far_level = n
	var mat := soften.material_override as ShaderMaterial
	mat.set_shader_parameter("far2", FAR_LEVELS[n][1])
	mat.set_shader_parameter("far3", FAR_LEVELS[n][2])
	mat.set_shader_parameter("far4", FAR_LEVELS[n][3])
	far_button.text = "Far: " + FAR_LEVELS[n][0]

func _cycle_far() -> void:
	set_far_level((far_level + 1) % FAR_LEVELS.size())

# Smoothing: 0 off, 1 soft (edge-keeping blur), 2 paint (oil-paint filter),
# 3 strong (wider blur).
func set_smooth(style: int, area: int) -> void:
	smooth_style = style
	smooth_area = area
	var on := style != 0
	smooth_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	screen.texture = smooth_view.get_texture() if on else view.get_texture()
	var mat := smooth_rect.material as ShaderMaterial
	mat.set_shader_parameter("style", style)
	mat.set_shader_parameter("area", area)
	smooth_button.text = "Smooth: " + SMOOTH_NAMES[style]
	area_button.text = "Area: " + AREA_NAMES[area]
	area_button.visible = on

func _cycle_smooth() -> void:
	set_smooth((smooth_style + 1) % SMOOTH_NAMES.size(), smooth_area)

func _cycle_area() -> void:
	set_smooth(smooth_style, (smooth_area + 1) % AREA_NAMES.size())

func _cycle_near() -> void:
	set_near_level((near_level + 1) % NEAR_LEVELS.size())

func _toggle_distance() -> void:
	set_soft_mode((soft_mode + 1) % SOFT_NAMES.size())

# Steady ground: ground seen at a shallow angle uses columns and paint sized
# for how squashed it looks on screen, so it does not flicker in a band a few
# metres ahead. Original = the 0.18.1-0.18.3 ground.
func set_steady_ground(on: bool) -> void:
	steady_ground = on
	world.terrain_material.set_shader_parameter("graze_columns", 0.5 if on else 0.0)
	world.terrain_material.set_shader_parameter("graze_color", 0.5 if on else 0.0)
	ground_button.text = "Ground: steady" if on else "Ground: original"

func _toggle_ground() -> void:
	set_steady_ground(not steady_ground)

# Wind: 0 Off, 1 Light, 2 Breezy (default), 3 Stormy.
# The wind also drives the sky swirl and the lake ripples; Off stills all.
func set_wind_level(n: int) -> void:
	wind_level = n
	var k: float = WIND_LEVELS[n][1]
	world.dab_material.set_shader_parameter("wind_strength", k)
	world.terrain_material.set_shader_parameter("water_motion", 0.0 if k == 0.0 else 0.6 + 0.4 * k)
	world.sky_material.set_shader_parameter("swirl", 0.0 if k == 0.0 else 1.0)
	wind_button.text = "Wind: " + WIND_LEVELS[n][0]

func _cycle_wind() -> void:
	set_wind_level((wind_level + 1) % WIND_LEVELS.size())

func set_wind_time(t: float) -> void:
	wind_time = fmod(t, 3600.0)
	world.dab_material.set_shader_parameter("wind_time", wind_time)
	world.terrain_material.set_shader_parameter("water_time", wind_time)
	world.sky_material.set_shader_parameter("sky_time", wind_time)
