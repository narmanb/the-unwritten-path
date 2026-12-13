extends Node3D

const SURFACE = preload("res://surface.gdshader")
const SKY = preload("res://sky.gdshader")
const WATER = preload("res://water.gdshader")
var noise := FastNoiseLite.new()
var rng := RandomNumberGenerator.new()
var terrain_mat: ShaderMaterial
var leaf_mat: ShaderMaterial
var trunk_mat: ShaderMaterial
var stone_mat: ShaderMaterial
var wood_mat: ShaderMaterial
var grass_mat: ShaderMaterial

func ground_height(x: float, z: float) -> float:
	var hills := 4.1 + noise.get_noise_2d(x, z) * 5.0 + noise.get_noise_2d(x * 2.8, z * 2.8) * 0.9
	var river := absf(x - river_x(z))
	var lake := Vector2(x + 27, z + 41).length()
	hills = lerpf(-0.95, hills, smoothstep(3.3, 9.0, river))
	hills = lerpf(-1.15, hills, smoothstep(17.0, 24.0, lake))
	var castle_dist := maxf(absf(x - 22.0) / 17.0, absf(z + 59.0) / 18.0)
	hills = lerpf(3.8, hills, smoothstep(0.85, 1.3, castle_dist))
	var path_dist := absf(x - path_x(z))
	if path_dist < 4.0 and river > 10.0 and lake > 25.0:
		hills = lerpf(3.8, hills, smoothstep(1.4, 4.0, path_dist))
	var edge := maxf(absf(x), absf(z))
	hills += smoothstep(75.0, 103.0, edge) * (8.0 + 14.0 * absf(noise.get_noise_2d(x * 0.8 + 120, z * 0.8)))
	return hills

func river_x(z: float) -> float:
	return -15.0 + sin(z * 0.045) * 9.0

func path_x(z: float) -> float:
	return 17.0 + sin(z * 0.052) * 6.0

func _ready() -> void:
	noise.seed = 43681
	noise.frequency = 0.022
	noise.fractal_octaves = 3
	rng.seed = 92715
	terrain_mat = mat(0, Color.WHITE)
	leaf_mat = mat(1, Color.WHITE)
	trunk_mat = mat(2, Color.WHITE)
	stone_mat = mat(3, Color(0.47, 0.49, 0.45))
	wood_mat = mat(2, Color(0.46, 0.30, 0.17))
	grass_mat = mat(1, Color.WHITE)
	_environment()
	_terrain()
	_water()
	_woods()
	_castle()

func mat(mode: int, tint: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SURFACE
	m.set_shader_parameter("kind", mode)
	m.set_shader_parameter("tint", tint)
	return m

func _environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var sm := ShaderMaterial.new()
	sm.shader = SKY
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.68, 0.76)
	env.ambient_light_energy = 0.67
	env.reflected_light_source = Environment.REFLECTED_SOURCE_DISABLED
	env.fog_enabled = true
	env.fog_light_color = Color(0.50, 0.56, 0.54)
	env.fog_density = 0.009
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-34, -35, 0)
	sun.light_color = Color(1.0, 0.83, 0.61)
	sun.light_energy = 0.9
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

func _batch(mesh: Mesh, material: Material, transforms: Array, colors: Array, shadow: bool = false) -> void:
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

func tf(pos: Vector3, scale: Vector3, angle: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, angle).scaled(scale), pos)

func _woods() -> void:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.57
	trunk.bottom_radius = 1.0
	trunk.height = 1.0
	trunk.radial_segments = 6
	trunk.rings = 0
	var crown := SphereMesh.new()
	crown.radial_segments = 8
	crown.rings = 4
	crown.radius = 1.0
	crown.height = 2.0
	var pine := CylinderMesh.new()
	pine.top_radius = 0.04
	pine.bottom_radius = 1
	pine.height = 1
	pine.radial_segments = 7
	pine.rings = 1
	var stone := SphereMesh.new()
	stone.radial_segments = 7
	stone.rings = 3
	stone.radius = 1
	stone.height = 2
	var blade := QuadMesh.new()
	blade.size = Vector2(1, 1)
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
				var y := ground_height(x, z)
				if y < 1.1 or absf(x - path_x(z)) < 3.5 or (absf(x - 22.0) < 20 and absf(z + 59.0) < 20):
					continue
				var h := rng.randf_range(4.5, 9.5)
				var r := h * rng.randf_range(0.045, 0.067)
				var base := Color(0.36, 0.26, 0.17).lerp(Color(0.56, 0.43, 0.29), rng.randf())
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
				if rng.randf() < 0.48:
					for j in range(4):
						var f := float(j)
						var width := h * (0.29 - f * 0.048)
						pt.append(tf(Vector3(x, y + h * (0.45 + f * 0.18), z), Vector3(width, h * 0.43, width), rng.randf() * TAU))
						pc.append(Color(0.17, 0.29, 0.22).lerp(Color(0.36, 0.47, 0.28), f / 4.0 + rng.randf() * 0.12))
				else:
					for j in range(5):
						var a := float(j) * TAU / 5.0
						var spread := h * 0.13
						var size := h * rng.randf_range(0.17, 0.25)
						ct.append(tf(Vector3(x + cos(a) * spread, y + h * rng.randf_range(0.76, 0.98), z + sin(a) * spread), Vector3(size, size * 0.75, size), a))
						cc.append(Color(0.24, 0.34, 0.17).lerp(Color(0.52, 0.59, 0.26), rng.randf() * 0.65))
			for i in range(60):
				var x := -90.0 + cx * 30.0 + rng.randf_range(0, 30)
				var z := -90.0 + cz * 30.0 + rng.randf_range(0, 30)
				var y := ground_height(x, z)
				if y < 0.8 or absf(x - path_x(z)) < 2.0 or (absf(x - 22.0) < 18 and absf(z + 59.0) < 18):
					continue
				if i < 7:
					var s := rng.randf_range(0.4, 1.9)
					rt.append(tf(Vector3(x, y + s * 0.2, z), Vector3(s, s * 0.55, s * 0.8), rng.randf() * TAU))
					rc.append(Color(0.38, 0.42, 0.37).lerp(Color(0.62, 0.59, 0.48), rng.randf()))
				else:
					var s := rng.randf_range(0.4, 1.2)
					gt.append(tf(Vector3(x, y + s * 0.25, z), Vector3(s * 0.6, s * 0.5, s * 0.6), rng.randf() * TAU))
					gc.append(Color(0.28, 0.40, 0.18).lerp(Color(0.55, 0.56, 0.25), rng.randf()))
			_batch(trunk, trunk_mat, tt, tc)
			_batch(crown, leaf_mat, ct, cc)
			_batch(pine, leaf_mat, pt, pc)
			_batch(stone, leaf_mat, rt, rc)
			_batch(crown, grass_mat, gt, gc)

func _box(pos: Vector3, size: Vector3, material: Material, solid: bool = true) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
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
	var base := 3.8
	_box(Vector3(x, base - 0.08, z), Vector3(27, 0.4, 28), stone_mat)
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
