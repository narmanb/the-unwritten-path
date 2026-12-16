extends Node3D

const SURFACE = preload("res://surface.gdshader")
const Paint = preload("res://paint.gd")
const WATER = preload("res://water.gdshader")
const Classic = preload("res://classic.gd")
const CLASSIC_SHADER = preload("res://classic.gdshader")
const CLASSIC_WATER = preload("res://classic_water.gdshader")
const Vista = preload("res://vista.gd")
const Painter = preload("res://painter.gd")
const PAINTER_SHADER = preload("res://painterly.gdshader")
const PAINTER_WATER = preload("res://painter_water.gdshader")
var painted_atlas: ImageTexture
var canopy_tex: ImageTexture
var canopy_trees: Array[Vector3] = []
var painted_pine: Mesh
var painted_crown: Mesh
var painted_sky: ImageTexture
var old_sky: ImageTexture
var sky_material: PanoramaSkyMaterial
var van_gogh_sky: ShaderMaterial
var van_gogh := false
var painted_details: Node3D
var style_mode := 0
var scene_environment: Environment
var flat_saved: Dictionary = {}
var flat_materials: Dictionary = {}
var scene_flat := false
const CASTLE_BASE := 14.5
var atlas: ImageTexture
var classic_mode := false
var swaps: Array[Dictionary] = []
var classic_extras: Node3D
var classic_materials: Dictionary = {}
var classic_water: ShaderMaterial
var classic_pine: Mesh
var classic_crown: Mesh
var classic_rock: Mesh
var classic_tuft: Mesh
var noise := FastNoiseLite.new()
var rng := RandomNumberGenerator.new()
var terrain_mat: ShaderMaterial
var leaf_mat: ShaderMaterial
var trunk_mat: ShaderMaterial
var stone_mat: ShaderMaterial
var wood_mat: ShaderMaterial
var grass_mat: ShaderMaterial
var rock_mat: ShaderMaterial
var paints: Dictionary

func ground_height(x: float, z: float) -> float:
	var hills := 4.1 + noise.get_noise_2d(x, z) * 5.0 + noise.get_noise_2d(x * 2.8, z * 2.8) * 0.9
	# A broad wooded rise provides a visible landmark from the valley floor.
	var dx := x - 22.0
	var dz := z + 59.0
	hills += 11.7 * exp(-(dx*dx / 950.0 + dz*dz / 1350.0))
	var river := absf(x - river_x(z))
	var lake := Vector2(x + 27, z + 41).length()
	hills = lerpf(-0.95, hills, smoothstep(3.3, 9.0, river))
	hills = lerpf(-1.15, hills, smoothstep(17.0, 24.0, lake))
	var castle_dist := maxf(absf(x - 22.0) / 17.0, absf(z + 59.0) / 18.0)
	hills = lerpf(CASTLE_BASE, hills, smoothstep(0.85, 1.85, castle_dist))
	var path_dist := absf(x - path_x(z))
	if path_dist < 4.0 and river > 10.0 and lake > 25.0:
		var path_y := lerpf(3.8, CASTLE_BASE, 1.0 - smoothstep(-45.0, -8.0, z))
		hills = lerpf(path_y, hills, smoothstep(1.4, 4.0, path_dist))
	var edge := maxf(absf(x), absf(z))
	hills += smoothstep(75.0, 103.0, edge) * (8.0 + 14.0 * absf(noise.get_noise_2d(x * 0.8 + 120, z * 0.8)))
	return hills

# Match the actual two-meter triangle mesh, not the analytic height between samples.
func mesh_height(x: float, z: float) -> float:
	var x0 := floorf(x / 2.0) * 2.0
	var z0 := floorf(z / 2.0) * 2.0
	var fx := (x - x0) / 2.0
	var fz := (z - z0) / 2.0
	var b := ground_height(x0 + 2.0, z0)
	var c := ground_height(x0, z0 + 2.0)
	if fx + fz <= 1.0:
		var a := ground_height(x0, z0)
		return a + (b-a)*fx + (c-a)*fz
	var d := ground_height(x0 + 2.0, z0 + 2.0)
	return d + (c-d)*(1.0-fx) + (b-d)*(1.0-fz)

