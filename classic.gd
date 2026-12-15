extends RefCounted
# Port of Hollowmere HTML's seeded 64x64 texture atlas, not the v0.2 approximation.
const PALETTES = [
	["263b31","334c37","48603a","617844","819453","a4a668"],
	["615143","77634b","927b54","aa9162","c2aa7b"],
	["28343e","3b4951","53606a","6f777a","8d8e83"],
	["303e3a","46504a","5b6258","73776a","909180"],
	["242b27","403c30","5d5140","796346","9a7b4d"],
	["192d2b","28443a","3c5940","57734a","7e8c51"],
	["24392b","36533b","4b6b42","6d884e","92a85f"],
	["293638","4b4f49","776c50","a39766","c3ad79"],
	["352b2d","514044","6c5048","95674d","be855d"],
	["263b48","385963","527a7d","80a0a0","b2c1a8"],
	["333032","4d433b","6a5843","8e7352","b69a68"],
	["2d3941","475361","63717b","818d96","a7a9a4"],
	["2c3a2a","42543a","647344","829055","b1b179"]
]
const KINDS = ["grass","dirt","rock","stone","bark","leaf","leaf","stone","roof","water","bark","rock","grass"]
var seed_value: int = 762132

func random() -> float:
	seed_value = (seed_value * 1664525 + 1013904223) & 0xffffffff
	return float(seed_value) / 4294967296.0

func between(a: float, b: float) -> float:
	return lerpf(a, b, random())

static func noise_hash(x: float, y: float, offset: float = 4.3) -> float:
	var v := sin(x * 127.1 + y * 311.7 + offset) * 43758.5453
	return v - floorf(v)

static func value_noise(x: float, y: float, offset: float = 4.3) -> float:
	var i := floorf(x)
	var j := floorf(y)
	var u := x - i
	var v := y - j
	u = u*u*(3.0-2.0*u)
	v = v*v*(3.0-2.0*v)
	return lerpf(lerpf(noise_hash(i,j,offset),noise_hash(i+1,j,offset),u),lerpf(noise_hash(i,j+1,offset),noise_hash(i+1,j+1,offset),u),v)

func rect(img: Image, ox: int, oy: int, x: int, y: int, w: int, h: int, c: Color) -> void:
	if w > 0 and h > 0:
		img.fill_rect(Rect2i(ox+x, oy+y, w, h), c)

func make_atlas() -> ImageTexture:
	seed_value = 762132
	var img := Image.create(512, 512, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLACK)
	for id in range(PALETTES.size()):
		var p: Array[Color] = []
		for hex in PALETTES[id]:
			p.append(Color.html(str(hex)))
		var ox := (id % 8) * 64
		var oy := (id >> 3) * 64
		var kind: String = KINDS[id]
		rect(img,ox,oy,0,0,64,64,p[1])
		for k in range(390):
			var x := floori(random()*64.0)
			var y := floori(random()*64.0)
			var n := value_noise(x*.11,y*.11)
			var i := clampi(floori(n*4.0+between(-1.0,1.5)),0,p.size()-1)
			var w := floori(between(2,9))
			var h := floori(between(1,5))
			if kind == "bark":
				w = floori(between(1,4))
				h = floori(between(4,17))
			if kind == "leaf":
				w = floori(between(2,7))
				h = floori(between(1,5))
			rect(img,ox,oy,x,y,mini(64-x,w),mini(64-y,h),p[i])
		if kind == "stone":
			for y in range(0,64,8):
				var off := ((y >> 3) % 2)*8
				for x in range(-off,64,16):
					var a := maxi(0,x)
					var b := mini(64,x+16)
					rect(img,ox,oy,a,y,b-a,1,p[0])
					if x >= 0:
						rect(img,ox,oy,x,y,1,8,p[0])
					rect(img,ox,oy,a+1,y+1,maxi(0,b-a-2),1,p[3])
					if random() > .3:
						rect(img,ox,oy,a+2,y+3,maxi(0,b-a-5),2,p[2])
		if kind == "roof":
			for y in range(0,64,5):
				rect(img,ox,oy,0,y,64,1,p[0])
				for x in range((y%2)*4,64,9):
					# Original canvas draws beyond the tile edge here; subsequent tiles overwrite it.
					rect(img,ox,oy,x,y+1,1,4,p[1])
		if kind == "water":
			for k in range(95):
				var x := floori(random()*64.0)
				var y := floori(random()*64.0)
				rect(img,ox,oy,x,y,mini(64-x,floori(between(3,19))),1,p[floori(between(1,5))])
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# The HTML renderer used explicit cone facets and angular bough quads.
static func tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, shade: float) -> void:
	st.set_color(Color(shade,shade,shade))
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_color(Color(shade,shade,shade))
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_color(Color(shade,shade,shade))
	st.set_uv(uc)
	st.add_vertex(c)

