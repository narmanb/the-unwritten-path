extends RefCounted

# Recreates the small, overlapping brush marks of the original HTML renderer.
static func make_tiles() -> Dictionary:
	return {
		"grass_tex": tile(["263b31", "334c37", "48603a", "617844", "819453", "a4a668"], 0, 732),
		"dirt_tex": tile(["615143", "77634b", "927b54", "aa9162", "c2aa7b"], 0, 731),
		"rock_tex": tile(["28343e", "3b4951", "53606a", "6f777a", "8d8e83"], 0, 730),
		"stone_tex": tile(["303e3a", "46504a", "5b6258", "73776a", "909180"], 2, 729),
		"bark_tex": tile(["242b27", "403c30", "5d5140", "796346", "9a7b4d"], 1, 728),
		"leaf_tex": tile(["192d2b", "28443a", "3c5940", "57734a", "7e8c51"], 3, 727),
		"paving_tex": tile(["343c39", "51584f", "71766a", "8b8e7e", "a29f88"], 2, 726)
	}

static func brush(img: Image, x: int, y: int, w: int, h: int, color: Color) -> void:
	# Wrap strokes at the boundary so the texture has no tile-edge seams.
	for py in range(y, y + h):
		for px in range(x, x + w):
			img.set_pixel(posmod(px, 64), posmod(py, 64), color)

static func tile(hexes: Array, kind: int, seed_value: int) -> ImageTexture:
	var palette: Array[Color] = []
	for hex in hexes:
		palette.append(Color.html(str(hex)))
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(palette[1])
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for k in range(520):
		var x := rng.randi_range(0, 63)
		var y := rng.randi_range(0, 63)
		var wave := 0.50 + 0.17 * sin(TAU * x / 64.0 + cos(TAU * y / 64.0)) + 0.15 * cos(TAU * y * 2.0 / 64.0 + sin(TAU * x / 64.0))
		var i := clampi(floori(wave * float(palette.size() - 1) + rng.randf_range(-1.2, 1.8)), 0, palette.size() - 1)
		var w := rng.randi_range(2, 9)
		var h := rng.randi_range(1, 4)
		if kind == 1:
			w = rng.randi_range(1, 3)
			h = rng.randi_range(4, 17)
		elif kind == 3:
			w = rng.randi_range(2, 7)
			h = rng.randi_range(1, 4)
		brush(img, x, y, w, h, palette[i])
	if kind == 2:
		for y in range(0, 64, 8):
			var offset := 8 if (y >> 3) % 2 == 1 else 0
			for x in range(-offset, 64, 16):
				brush(img, x, y, 16, 1, palette[0])
				brush(img, x, y, 1, 8, palette[0])
				brush(img, x + 1, y + 1, 14, 1, palette[3])
				if rng.randf() > 0.25:
					brush(img, x + 2, y + 3, rng.randi_range(5, 10), 2, palette[2])
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func make_sky(painterly: bool = false) -> ImageTexture:
	# Bake clouds on the sphere, not in a screen-space projection.
	# The longitude wraps naturally and no shader hash or projected division is used.
	var img := Image.create(768, 384, false, Image.FORMAT_RGB8)
	var n := FastNoiseLite.new()
	n.seed = 62451
	n.frequency = 1.0
	n.fractal_type = FastNoiseLite.FRACTAL_NONE
	var horizon := Color.html("a3a49a")
	var zenith := Color.html("344f70")
	if painterly:
		horizon = Color.html("c0b9a7")
		zenith = Color.html("4c5b78")
	var cloud_colors: Array[Color] = [Color.html("586276"), Color.html("7e8590"), Color.html("a4a6a5"), Color.html("c8c3b1"), Color.html("e4d7b9")]
	if painterly:
		cloud_colors = [Color.html("5a586e"),Color.html("777689"),Color.html("a29da1"),Color.html("d0c3ad"),Color.html("e9d8b4")]
	for y in range(384):
		var lat := PI * (0.5 - (float(y) + 0.5) / 384.0)
		var h := sin(lat)
		var r := cos(lat)
		var base := horizon.lerp(zenith, clampf(h * 1.45, 0.0, 1.0))
		for x in range(768):
			var lon := TAU * (float(x) + 0.5) / 768.0
			var d := Vector3(cos(lon) * r, h, sin(lon) * r)
			var c := base
			if h > -0.06:
				var q := Vector3(d.x * 4.2, h * 7.0, d.z * 4.2)
				var f := 0.50 + n.get_noise_3d(q.x, q.y, q.z) * 0.52 + n.get_noise_3d(q.x * 2.1 + 8.0, q.y * 2.1 + 3.0, q.z * 2.1 + 7.0) * 0.23 + n.get_noise_3d(q.x * 4.3, q.y * 4.3, q.z * 4.3) * 0.11
				var mask := smoothstep(0.42, 0.49, f) * smoothstep(-0.06, 0.19, h)
				var band := clampi(floori((f - 0.41) * 17.0), 0, 4)
				if painterly:
					# Broken, contiguous paint banks instead of soft noise clouds.
					var brush := n.get_noise_3d(q.x*9.0+q.y*2.0,q.y*18.0,q.z*9.0)
					f += brush*.035
					mask = floorf(smoothstep(.39,.49,f)*5.0)/5.0*smoothstep(-.06,.12,h)
					band = clampi(floori((f-.385)*18.0),0,4)
				c = c.lerp(cloud_colors[band], mask * 0.94)
			if h < -0.06:
				c = horizon.lerp(Color.html("65736d"), clampf(-h * 1.4, 0.0, 1.0))
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)