func river_x(z: float) -> float:
	return -15.0 + sin(z * 0.045) * 9.0

func path_x(z: float) -> float:
	return lerpf(17.0 + sin(z * 0.052) * 6.0, 22.0, 1.0 - smoothstep(-46.0, -22.0, z))

func _ready() -> void:
	noise.seed = 43681
	noise.frequency = 0.022
	noise.fractal_octaves = 3
	rng.seed = 92715
	paints = Paint.make_tiles()
	atlas = Classic.new().make_atlas()
	painted_atlas = Painter.make_atlas()
	painted_pine = Painter.foliage(true)
	painted_crown = Painter.foliage(false)
	classic_pine = Classic.pine()
	classic_crown = Classic.crown()
	classic_rock = Classic.rock()
	classic_tuft = Classic.tuft()
	terrain_mat = mat(0, Color.WHITE)
	leaf_mat = mat(1, Color.WHITE)
	trunk_mat = mat(2, Color.WHITE)
	stone_mat = mat(3, Color.WHITE)
	wood_mat = mat(2, Color(1.0, 0.85, 0.69))
	grass_mat = mat(4, Color.WHITE)
	rock_mat = mat(5, Color.WHITE)
	_environment()
	_terrain()
	_water()
	_woods()
	canopy_tex = Painter.canopy_map(canopy_trees)
	_castle()
	_classic_scenery()
	_painted_architecture()

func mat(mode: int, tint: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SURFACE
	m.set_shader_parameter("kind", mode)
	m.set_shader_parameter("tint", tint)
	for key in paints:
		m.set_shader_parameter(key, paints[key])
	return m

func _environment() -> void:
	var env := Environment.new()
	scene_environment = env
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var sm := PanoramaSkyMaterial.new()
	old_sky = Paint.make_sky()
	painted_sky = Paint.make_sky(true)
	sky_material = sm
	sm.panorama = old_sky
	sky.sky_material = sm
	env.sky = sky
	van_gogh_sky = ShaderMaterial.new()
	van_gogh_sky.shader = preload("res://vangogh_sky.gdshader")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.68, 0.76)
	env.ambient_light_energy = 0.57

	env.fog_enabled = true
	env.fog_light_color = Color(0.39, 0.47, 0.49)
	env.fog_density = 0.0065
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-34, -35, 0)
	sun.light_color = Color(1.0, 0.83, 0.61)
	sun.light_energy = 0.95
	sun.shadow_enabled = false
	add_child(sun)

func _terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in range(100):
		for ix in range(100):
			var x := -100.0 + ix * 2.0
			var z := -100.0 + iz * 2.0
			var a := Vector3(x, ground_height(x, z), z)
			var b := Vector3(x + 2, ground_height(x + 2, z), z)
			var c := Vector3(x, ground_height(x, z + 2), z + 2)
			var d := Vector3(x + 2, ground_height(x + 2, z + 2), z + 2)
			for v in [a, b, c, b, d, c]:
				st.add_vertex(v)
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = terrain_mat
	add_child(mi)
	mi.create_trimesh_collision()
	_register(mi, terrain_mat, 0)

func _water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(175, 175)
	var wm := ShaderMaterial.new()
	wm.shader = WATER
	var w := MeshInstance3D.new()
	w.mesh = plane
	w.material_override = wm
	w.position.y = 0.25
	add_child(w)
	classic_water = ShaderMaterial.new()
	classic_water.shader = CLASSIC_WATER
	classic_water.set_shader_parameter("atlas", atlas)
	swaps.append({"node": w, "modern": wm, "classic": classic_water})

func _batch(mesh: Mesh, material: Material, transforms: Array, colors: Array, shadow: bool = false, classic_mesh: Mesh = null, classic_kind: int = -1) -> void:
	if transforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if classic_kind >= 0:
		_register(mi, material, classic_kind, classic_mesh, mesh)
		if classic_kind == 1 or classic_kind == 6:
			var center := Vector3.ZERO
			for item in transforms:
				var tr: Transform3D = item
				center += tr.origin
			mi.set_meta("batch_center", center / float(transforms.size()))

