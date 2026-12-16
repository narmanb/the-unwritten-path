extends SceneTree
# Astra investigation capture harness (diagnostic only, never shipped as a mode).
# Loads the real main scene, freezes player physics and drives the camera along
# a scripted, repeatable path, saving the raw low-resolution 3D viewport.
#
# godot --path . --rendering-driver opengl3 --resolution 2340x1080 \
#   --script res://tools/astra_capture.gd -- out=/tmp/x path=trail frames=60 \
#   style=0 art=6 diag=0 height=180 step=0.068 yaw=0 pitch=-0.08 z0=50 x0=21
#
# Paths: trail = straight walk toward -z on the real terrain; lab = the same
# walk on an infinite-looking flat plane far below the world that uses the
# real painterly terrain material. Tilt (degrees) rotates the lab plane about
# the x axis, giving a slope that faces (+) or leans away from (-) the camera.

var args := {}
var main: Node
var frame := 0
var lab: MeshInstance3D

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_setup.call_deferred()

func arg(key: String, fallback: String) -> String:
	return str(args.get(key, fallback))

func _setup() -> void:
	main.set_physics_process(false)
	main.set_process_input(false)
	main.set_process_unhandled_input(false)
	if main.music:
		main.music.stop()
	main.quality_index = main.heights.find(int(arg("height", "180")))
	main._resize()
	main.style_mode = int(arg("style", "0"))
	main.effect_mode = int(arg("art", "6"))
	main.sampling_mode = int(arg("sampling", "0"))
	main._apply_style()
	main._apply_effect()
	var diag := int(arg("diag", "0"))
	var gm := int(arg("gm", "0"))
	for m in main.world._active_solid_materials():
		m.set_shader_parameter("astra_diag", diag)
		m.set_shader_parameter("grain_motion", gm)
	if arg("path", "trail") == "lab":
		lab = MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(900, 900)
		lab.mesh = plane
		var mat := ShaderMaterial.new()
		mat.shader = main.world.PAINTER_SHADER
		mat.set_shader_parameter("atlas", main.world.painted_atlas)
		mat.set_shader_parameter("smooth_atlas", main.world.painted_atlas)
		mat.set_shader_parameter("canopy", main.world.canopy_tex)
		mat.set_shader_parameter("kind", 0)
		mat.set_shader_parameter("motion_paint", main.world._active_solid_materials()[0].get_shader_parameter("motion_paint"))
		mat.set_shader_parameter("near_detail", main.world._active_solid_materials()[0].get_shader_parameter("near_detail"))
		mat.set_shader_parameter("astra_diag", diag)
		mat.set_shader_parameter("grain_motion", gm)
		lab.material_override = mat
		lab.position = Vector3(600, -300, 600)
		lab.rotation.x = deg_to_rad(float(arg("tilt", "0")))
		main.world.add_child(lab)
	if float(arg("smooth", "0")) > 0.0:
		_smooth_terrain(float(arg("smooth", "0")))
	DirAccess.make_dir_recursive_absolute(arg("out", "/tmp/astra"))
	print("ASTRA capture viewport ", main.view.size, " style ", main.style_mode, " art ", main.effect_mode, " diag ", diag)

# Diagnostic: rebuild the terrain with a C1 Catmull-Rom surface through the
# exact two-metre mesh vertices inside a patch around the trail. Same shape and
# vertex heights, but no facet creases. Cracks at the patch border are ignored.
func _grid(ix: int, iz: int) -> float:
	return main.world.ground_height(-100.0 + 2.0 * clampi(ix, 0, 100), -100.0 + 2.0 * clampi(iz, 0, 100))

func _cr(p0: float, p1: float, p2: float, p3: float, t: float) -> float:
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t)

