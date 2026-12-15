extends RefCounted
const Classic = preload("res://classic.gd")

# A shared illustrated palette, with blue-violet shadows and ochre light.
# The atlas contains actual painted surface colors, not a post-process.
const PALETTES = [
	["202e32","30443b","455b3c","677746","90954c","beb66d"],
	["34323b","55483c","786043","a28455","c8aa70","e2c58e"],
	["282b40","41455a","585d6c","797e80","a2a29a","c9c2a8"],
	["30313e","474957","66686b","898b7f","ada990","d3c5a3"],
	["24272d","373036","534036","76563e","a17a4c","c49c64"],
	["182b30","233e37","35533b","4c6741","70874b","a1a65c"],
	["243333","364d38","4d673d","6b8146","94a05a","c0bc72"],
	["34363f","4d5055","6c6d66","94907b","b8ab8e","d7c8a1"],
	["302b40","47394b","65474d","8d5d54","b67f60","d2a47d"],
	["233648","355467","4d7881","6c999a","a0bab0","d2d8b9"],
	["302a32","4d3c36","6d503c","977447","bc9761","dcc18c"],
	["31354c","4a4d66","656d80","818a99","a8acb0","d0cbbb"],
	["303d34","445940","687947","8f9654","b6ac65","d3c28b"]
]
# 128 px tile, 4x4 layout. Paint in material space once at startup.
static func make_atlas() -> ImageTexture:
	var atlas := Image.create(512, 512, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.BLACK)
	var noise := FastNoiseLite.new()
	noise.seed = 391170
	noise.frequency = 1.0
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	var rng := RandomNumberGenerator.new()
	for id in range(PALETTES.size()):
		rng.seed = 60143 + id * 637
		var pal: Array[Color] = []
		for hex in PALETTES[id]:
			pal.append(Color.html(str(hex)))
		var tile := Image.create(128, 128, false, Image.FORMAT_RGBA8)
		var bark := id == 4 or id == 10
		var masonry := id == 3 or id == 7
		var foliage := id == 5 or id == 6
		var water := id == 9
		for y in range(128):
			for x in range(128):
				# Interlocking color masses with a smaller dry-brush layer.
				var u := float(x)
				var v := float(y)
				var a := noise.get_noise_2d(u*.035 + id*31.0,v*.046)
				var b := noise.get_noise_2d(u*.10,v*.16+id*43.0)
				if bark:
					b = noise.get_noise_2d(u*.26+id*43.0,v*.035)
				elif water:
					b = noise.get_noise_2d(u*.035,v*.26)
				var c := noise.get_noise_2d(u*.31+v*.11,v*.39)
				var tone := clampf(2.65+a*2.6+b*1.65+c*.55,0.0,5.0)
				tile.set_pixel(x,y,pal[roundi(tone)])
		# Overlapping opaque strokes, guided by the color already beneath them.
		# Most marks stay in a neighboring palette step instead of random confetti.
		for k in range(1200):
			var x := rng.randi_range(0,127)
			var y := rng.randi_range(0,127)
			var center := tile.get_pixel(x,y)
			var best := 0
			var distance := 100.0
			for i in range(pal.size()):
				var e := Vector3(center.r-pal[i].r,center.g-pal[i].g,center.b-pal[i].b).length_squared()
				if e < distance:
					distance = e
					best = i
			var ink := pal[clampi(best+rng.randi_range(-1,1),0,5)]
			var w := rng.randi_range(3,13)
			var h := rng.randi_range(1,4)
			if bark:
				w = rng.randi_range(1,4)
				h = rng.randi_range(5,19)
			elif water:
				w = rng.randi_range(8,26)
				h = rng.randi_range(1,3)
			elif foliage:
				w = rng.randi_range(3,9)
				h = rng.randi_range(2,5)
			for yy in range(h):
				var inset := 1 if yy == 0 or yy == h-1 else 0
				var drift := (yy >> 1) if foliage else 0
				for xx in range(inset,w-inset):
					tile.set_pixel(posmod(x+xx+drift,128),posmod(y+yy,128),ink)
		if masonry:
			for y in range(0,128,16):
				var off := 16 if (y >> 4)%2 == 1 else 0
				for x in range(-off,128,32):
					var edge := rng.randi_range(-1,1)
					for xx in range(32):
						var px := posmod(x+xx,128)
						var py := posmod(y+edge+(1 if xx>22 else 0),128)
						tile.set_pixel(px,py,pal[0])
						if xx>1 and xx<30:
							tile.set_pixel(px,posmod(py+1,128),pal[4])
					for yy in range(1,16):
						tile.set_pixel(posmod(x,128),posmod(y+yy,128),pal[1])
		if id == 8:
			for y in range(0,128,8):
				for x in range(128):
					tile.set_pixel(x,y,pal[1])
					if x%16>1:
						tile.set_pixel(x,y+1,pal[4])
		atlas.blit_rect(tile,Rect2i(0,0,128,128),Vector2i((id%4)*128,(id>>2)*128))
	# Mip levels are optional: older modes explicitly sample level zero.
	atlas.generate_mipmaps()
	return ImageTexture.create_from_image(atlas)