func tf(pos: Vector3, scale: Vector3, angle: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, angle).scaled(scale), pos)

func _woods() -> void:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.57
	trunk.bottom_radius = 1.0
	trunk.height = 1.0
	trunk.radial_segments = 6
	trunk.rings = 0
	var crown := _bough_mesh(false)
	var tuft := _tuft_mesh()
	var pine := _bough_mesh(true)
	var stone := SphereMesh.new()
	stone.radial_segments = 7
	stone.rings = 3
	stone.radius = 1
	stone.height = 2
	# Spatial batches avoid a single huge always-visible forest instance.
	for cz in range(6):
		for cx in range(6):
			var tt: Array = []
			var tc: Array = []
			var ct: Array = []
			var cc: Array = []
			var pt: Array = []
			var pc: Array = []
			var rt: Array = []
			var rc: Array = []
			var gt: Array = []
			var gc: Array = []
			for i in range(34):
				var x := -90.0 + cx * 30.0 + rng.randf_range(1, 29)
				var z := -90.0 + cz * 30.0 + rng.randf_range(1, 29)
				# Maintain a view corridor from the road to the hilltop castle.
				# Move potentially obstructing trees outward instead of deleting the forest.
				if z < 57.0 and z > -41.0:
					var view_x := lerpf(19.0, 22.0, clampf((54.0-z)/113.0,0.0,1.0))
					var clearance := lerpf(8.5, 5.5, clampf((36.0-z)/77.0,0.0,1.0)) * lerpf(0.65, 1.0, 1.0 - smoothstep(32.0, 57.0, z))
					if absf(x-view_x) < clearance:
						x = view_x + (clearance + absf(x-view_x)*0.45) * (-1.0 if x < view_x else 1.0)
				var y := mesh_height(x, z)
				if y < 1.1 or absf(x - path_x(z)) < 3.5 or (absf(x - 22.0) < 20 and absf(z + 59.0) < 20):
					continue
				var h := rng.randf_range(5.8, 11.5)
				canopy_trees.append(Vector3(x,h,z))
				var r := h * rng.randf_range(0.033, 0.050)
				var base := Color(0.78, 0.78, 0.77).lerp(Color(1.0, 0.98, 0.88), rng.randf())
				tt.append(tf(Vector3(x, y + h * 0.5, z), Vector3(r, h, r), rng.randf() * TAU))
				tc.append(base)
				# Tree collisions only for trunks, batched visual crowns are non-solid.
				if absf(x) < 75 and absf(z) < 75:
					var body := StaticBody3D.new()
					var shape := CollisionShape3D.new()
					var cyl := CylinderShape3D.new()
					cyl.radius = r
					cyl.height = h
					shape.shape = cyl
					body.add_child(shape)
					body.position = Vector3(x, y + h * 0.5, z)
					add_child(body)
				if rng.randf() < 0.68:
					for j in range(5):
						var f := float(j)
						var width := h * (0.24 - f * 0.039)
						pt.append(tf(Vector3(x, y + h * (0.30 + f * 0.155), z), Vector3(width, h * (0.34 - f * 0.025), width), rng.randf() * TAU))
						pc.append(Color(0.62, 0.72, 0.74).lerp(Color(1.0, 1.0, 0.90), clampf(f / 4.0 + rng.randf() * 0.12, 0.0, 1.0)))
				else:
					for j in range(7):
						var a := float(j) * 2.39996
						var spread := h * rng.randf_range(0.045, 0.20)
						var size := h * rng.randf_range(0.13, 0.23)
						ct.append(tf(Vector3(x + cos(a) * spread, y + h * rng.randf_range(0.76, 0.98), z + sin(a) * spread), Vector3(size, size * 0.75, size), a))
						cc.append(Color(0.72, 0.78, 0.72).lerp(Color(1.0, 1.0, 0.91), rng.randf()))
			for i in range(145):
				var x := -90.0 + cx * 30.0 + rng.randf_range(0, 30)
				var z := -90.0 + cz * 30.0 + rng.randf_range(0, 30)
				var y := mesh_height(x, z)
				if y < 0.8 or absf(x - path_x(z)) < 2.0 or (absf(x - 22.0) < 18 and absf(z + 59.0) < 18):
					continue
				if i < 10:
					var s := rng.randf_range(0.4, 1.9)
					rt.append(tf(Vector3(x, y + s * 0.2, z), Vector3(s, s * 0.55, s * 0.8), rng.randf() * TAU))
					rc.append(Color(0.72, 0.78, 0.82).lerp(Color(1.0, 0.95, 0.86), rng.randf()))
				else:
					var s := rng.randf_range(0.23, 0.72)
					gt.append(tf(Vector3(x, y - 0.04, z), Vector3(s, s, s), rng.randf() * TAU))
					gc.append(Color(0.70, 0.78, 0.67).lerp(Color(1.0, 0.98, 0.82), rng.randf()))
			_batch(trunk, trunk_mat, tt, tc, false, null, 2)
			_batch(crown, leaf_mat, ct, cc, false, classic_crown, 6)
			_batch(pine, leaf_mat, pt, pc, false, classic_pine, 1)
			_batch(stone, rock_mat, rt, rc, false, classic_rock, 5)
			_batch(tuft, grass_mat, gt, gc, false, classic_tuft, 4)

