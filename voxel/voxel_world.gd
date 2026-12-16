extends Node3D
# Voxel Paint prototype world: painted height/colour maps drawn as voxel
# columns by a full-screen ray pass (voxel/terrain.gdshader), brush-stroke
# trees (voxel/dabs.gdshader) and the Van Gogh stroke sky. No terrain or tree
# models: the only meshes are one screen quad and the tiny stroke cards.

const MAP_SIZE := 1024
const CELL := 0.25
const HALF := MAP_SIZE * CELL * 0.5
const TERRAIN_SHADER = preload("res://voxel/terrain.gdshader")
const DAB_SHADER = preload("res://voxel/dabs.gdshader")
const LAKE_SIZE := 512
var sky_material: ShaderMaterial
var lake_texture: ImageTexture
const SKY_SHADER = preload("res://vangogh_sky.gdshader")
const SUN_DIR := Vector3(-0.65, 0.42, -0.63)

var heights := PackedFloat32Array()
var max_height := 0.0
var terrain_material: ShaderMaterial
var terrain: MeshInstance3D
var dab_material: ShaderMaterial
var dab_chunks: Array[MultiMeshInstance3D] = []
var dab_count := 0
var trees: Array = []          # [x, z, kind, scale, yaw, seed]
var tree_grid := {}            # Vector2i(4 m cell) -> Array of tree indices

func _ready() -> void:
	_load_heights()
	_load_trees()
	_environment()
	_terrain()
	_tree_strokes()

func _load_heights() -> void:
	var f := FileAccess.open("res://voxel/maps/height.f32", FileAccess.READ)
	var bytes := f.get_buffer(MAP_SIZE * MAP_SIZE * 4)
	heights = bytes.to_float32_array()
	for v in heights:
		max_height = maxf(max_height, v)

func _load_trees() -> void:
	var f := FileAccess.open("res://voxel/maps/trees.txt", FileAccess.READ)
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var p := line.split_floats(" ", false)
		if p.size() < 6:
			continue
		var t := [p[0], p[1], int(p[2]), p[3], p[4], int(p[5])]
		var key := Vector2i(floori(p[0] / 4.0), floori(p[1] / 4.0))
		if not tree_grid.has(key):
			tree_grid[key] = []
		tree_grid[key].append(trees.size())
		trees.append(t)

func _environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	sky_material = ShaderMaterial.new()
	sky_material.shader = SKY_SHADER
	sky_material.set_shader_parameter("swirl", 1.0)
	sky.sky_material = sky_material
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.7)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _terrain() -> void:
	var img := Image.create_from_data(MAP_SIZE, MAP_SIZE, false, Image.FORMAT_RF, heights.to_byte_array())
	img.generate_mipmaps()
	var height_tex := ImageTexture.create_from_image(img)
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = TERRAIN_SHADER
	terrain_material.set_shader_parameter("height_tex", height_tex)
	terrain_material.set_shader_parameter("color_tex", load("res://voxel/maps/color.png"))
	terrain_material.set_shader_parameter("map_size", MAP_SIZE)
	terrain_material.set_shader_parameter("cell", CELL)
	terrain_material.set_shader_parameter("max_height", max_height + 0.5)
	terrain_material.set_shader_parameter("sun_dir", SUN_DIR)
	# Lake depth (metres, 512 x 512 over the map) for the water shading.
	var lake_bytes := FileAccess.get_file_as_bytes("res://voxel/maps/lake_depth.f32")
	if lake_bytes.size() == LAKE_SIZE * LAKE_SIZE * 4:
		var lake_img := Image.create_from_data(LAKE_SIZE, LAKE_SIZE, false, Image.FORMAT_RF, lake_bytes)
		lake_texture = ImageTexture.create_from_image(lake_img)
		terrain_material.set_shader_parameter("lake_tex", lake_texture)
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	terrain = MeshInstance3D.new()
	terrain.mesh = quad
	terrain.material_override = terrain_material
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The pass covers the whole screen wherever the camera is: never cull it.
	terrain.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	add_child(terrain)

# Trees: brush-stroke dabs precomputed by tools/gen_voxel_maps.py, one
# MultiMesh per 32 m chunk so chunks behind the camera are culled.
func _tree_strokes() -> void:
	dab_material = ShaderMaterial.new()
	dab_material.shader = DAB_SHADER
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var f := FileAccess.open("res://voxel/maps/dabs.f32", FileAccess.READ)
	var idx := FileAccess.open("res://voxel/maps/dabs_index.txt", FileAccess.READ)
	while not idx.eof_reached():
		var line := idx.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var p := line.split(" ", false)
		var count := int(p[2])
		var data := f.get_buffer(count * 20 * 4).to_float32_array()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = quad
		mm.instance_count = count
		mm.buffer = data
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = dab_material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var x0 := int(p[0]) * 32.0 - HALF
		var z0 := int(p[1]) * 32.0 - HALF
		node.custom_aabb = AABB(Vector3(x0 - 6.0, -2.0, z0 - 6.0), Vector3(44.0, max_height + 20.0, 44.0))
		add_child(node)
		dab_chunks.append(node)
		dab_count += count

func set_pixel_angle(fov_deg: float, view_height: int) -> void:
	var pa := 2.0 * tan(deg_to_rad(fov_deg) * 0.5) / float(maxi(view_height, 1))
	# Column and stroke sizes never get finer than at 180p, so the world has
	# the same shapes at every quality setting.
	var lod_pa := maxf(pa, 2.0 * tan(deg_to_rad(fov_deg) * 0.5) / 180.0)
	terrain_material.set_shader_parameter("pixel_angle", pa)
	terrain_material.set_shader_parameter("lod_pixel_angle", lod_pa)
	dab_material.set_shader_parameter("pixel_angle", lod_pa)

func _h(i: int, j: int) -> float:
	return heights[clampi(j, 0, MAP_SIZE - 1) * MAP_SIZE + clampi(i, 0, MAP_SIZE - 1)]

# Smooth (bilinear) ground height for walking.
func ground_height(x: float, z: float) -> float:
	var gx := (x + HALF) / CELL - 0.5
	var gz := (z + HALF) / CELL - 0.5
	var i := floori(gx)
	var j := floori(gz)
	var fx := gx - i
	var fz := gz - j
	return lerpf(lerpf(_h(i, j), _h(i + 1, j), fx), lerpf(_h(i, j + 1), _h(i + 1, j + 1), fx), fz)

# Push a position out of tree trunks.
func push_out_of_trees(pos: Vector3, radius: float) -> Vector3:
	var key := Vector2i(floori(pos.x / 4.0), floori(pos.z / 4.0))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := key + Vector2i(dx, dz)
			if not tree_grid.has(k):
				continue
			for idx in tree_grid[k]:
				var t: Array = trees[idx]
				var r: float = radius + (0.42 if int(t[2]) != 2 else 0.7) * float(t[3])
				var d := Vector2(pos.x - float(t[0]), pos.z - float(t[1]))
				if d.length_squared() < r * r and d.length_squared() > 1e-6:
					d = d.normalized() * r
					pos.x = float(t[0]) + d.x
					pos.z = float(t[1]) + d.y
	return pos