static func quad(st: SurfaceTool, a: Vector3,b: Vector3,c: Vector3,d: Vector3, shade: float, vertical: float = 1.0) -> void:
	tri(st,a,b,c,Vector2.ZERO,Vector2(1,0),Vector2(1,vertical),shade)
	tri(st,a,c,d,Vector2.ZERO,Vector2(1,vertical),Vector2(0,vertical),shade)

static func cone(st: SurfaceTool, y: float, radius: float, height: float, sides: int, top: float, phase: float, shade: float = 1.0) -> void:
	for i in range(sides):
		var a := phase + float(i)*TAU/float(sides)
		var b := phase + float(i+1)*TAU/float(sides)
		var p := Vector3(cos(a)*radius,y,sin(a)*radius)
		var q := Vector3(cos(b)*radius,y,sin(b)*radius)
		var r := Vector3(cos(b)*top,y+height,sin(b)*top)
		var s := Vector3(cos(a)*top,y+height,sin(a)*top)
		var v := shade*(.80+.25*cos(a+.7))
		quad(st,p,q,r,s,v,height*1.5)
		tri(st,Vector3(0,y,0),q,p,Vector2(.5,.5),Vector2(1,0),Vector2.ZERO,v*.8)
		if top > 0.0:
			tri(st,Vector3(0,y+height,0),s,r,Vector2(.5,.5),Vector2.ZERO,Vector2(1,0),shade)

static func pine() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cone(st,-.39,1.0,.89,8,.05,.21)
	for j in range(4):
		var a := float(j)*TAU/4.0+.21
		var p := Vector3(cos(a)*1.14,-.50,sin(a)*1.14)
		var q := Vector3(cos(a+.5)*.78,-.22,sin(a+.5)*.78)
		var s := Vector3(cos(a-.5)*.78,-.17,sin(a-.5)*.78)
		var r := Vector3(cos(a)*.36,.13,sin(a)*.36)
		quad(st,p,q,r,s,.89+.05*j)
	st.generate_normals()
	return st.commit()

static func crown() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cone(st,-.76,.72,.54,6,1.0,.23,.78)
	cone(st,-.22,1.0,.80,6,.40,.23,1.02)
	cone(st,.58,.40,.35,6,.0,.23,1.12)
	st.generate_normals()
	return st.commit()

static func rock() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cone(st,-.55,1.0,.85,6,.8,.19)
	cone(st,.30,.8,.60,6,.22,.19,1.10)
	st.generate_normals()
	return st.commit()

static func tuft() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in range(3):
		var a := float(j)*TAU/3.0
		var d := Vector3(cos(a)*.30,0,sin(a)*.30)
		st.set_color(Color(.69,.69,.69))
		st.set_uv(Vector2.ZERO)
		st.add_vertex(-d)
		st.set_color(Color(.76,.76,.76))
		st.set_uv(Vector2(1,0))
		st.add_vertex(d)
		st.set_color(Color(1,1,1))
		st.set_uv(Vector2(.5,1))
		st.add_vertex(d*.55+Vector3(0,.76,0))
	st.generate_normals()
	return st.commit()

static func peak() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cone(st,0,1.0,.55,7,.48,.41,.83)
	cone(st,.55,.48,.45,7,.04,.41,1.04)
	st.generate_normals()
	return st.commit()

static func roof() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	cone(st,0,1.0,1.0,8,.025,.39,1.0)
	st.generate_normals()
	return st.commit()