func _box(pos: Vector3, size: Vector3, material: Material, solid: bool = true) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_register(mi, material, 7 if material == wood_mat else 3)
	if solid:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		shape.shape = bs
		body.add_child(shape)
		mi.add_child(body)

func _castle() -> void:
	var x := 22.0
	var z := -59.0
	var base := CASTLE_BASE
	# Courtyard paving is painted directly onto the terrain; no coplanar floor mesh.
	for s in [-1, 1]:
		var side := float(s)
		_box(Vector3(x + side * 13, base + 3, z), Vector3(1.5, 6, 27), stone_mat)
		_box(Vector3(x + side * 8, base + 3, z + 13), Vector3(10, 6, 1.5), stone_mat)
		for j in range(9):
			_box(Vector3(x + side * 13, base + 6.5, z - 12 + j * 3), Vector3(1.6, 1.2, 1.6), stone_mat, false)
		for j in range(4):
			_box(Vector3(x + side * (4.5 + j * 2.5), base + 6.5, z + 13), Vector3(1.4, 1.2, 1.6), stone_mat, false)
		for t in [-1, 1]:
			var p := Vector3(x + side * 13, base + 4.5, z + float(t) * 13)
			_box(p, Vector3(4.5, 9, 4.5), stone_mat)
			for a in [-1, 1]:
				for b in [-1, 1]:
					_box(p + Vector3(float(a) * 1.6, 5.1, float(b) * 1.6), Vector3(1.3, 1.3, 1.3), stone_mat, false)
	_box(Vector3(x, base + 3, z - 13), Vector3(26, 6, 1.5), stone_mat)
	for j in range(9):
		_box(Vector3(x - 12 + j * 3, base + 6.5, z - 13), Vector3(1.5, 1.2, 1.6), stone_mat, false)
	_box(Vector3(x, base + 5.8, z + 13), Vector3(6.2, 1.4, 1.6), stone_mat)
	_box(Vector3(x, base + 4, z - 6), Vector3(10, 8, 9), stone_mat)
	_box(Vector3(x, base + 8.4, z - 6), Vector3(11, 0.8, 10), stone_mat)
	for j in range(4):
		for side in [-1, 1]:
			_box(Vector3(x - 4.5 + j * 3, base + 9, z - 6 + float(side) * 4.4), Vector3(1.2, 1.0, 1.2), stone_mat, false)
	# Taller central watchtower breaks the low rectangular skyline.
	_box(Vector3(x, base + 12.5, z - 6), Vector3(5.8, 9.0, 5.6), stone_mat)
	_box(Vector3(x, base + 17.0, z - 6), Vector3(6.6, 0.75, 6.4), stone_mat)
	# A crossing near the river's narrow section. Deck is elevated; low approach steps.
	var bz := 15.0
	var bx := river_x(bz)
	_box(Vector3(bx, 3.45, bz), Vector3(20, 0.5, 3.2), wood_mat)
	for s in [-1, 1]:
		for i in range(5):
			var px := bx + float(s) * (10.5 + i * 0.9)
			var py := lerpf(3.4, ground_height(px, bz), float(i + 1) / 5.0)
			_box(Vector3(px, py - 0.25, bz), Vector3(1.05, 0.5, 3.2), wood_mat)
	for i in range(9):
		for s in [-1, 1]:
			_box(Vector3(bx - 9 + i * 2.25, 3.95, bz + float(s) * 1.5), Vector3(0.15, 1.0, 0.15), wood_mat, false)

