extends RefCounted

# Low-poly connected mountain ranges; geometry is real 3D and parallax works
# while walking. All scenic meshes are outside the playable collision boundary.
const SEGMENTS := 128

static func point(a: float, r: float, h: float) -> Vector3:
	return Vector3(cos(a)*r, h, sin(a)*r)

static func ridge_height(a: float, layer: int) -> float:
	var phase := float(layer)*1.91
	var big := pow(absf(sin(a*3.0+phase)), 2.2)
	var teeth := absf(sin(a*9.0+phase*.7)) * .72 + absf(sin(a*17.0+1.3+phase))*.28
	return (12.0 + big*17.0 + teeth*9.0) if layer == 0 else (29.0 + big*34.0 + teeth*19.0)

static func add_face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
	var normal := (b-a).cross(c-a).normalized()
	if normal.y < 0.0:
		normal = -normal
	var light := clampf(.83 + normal.dot(Vector3(-.52,.70,.48))*.30, .58, 1.20)
	for vertex in [a,b,c]:
		var p: Vector3 = vertex
		st.set_color(Color(tint.r*light,tint.g*light,tint.b*light))
		st.set_uv(Vector2(p.x*.092+p.z*.063,p.y*.10))
		st.add_vertex(p)

static func ridge(parent: Node3D, material: Material, layer: int) -> Array:
	var base: Array[Vector3] = []
	var shoulder: Array[Vector3] = []
	var crest: Array[Vector3] = []
	var back: Array[Vector3] = []
	var r0 := 105.0 if layer == 0 else 158.0
	var r1 := 122.0 if layer == 0 else 187.0
	var r2 := 147.0 if layer == 0 else 218.0
	var r3 := 170.0 if layer == 0 else 248.0
	for i in range(SEGMENTS):
		var a := TAU*float(i)/float(SEGMENTS)
		var h := ridge_height(a, layer)
		var wiggle := sin(a*7.0+float(layer))*4.0+sin(a*13.0)*2.5
		base.append(point(a,r0+wiggle,-3.0))
		shoulder.append(point(a,r1+wiggle,h*(.45+.13*sin(a*11.0))))
		crest.append(point(a,r2+wiggle*1.6,h))
		back.append(point(a,r3+wiggle, -4.0))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(SEGMENTS):
		var j := (i+1)%SEGMENTS
		var variation := .90+.09*sin(float(i)*2.1+float(layer))
		var near_tint := Color(.64,.83,.77)*variation if layer == 0 else Color(.82,.85,1.0)*variation
		var summit_tint := Color(.84,.92,.90)*variation if layer == 0 else Color(.98,.94,1.0)*variation
		add_face(st,base[i],base[j],shoulder[i],near_tint)
		add_face(st,base[j],shoulder[j],shoulder[i],near_tint)
		add_face(st,shoulder[i],shoulder[j],crest[i],summit_tint)
		add_face(st,shoulder[j],crest[j],crest[i],summit_tint)
		add_face(st,crest[i],crest[j],back[i],summit_tint)
		add_face(st,crest[j],back[j],back[i],summit_tint)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "Wooded foothills" if layer == 0 else "Distant mountain range"
	mi.mesh = st.commit()
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return [base,shoulder,crest]

static func populate(parent: Node3D, mountain_mat: Material, leaf_mat: Material, pine: Mesh) -> void:
	ridge(parent,mountain_mat,1)
	var rows := ridge(parent,mountain_mat,0)
	var low: Array = rows[0]
	var high: Array = rows[1]
	var prng := RandomNumberGenerator.new()
	prng.seed = 180052
	# Separate compass-sector batches for coarse culling. No additional physics.
	for sector in range(8):
		var transforms: Array[Transform3D] = []
		var colors: Array[Color] = []
		for n in range(52):
			var i := sector*16+prng.randi_range(0,15)
			var j := (i+1)%SEGMENTS
			var a: Vector3 = low[i]
			var b: Vector3 = low[j]
			var c: Vector3 = high[i]
			var u := prng.randf_range(.03,.93)
			var w := prng.randf_range(.14,.86)
			if u+w > 1.0:
				u = 1.0-u
				w = 1.0-w
			var p := a+(b-a)*u+(c-a)*w
			var h := prng.randf_range(4.1,8.7)
			var r := h*prng.randf_range(.17,.25)
			var angle := prng.randf()*TAU
			# Two simple opaque tiers read as a distant evergreen, not a billboard.
			var bottom := Basis(Vector3.UP,angle).scaled(Vector3(r,h*.70,r))
			var top := Basis(Vector3.UP,angle+.35).scaled(Vector3(r*.65,h*.58,r*.65))
			transforms.append(Transform3D(bottom,p+Vector3(0,h*.35,0)))
			transforms.append(Transform3D(top,p+Vector3(0,h*.70,0)))
			var color := Color(.67,.82,.81).lerp(Color(.92,1.0,.92),prng.randf())
			colors.append(color)
			colors.append(color.lightened(.07))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = pine
		mm.instance_count = transforms.size()
		for k in range(transforms.size()):
			mm.set_instance_transform(k,transforms[k])
			mm.set_instance_color(k,colors[k])
		var trees := MultiMeshInstance3D.new()
		trees.multimesh = mm
		trees.material_override = leaf_mat
		trees.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(trees)