func smooth_height(x: float, z: float) -> float:
	var gx := (x + 100.0) / 2.0
	var gz := (z + 100.0) / 2.0
	var ix := floori(gx)
	var iz := floori(gz)
	var tx := gx - ix
	var tz := gz - iz
	var cols: Array[float] = []
	for k in range(-1, 3):
		cols.append(_cr(_grid(ix - 1, iz + k), _grid(ix, iz + k), _grid(ix + 1, iz + k), _grid(ix + 2, iz + k), tx))
	return _cr(cols[0], cols[1], cols[2], cols[3], tz)

func _smooth_terrain(cell: float) -> void:
	var terrain: MeshInstance3D = null
	for entry in main.world.swaps:
		if int(entry.get("kind", -1)) == 0 and entry["node"] is MeshInstance3D:
			terrain = entry["node"]
	var x_lo := float(arg("sx0", "-6")); var x_hi := float(arg("sx1", "50"))
	var z_lo := float(arg("sz0", "-30")); var z_hi := float(arg("sz1", "70"))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in range(100):
		for ix in range(100):
			var x := -100.0 + ix * 2.0
			var z := -100.0 + iz * 2.0
			if x >= x_lo and x + 2.0 <= x_hi and z >= z_lo and z + 2.0 <= z_hi:
				continue
			var a := Vector3(x, main.world.ground_height(x, z), z)
			var b := Vector3(x + 2, main.world.ground_height(x + 2, z), z)
			var c := Vector3(x, main.world.ground_height(x, z + 2), z + 2)
			var d := Vector3(x + 2, main.world.ground_height(x + 2, z + 2), z + 2)
			for v in [a, b, c, b, d, c]:
				st.add_vertex(v)
	var nx := roundi((x_hi - x_lo) / cell)
	var nz := roundi((z_hi - z_lo) / cell)
	for iz in range(nz):
		for ix in range(nx):
			var x := x_lo + ix * cell
			var z := z_lo + iz * cell
			var a := Vector3(x, smooth_height(x, z), z)
			var b := Vector3(x + cell, smooth_height(x + cell, z), z)
			var c := Vector3(x, smooth_height(x, z + cell), z + cell)
			var d := Vector3(x + cell, smooth_height(x + cell, z + cell), z + cell)
			for v in [a, b, c, b, d, c]:
				st.add_vertex(v)
	st.index()
	st.generate_normals()
	terrain.mesh = st.commit()
	print("ASTRA smooth terrain patch cell ", cell)

func _pose(i: int) -> void:
	var step := float(arg("step", "0.068"))
	var yaw := deg_to_rad(float(arg("yaw", "0")))
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var pitch := float(arg("pitch", "-0.08"))
	if arg("path", "trail") == "lab":
		var start := Vector3(600, -300, 600)
		var p := start + fwd * step * i
		# Height above a possibly tilted plane through the plane's centre.
		var n := lab.global_transform.basis.y.normalized()
		var h := start.y - (n.x * (p.x - start.x) + n.z * (p.z - start.z)) / n.y
		main.player.global_position = Vector3(p.x, h, p.z)
	else:
		var x0 := float(arg("x0", "21"))
		var z0 := float(arg("z0", "50"))
		var p := Vector3(x0, 0, z0) + fwd * step * i
		main.player.global_position = Vector3(p.x, main.world.mesh_height(p.x, p.z), p.z)
	main.player.rotation.y = yaw
	main.camera.rotation.x = pitch
	main.world.update_painted_lod(main.player.global_position)

func _process(_delta: float) -> bool:
	if main == null or not main.is_node_ready():
		return false
	var warm := 8
	var total := int(arg("frames", "60"))
	if frame < warm:
		_pose(0)
	else:
		var i := frame - warm
		if i > 0:
			var img: Image = (main.screen.texture if arg("src", "view") == "screen" else main.view.get_texture()).get_image()
			img.save_png("%s/f%03d.png" % [arg("out", "/tmp/astra"), i - 1])
		if i >= total:
			print("ASTRA capture done ", total)
			quit()
			return true
		_pose(i)
	frame += 1
	return false