# Opaque irregular lobes: branches are painted sculptural masses rather than
# round balls or perfectly symmetrical cones. Shared meshes remain instanced.
static func lobe(st: SurfaceTool, center: Vector3, scale: Vector3, phase: float, conifer: bool) -> void:
	var rings: Array = []
	var ys := [-.53,-.30,.03,.38,.58]
	var rs := [.49,1.0,.83,.48,.10] if conifer else [.38,.85,1.0,.77,.18]
	var count := 8
	for j in range(5):
		var row: Array[Vector3] = []
		for i in range(count):
			var a := float(i)*TAU/float(count)+phase
			var jag := 1.0+.19*sin(a*3.0+j*.8)+.11*cos(a*7.0-j)
			if conifer and j == 1:
				jag *= 1.22 if i%2 == 0 else .73
			var yy: float = ys[j]+.065*sin(a*4.0+j*1.3)
			row.append(center+Vector3(cos(a)*rs[j]*jag,yy,sin(a)*rs[j]*jag)*scale)
		rings.append(row)
	for j in range(4):
		for i in range(count):
			var k := (i+1)%count
			var a: Vector3 = rings[j][i]
			var b: Vector3 = rings[j][k]
			var c: Vector3 = rings[j+1][i]
			var d: Vector3 = rings[j+1][k]
			var shade: float = [.61,.78,.94,1.09][j]
			shade *= .91+.09*cos(float(i)*TAU/float(count)+phase)
			Classic.quad(st,a,b,d,c,shade,.5)
	for i in range(count):
		var k := (i+1)%count
		Classic.tri(st,center+Vector3(0,-.56*scale.y,0),rings[0][k],rings[0][i],Vector2.ZERO,Vector2(1,0),Vector2(1,1),.61)
		Classic.tri(st,center+Vector3(0,.60*scale.y,0),rings[4][i],rings[4][k],Vector2.ZERO,Vector2(1,0),Vector2(1,1),1.06)

static func foliage(conifer: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Central mass with protruding asymmetrical boughs.
	lobe(st,Vector3.ZERO,Vector3(.74,1.0,.76),.27,conifer)
	for i in range(3):
		var a := float(i)*TAU/3.0+.3
		var radial := .48 if conifer else .46
		var p := Vector3(cos(a)*radial,-.16+sin(a*2.0)*.13,sin(a)*radial)
		var s := Vector3(.62,.63,.59) if conifer else Vector3(.65,.74,.64)
		lobe(st,p,s,a,conifer)
	st.generate_normals()
	return st.commit()

# Dappled shadows are baked from real trunk positions, not dynamic shadow maps.
static func canopy_map(trees: Array[Vector3]) -> ImageTexture:
	var img := Image.create(256,256,false,Image.FORMAT_RGBA8)
	img.fill(Color(1.0,0,0))
	for tree in trees:
		var center := Vector2(tree.x+tree.y*.24,tree.z+tree.y*.19)
		var radius := tree.y*.38+1.1
		var p := (center+Vector2(100,100))*1.28
		var rr := radius*1.28
		for y in range(maxi(0,floori(p.y-rr)),mini(256,ceili(p.y+rr)+1)):
			for x in range(maxi(0,floori(p.x-rr)),mini(256,ceili(p.x+rr)+1)):
				var q := (Vector2(x,y)-p)/rr
				var r := q.length()+.08*sin(q.x*13.0+q.y*8.0)+.05*cos(q.y*17.0)
				var value := .57 if r<.58 else (.73 if r<.81 else (.88 if r<1.0 else 1.0))
				if value<img.get_pixel(x,y).r:
					img.set_pixel(x,y,Color(value,0,0))
	return ImageTexture.create_from_image(img)