func _bough_mesh(conifer: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring_count := 12
	var ys: Array = [-0.50, -0.18, 0.18, 0.50] if conifer else [-0.75, -0.40, 0.34, 0.88]
	var radii: Array = [0.78, 1.0, 0.48, 0.04] if conifer else [0.34, 0.86, 1.0, 0.26]
	var rings: Array = []
	for j in range(ys.size()):
		var row: Array[Vector3] = []
		for i in range(ring_count):
			var angle := TAU * float(i) / float(ring_count)
			var jag := 1.0 + 0.12 * sin(angle * 5.0 + j * 1.7)
			if conifer and j <= 1:
				jag *= 1.16 if i % 2 == 0 else 0.69
			var yy: float = ys[j] + 0.07 * sin(angle * 3.0 + j)
			row.append(Vector3(cos(angle) * radii[j] * jag, yy, sin(angle) * radii[j] * jag))
		rings.append(row)
	for j in range(rings.size() - 1):
		for i in range(ring_count):
			var k := (i + 1) % ring_count
			var a: Vector3 = rings[j][i]
			var b: Vector3 = rings[j][k]
			var c: Vector3 = rings[j + 1][i]
			var d: Vector3 = rings[j + 1][k]
			for v in [a, b, c, b, d, c]:
				st.set_uv(Vector2(v.x * 0.45 + v.z * 0.34, v.y * 0.5))
				st.add_vertex(v)
	for i in range(ring_count):
		var k := (i + 1) % ring_count
		for v in [Vector3(0, ys[0], 0), rings[0][k], rings[0][i], Vector3(0, ys[-1], 0), rings[-1][i], rings[-1][k]]:
			st.set_uv(Vector2(v.x, v.z))
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()

func _tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(6):
		var a := float(i) * 2.39996
		var side := Vector3(cos(a), 0, sin(a)) * 0.075
		var base := Vector3(sin(a), 0, cos(a)) * 0.10
		var tip := base * 2.7 + Vector3(0, 0.65 + 0.32 * sin(a * 2.7), 0)
		var left := base - side
		var right := base + side
		for v in [left, right, tip, right, left, tip]:
			st.set_uv(Vector2(v.x, v.y))
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()

func _classic_mat(kind: int) -> ShaderMaterial:
	if classic_materials.has(kind):
		return classic_materials[kind] as ShaderMaterial
	var m := ShaderMaterial.new()
	m.shader = CLASSIC_SHADER
	m.set_shader_parameter("atlas", atlas)
	m.set_shader_parameter("kind", kind)
	classic_materials[kind] = m
	return m

func _register(node: GeometryInstance3D, modern: Material, kind: int, old_mesh: Mesh = null, new_mesh: Mesh = null) -> void:
	swaps.append({"node": node, "modern": modern, "classic": _classic_mat(kind), "classic_mesh": old_mesh, "modern_mesh": new_mesh, "kind": kind})

func set_style(mode: int) -> void:
	style_mode = mode
	var painted := mode == 0
	var enabled := mode != 2
	classic_mode = enabled
	# Switch shared materials in-place, including distant scenery.
	for key in classic_materials:
		var mat_ref := classic_materials[key] as ShaderMaterial
		mat_ref.shader = PAINTER_SHADER if painted else CLASSIC_SHADER
		mat_ref.set_shader_parameter("atlas", painted_atlas if painted else atlas)
		mat_ref.set_shader_parameter("kind", int(key))
		mat_ref.set_shader_parameter("smooth_atlas", painted_atlas if painted else atlas)
		if painted:
			mat_ref.set_shader_parameter("canopy", canopy_tex)
	classic_water.shader = PAINTER_WATER if painted else CLASSIC_WATER
	classic_water.set_shader_parameter("atlas", painted_atlas if painted else atlas)
	for entry in swaps:
		var node := entry["node"] as GeometryInstance3D
		node.material_override = entry["classic"] if enabled else entry["modern"]
		if node is MultiMeshInstance3D and entry.has("classic_mesh") and entry["classic_mesh"] != null:
			var mm_node := node as MultiMeshInstance3D
			var selected := (entry["classic_mesh"] if enabled else entry["modern_mesh"]) as Mesh
			if painted:
				if int(entry.get("kind",-1)) == 1:
					selected = painted_pine
				elif int(entry.get("kind",-1)) == 6:
					selected = painted_crown
			mm_node.multimesh.mesh = selected
	if is_instance_valid(classic_extras):
		classic_extras.visible = enabled
		# Distant trees keep the much cheaper original meshes.
	if is_instance_valid(painted_details):
		painted_details.visible = painted
	if is_instance_valid(sky_material):
		sky_material.panorama = painted_sky if painted else old_sky

func _classic_scenery() -> void:
	classic_extras = Node3D.new()
	classic_extras.name = "Classic skyline"
	add_child(classic_extras)
	# Continuous, faceted mountain ranges with a wooded foreground ridge.
	Vista.populate(classic_extras, _classic_mat(8), _classic_mat(1), classic_pine)
	var roof_mesh := Classic.roof()
	for sx in [-1,1]:
		for sz in [-1,1]:
			var roof := MeshInstance3D.new()
			roof.mesh = roof_mesh
			roof.material_override = _classic_mat(9)
			roof.position = Vector3(22.0+13.0*float(sx),CASTLE_BASE+10.0,-59.0+13.0*float(sz))
			roof.scale = Vector3(3.25, 6.0 + (1.4 if sx == -1 else 0.0), 3.25)
			classic_extras.add_child(roof)
	var keep := MeshInstance3D.new()
	keep.mesh = roof_mesh
	keep.material_override = _classic_mat(9)
	keep.position = Vector3(22.0, CASTLE_BASE+17.35, -65.0)
	keep.scale = Vector3(3.8, 9.5, 3.8)
	classic_extras.add_child(keep)
	classic_extras.visible = false

# Painted architectural accents are slightly proud of the wall surface, never
# coplanar with the terrain or existing stone. Decorative only.
func _detail(pos: Vector3, size: Vector3, kind: int) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = _classic_mat(kind)
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	painted_details.add_child(mi)

func _painted_architecture() -> void:
	painted_details = Node3D.new()
	painted_details.name = "Illustrated architecture"
	add_child(painted_details)
	var base := CASTLE_BASE
	for s in [-1,1]:
		for t in [-1,1]:
			var x := 22.0+float(s)*13.0
			var z := -59.0+float(t)*13.0
			for j in range(2):
				var y := base+3.6+float(j)*3.2
				_detail(Vector3(x,y,z+2.28),Vector3(.32,1.35,.06),10)
				_detail(Vector3(x,y,z-2.28),Vector3(.32,1.35,.06),10)
				_detail(Vector3(x+2.28,y,z),Vector3(.06,1.35,.32),10)
				_detail(Vector3(x-2.28,y,z),Vector3(.06,1.35,.32),10)
	for j in range(3):
		_detail(Vector3(22.0,base+10.1+float(j)*2.5,-62.17),Vector3(.42,1.28,.07),10)
	painted_details.visible = false

# Keep the elaborate silhouette geometry near the player. At distance use
# the original, cheaper shared meshes with the same painted material.
func update_painted_lod(eye: Vector3) -> void:
	if style_mode != 0:
		return
	for entry in swaps:
		var kind := int(entry.get("kind",-1))
		if kind != 1 and kind != 6:
			continue
		var mi := entry["node"] as MultiMeshInstance3D
		if mi == null or not mi.has_meta("batch_center"):
			continue
		var center: Vector3 = mi.get_meta("batch_center")
		var rich: Mesh = painted_pine if kind == 1 else painted_crown
		var simple: Mesh = entry["classic_mesh"]
		var threshold := 76.0 if mi.multimesh.mesh == rich else 62.0
		var selected: Mesh = rich if eye.distance_squared_to(center) < threshold*threshold else simple
		if mi.multimesh.mesh != selected:
			mi.multimesh.mesh = selected

# Experimental close-range pigment detail, independent of the world style.
func _active_solid_materials() -> Array[ShaderMaterial]:
	var active: Array[ShaderMaterial] = []
	if style_mode == 2:
		active.assign([terrain_mat,leaf_mat,trunk_mat,stone_mat,wood_mat,grass_mat,rock_mat])
	else:
		for key in classic_materials:
			active.append(classic_materials[key] as ShaderMaterial)
	return active

func set_near_detail(enabled: bool) -> void:
	for mat_ref in _active_solid_materials():
		mat_ref.set_shader_parameter("near_detail", enabled)

func set_motion_paint(mode: int) -> void:
	for mat_ref in _active_solid_materials():
		mat_ref.set_shader_parameter("motion_paint", mode)

# Astra grain motion: 0 Native, 1 Even (fixed per-pixel sample offsets).
func set_grain_motion(mode: int) -> void:
	for mat_ref in _active_solid_materials():
		mat_ref.set_shader_parameter("grain_motion", mode)

# Independent terrain sampling, so Art: Off is a valid diagnostic.
func set_ground_sampling(mode: int) -> void:
	for mat_ref in _active_solid_materials():
		mat_ref.set_shader_parameter("ground_sampling", mode)

# Full-world diagnostic. Temporarily override every visual mesh, including
# instanced vegetation, mountain scenery, water and architectural details.
# No mesh, transform, collision, camera, or visibility is modified.
func _flat_material(key: int) -> StandardMaterial3D:
	if flat_materials.has(key):
		return flat_materials[key] as StandardMaterial3D
	var colors: Array[Color] = [
		Color(.31,.43,.29), Color(.20,.37,.26), Color(.46,.32,.22),
		Color(.58,.56,.50), Color(.49,.60,.34), Color(.42,.46,.49),
		Color(.28,.44,.32), Color(.55,.39,.24), Color(.44,.49,.60),
		Color(.60,.35,.30), Color(.21,.21,.24), Color(.24,.42,.57)
	]
	var mat_ref := StandardMaterial3D.new()
	mat_ref.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_ref.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat_ref.albedo_color = colors[clampi(key,0,colors.size()-1)]
	flat_materials[key] = mat_ref
	return mat_ref

func set_scene_flat(enabled: bool) -> void:
	if scene_flat == enabled:
		return
	scene_flat = enabled
	if enabled:
		for item in find_children("*","GeometryInstance3D",true,false):
			var node := item as GeometryInstance3D
			if node == null:
				continue
			var previous := node.material_override
			flat_saved[node] = previous
			var key := 11
			if previous is ShaderMaterial:
				var value: Variant = (previous as ShaderMaterial).get_shader_parameter("kind")
				if value != null:
					key = int(value)
			node.material_override = _flat_material(key)
		scene_environment.background_mode = Environment.BG_COLOR
		scene_environment.background_color = Color(.47,.53,.64)
		scene_environment.fog_enabled = false
	else:
		for item in flat_saved:
			var node := item as GeometryInstance3D
			if is_instance_valid(node):
				node.material_override = flat_saved[item] as Material
		flat_saved.clear()
		scene_environment.background_mode = Environment.BG_SKY
		scene_environment.fog_enabled = true

# Van Gogh test style: Painted world, stroke-painted swirling sky.
func set_van_gogh(enabled: bool) -> void:
	van_gogh = enabled
	if is_instance_valid(scene_environment) and scene_environment.sky != null:
		scene_environment.sky.sky_material = van_gogh_sky if enabled else sky_material
	for key in classic_materials:
		(classic_materials[key] as ShaderMaterial).set_shader_parameter("van_gogh", enabled)
