# file: render/terrain_mesh.gd
extends RefCounted
const Woods2 := preload("res://world/woods2.gd")
const CHUNK_SIZE := 64.0
const Shape2 := preload("res://world/shape2.gd")
const Region := preload("res://world/region.gd")
const SUBDIVS := [16, 8, 4]
const SKIRT_DEPTH_M := 6.0
const NOISE_TEX_SIZE := 256
const TerrainShader := preload("res://render/shaders/terrain.gdshader")
const PHOTO_NAMES := ["ground_grass", "ground_soil", "ground_leaflitter", "ground_sand", "ground_mud", "ground_gravel", "rock_cliff"]
const PHOTO_SUFFIXES := ["_albedo", "_normal", "_hra"]
static var _shared_cache: Dictionary = {}
static var _photo_textures: Dictionary = {}
static var _photo_enabled: bool = false
static var _tracked_materials: Array = []
static func subdivs_for_lod(lod: int) -> int:
	return int(SUBDIVS[clampi(lod, 0, 2)])
static func sample_grid_bilinear(field: PackedFloat32Array, grid_size: int, cell_size: float, world_xz: Vector2) -> float:
	if field.is_empty() or grid_size < 1 or not is_finite(cell_size) or cell_size <= 0.0:
		return 0.0
	var gx: float = clampf((world_xz.x + 1024.0) / cell_size, 0.0, float(grid_size - 1))
	var gz: float = clampf((world_xz.y + 1024.0) / cell_size, 0.0, float(grid_size - 1))
	var x0: int = clampi(floori(gx), 0, grid_size - 1)
	var z0: int = clampi(floori(gz), 0, grid_size - 1)
	var x1: int = clampi(x0 + 1, 0, grid_size - 1)
	var z1: int = clampi(z0 + 1, 0, grid_size - 1)
	var fx: float = clampf(gx - float(x0), 0.0, 1.0)
	var fz: float = clampf(gz - float(z0), 0.0, 1.0)
	var a: float = lerpf(float(field[z0 * grid_size + x0]), float(field[z0 * grid_size + x1]), fx)
	var b: float = lerpf(float(field[z1 * grid_size + x0]), float(field[z1 * grid_size + x1]), fx)
	return lerpf(a, b, fz)
## 그림에 쓰는 군계. 칸(16m)을 그대로 읽으면 경계가 직각 계단이 되므로, 둘레 아홉 칸을 부드럽게(2차 B-스플라인) 섞어 몫이
## 가장 큰 군계를 고르고 흔든다. 곧은 경계의 평균 자리는 칸 경계 그대로이고 계단은 비스듬한 굽은 선이 된다. 놀이의 군계 값은 그대로다
static func rounded_bid(at: Vector2, ids: PackedByteArray, n: int, cell_size: float, warp: Vector2 = Vector2.ZERO) -> int:
	var cx: int = floori((at.x + 1024.0) / cell_size)
	var cz: int = floori((at.y + 1024.0) / cell_size)
	var first: int = int(ids[clampi(cz, 0, n - 1) * n + clampi(cx, 0, n - 1)])
	var same := true
	for k: int in 25:
		if int(ids[clampi(cz + k / 5 - 2, 0, n - 1) * n + clampi(cx + k % 5 - 2, 0, n - 1)]) != first:
			same = false
			break
	if same:
		return first
	var jx: float = (_value_noise(at.x, at.y, 26.0, 41.3) - 0.5) * 11.0 + (_value_noise(at.x, at.y, 11.0, 67.1) - 0.5) * 5.0
	var jz: float = (_value_noise(at.x, at.y, 26.0, 53.9) - 0.5) * 11.0 + (_value_noise(at.x, at.y, 11.0, 71.7) - 0.5) * 5.0
	var gx: float = (at.x + clampf(warp.x + jx, -6.0, 6.0) + 1024.0) / cell_size - 0.5
	var gz: float = (at.y + clampf(warp.y + jz, -6.0, 6.0) + 1024.0) / cell_size - 0.5
	var x0: int = roundi(gx)
	var z0: int = roundi(gz)
	var dx: float = gx - float(x0)
	var dz: float = gz - float(z0)
	var wx: Array[float] = [0.5 * (0.5 - dx) * (0.5 - dx), 0.75 - dx * dx, 0.5 * (0.5 + dx) * (0.5 + dx)]
	var wz: Array[float] = [0.5 * (0.5 - dz) * (0.5 - dz), 0.75 - dz * dz, 0.5 * (0.5 + dz) * (0.5 + dz)]
	var share: Dictionary = {}
	var best: int = first
	var most: float = -1.0
	for k: int in 9:
		var id: int = int(ids[clampi(z0 + k / 3 - 1, 0, n - 1) * n + clampi(x0 + k % 3 - 1, 0, n - 1)])
		var part: float = float(share.get(id, 0.0)) + wx[k % 3] * wz[k / 3]
		share[id] = part
		if part > most:
			most = part
			best = id
	return best
static func ground_color(world: Vector2, slope: float, moist: float, h: float, id: int) -> Color:
	var mix: Dictionary = ground_mix(world, slope, moist, id)
	if not bool(mix.get("ok", false)):
		return compute_weights(h, slope, clampf(moist, 0.0, 1.0), id)
	var grass: float = float(mix["grass"]) + (float(mix["dry"]) if id == 3 else 0.0)
	var sand: float = float(mix["sand"]) + (0.0 if id == 3 else float(mix["dry"]))
	return Color(clampf(grass, 0.0, 1.0), clampf(float(mix["dirt"]), 0.0, 1.0), clampf(sand, 0.0, 1.0), clampf(float(mix["rock"]), 0.0, 1.0))

## 모래톱(군계 0)과 뭍이 함께 있는 둘레에서 (모래 몫, 뭍 군계). 모래 몫은 칸 몫에 높이와 잡음을 더해 정한다. 아니면 y = -1
static func shore_mix(at: Vector2, h: float, ids: PackedByteArray, n: int, cell_size: float) -> Vector2:
	var gx: float = (at.x + 1024.0) / cell_size - 0.5
	var gz: float = (at.y + 1024.0) / cell_size - 0.5
	var x0: int = roundi(gx)
	var z0: int = roundi(gz)
	var dx: float = gx - float(x0)
	var dz: float = gz - float(z0)
	var wx: Array[float] = [0.5 * (0.5 - dx) * (0.5 - dx), 0.75 - dx * dx, 0.5 * (0.5 + dx) * (0.5 + dx)]
	var wz: Array[float] = [0.5 * (0.5 - dz) * (0.5 - dz), 0.75 - dz * dz, 0.5 * (0.5 + dz) * (0.5 + dz)]
	var sand := 0.0
	var land := -1
	var most := 0.0
	for k: int in 9:
		var id: int = int(ids[clampi(z0 + k / 3 - 1, 0, n - 1) * n + clampi(x0 + k % 3 - 1, 0, n - 1)])
		var part: float = wx[k % 3] * wz[k / 3]
		if id == 0 or id == 255:
			sand += part
		elif part > most:
			most = part
			land = id
	if land < 0 or sand <= 0.0:
		return Vector2(0.0, -1.0)
	var wave: float = (_value_noise(at.x, at.y, 19.0, 83.9) - 0.5) * 0.7 + (_value_noise(at.x, at.y, 7.0, 97.3) - 0.5) * 0.25
	var score: float = sand - (h - 0.65) * 0.7 + wave
	return Vector2(smoothstep(0.38, 0.62, score), float(land))

## 낙엽 흙의 몫(0~1). 숲 칸인지 아닌지를 그대로 쓰면 풀밭에 네모가 박힌다: 칸 사이를 부드럽게 재고
## 자리를 굽혀 숲 안쪽으로 들일수록 짙어지게 한다. 숲 칸 둘레의 풀밭에는 거의 남지 않는다
static func forest_share(at: Vector2, ids: PackedByteArray, n: int, cell_size: float, edge := PackedByteArray()) -> float:
	var bent := at + Vector2(_value_noise(at.x, at.y, 23.0, 91.7) - 0.5, _value_noise(at.x, at.y, 23.0, 17.3) - 0.5) * 10.0
	var gx: float = (bent.x + 1024.0) / cell_size - 0.5
	var gz: float = (bent.y + 1024.0) / cell_size - 0.5
	var x0: int = floori(gx)
	var z0: int = floori(gz)
	var here := func(x: int, z: int) -> float:
		var id: int = clampi(z, 0, n - 1) * n + clampi(x, 0, n - 1)
		return 1.0 if ids[id] == 4 and not (edge.size() == n * n and edge[id] == Woods2.GROVE) else 0.0  # 버들 무리는 풀밭 땅
	var share: float = lerpf(lerpf(here.call(x0, z0), here.call(x0 + 1, z0), gx - x0), lerpf(here.call(x0, z0 + 1), here.call(x0 + 1, z0 + 1), gx - x0), gz - z0)
	share += (_value_noise(at.x, at.y, 9.0, 33.1) - 0.5) * 1.2 * minf(share, 1.0 - share)
	return smoothstep(0.36, 0.86, share)

## 능선 숲 바닥의 몫(0~1). 너럭바위 자리는 native/animals/src/summit.rs 의 bare() 와 같은 셈: 기울기 0.75 넘거나 마루 양쪽이 14 m 에서 2.2 m 넘게 낮다
static func ridge_litter(heights: PackedFloat32Array, n: int, cell_size: float, at: Vector2, slope: float) -> float:
	var h: float = sample_grid_bilinear(heights, n, cell_size, at)
	var crest := 0.0
	for axis: Vector2 in [Vector2(14.0, 0.0), Vector2(0.0, 14.0), Vector2(9.8, 9.8), Vector2(9.8, -9.8)]:
		crest = maxf(crest, minf(h - sample_grid_bilinear(heights, n, cell_size, at + axis), h - sample_grid_bilinear(heights, n, cell_size, at - axis)))
	# 나무는 오르막 비율 0.75(37도, 여기 단위로 0.60)까지 선다. 낙엽도 거기까지 깔린다(0.35~0.55 로 두어 나무 밑이 맨 자갈이었다, m70)
	return (1.0 - smoothstep(1.6, 2.6, crest)) * (1.0 - smoothstep(0.52, 0.64, slope))

## 가파른 숲 비탈에서 낙엽을 뚫고 드러나는 바위 마루와 부스러기 띠의 한가운데(0~1). 20도까지는 없고 27도부터 온전히 드러난다(m70)
static func outcrop(color: Color, gravel: float, slope: float) -> float:
	return smoothstep(0.34, 0.46, slope) * maxf(smoothstep(0.78, 0.88, color.a), smoothstep(0.55, 0.68, gravel))

static func compute_weights(height: float, slope: float, moisture: float, biome_id: int) -> Color:
	var m: float = clampf(moisture, 0.0, 1.0)
	var g: float = 0.55 + 0.20 * m
	var d: float = 0.25
	var s: float = 0.08
	var r: float = 0.12
	if slope >= 0.65:
		g = 0.12; d = 0.16; s = 0.04; r = 0.68
	elif slope >= 0.35:
		g = 0.38; d = 0.24; s = 0.06; r = 0.32
	if biome_id == 0 or height < 2.2:
		g = 0.14; d = 0.16; s = 0.64; r = 0.06
	elif biome_id == 3:
		g = 0.62; d = 0.22; s = 0.06; r = 0.10
	elif biome_id == 5:
		g = 0.30; d = 0.22; s = 0.04; r = 0.44
	elif biome_id == 1 or biome_id == 2:
		g = 0.28; d = 0.22; s = 0.22; r = 0.28
	var t: float = maxf(g, 0.0) + maxf(d, 0.0) + maxf(s, 0.0) + maxf(r, 0.0)
	if t <= 0.0:
		return Color(0.55, 0.25, 0.1, 0.1)
	return Color(maxf(g, 0.0) / t, maxf(d, 0.0) / t, maxf(s, 0.0) / t, maxf(r, 0.0) / t)
static func _n01(n: FastNoiseLite, x: int, y: int) -> float:
	return clampf((n.get_noise_2d(float(x), float(y)) + 1.0) * 0.5, 0.0, 1.0)
static func get_shared_noise_textures() -> Dictionary:
	if _shared_cache.has("noise_tex") and _shared_cache.has("normal_tex"):
		return _shared_cache
	var size: int = NOISE_TEX_SIZE
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(size * size)
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in range(size):
		for x in range(size):
			var px: float = float(x)
			var py: float = float(y)
			var r_raw: float = 0.65 * _wrapped_value_noise(px, py, 4, 1) + 0.35 * _wrapped_value_noise(px, py, 8, 2)
			var g_raw: float = 0.60 * _wrapped_value_noise(px, py, 8, 3) + 0.40 * _wrapped_value_noise(px, py, 16, 4)
			var b_raw: float = 0.40 * _wrapped_value_noise(px, py, 8, 5) + 0.60 * _wrapped_value_noise(px, py, 16, 6)
			var a_raw: float = 0.65 * _wrapped_value_noise(px, py, 4, 7) + 0.35 * _wrapped_value_noise(px, py, 8, 8)
			var r_ch: float = clampf(0.5 + (r_raw - 0.5) * 1.7, 0.0, 1.0)
			var g_ch: float = clampf(0.5 + (g_raw - 0.5) * 1.7, 0.0, 1.0)
			var b_ch: float = clampf(0.5 + (b_raw - 0.5) * 1.7, 0.0, 1.0)
			var a_ch: float = clampf(0.5 + (a_raw - 0.5) * 2.2, 0.0, 1.0) * 0.68
			heights[y * size + x] = g_ch
			img.set_pixel(x, y, Color(r_ch, g_ch, b_ch, a_ch))
	var noise_tex: Texture2D = ImageTexture.create_from_image(img)
	var nimg: Image = Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in range(size):
		for x in range(size):
			var xl: int = x - 1
			if xl < 0:
				xl += size
			var xr: int = x + 1
			if xr >= size:
				xr -= size
			var yu: int = y - 1
			if yu < 0:
				yu += size
			var yd: int = y + 1
			if yd >= size:
				yd -= size
			var nx: float = (heights[y * size + xl] - heights[y * size + xr]) * 2.0
			var nz: float = (heights[yu * size + x] - heights[yd * size + x]) * 2.0
			var nn: Vector3 = Vector3(nx, 1.0, nz).normalized()
			nimg.set_pixel(x, y, Color(clampf(nn.x * 0.5 + 0.5, 0.0, 1.0), clampf(nn.y * 0.5 + 0.5, 0.0, 1.0), clampf(nn.z * 0.5 + 0.5, 0.0, 1.0)))
	_shared_cache = {"noise_tex": noise_tex, "normal_tex": ImageTexture.create_from_image(nimg)}
	return _shared_cache

static func _apply_photo(mat: ShaderMaterial) -> void:
	if mat == null or not is_instance_valid(mat):
		return
	mat.set_shader_parameter("use_photo", _photo_enabled)
	for key in _photo_textures.keys():
		if _photo_textures[key] is Texture2D:
			mat.set_shader_parameter(key, _photo_textures[key])
static func set_dusk(amount: float) -> void:
	for entry: Variant in _tracked_materials:
		var mat: Variant = (entry as WeakRef).get_ref() if entry is WeakRef else null
		if mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter("dusk", amount)

static func set_textures(textures: Dictionary) -> void:
	_photo_textures = {}
	_photo_enabled = false
	if textures == null:
		return
	var ok: bool = true
	for name in PHOTO_NAMES:
		for suffix in PHOTO_SUFFIXES:
			var key: String = name + suffix
			if textures.get(key, null) is Texture2D:
				_photo_textures[key] = textures[key]
			else:
				ok = false
	_photo_enabled = ok and _photo_textures.size() == 21
	# 화강암 바닥 그림(21장에 안 들어간다). 아직 없는 판에서는 벼랑 그림을 그대로 쓴다
	for suffix: String in PHOTO_SUFFIXES:
		var flat: Variant = textures.get("rock_flat" + suffix, textures.get("rock_cliff" + suffix, null))
		if flat is Texture2D:
			_photo_textures["rock_flat" + suffix] = flat
		var grus: Variant = textures.get("ground_grus" + suffix, textures.get("ground_gravel" + suffix, null))  # 산의 마사토 길(없으면 냇돌 자갈)
		if grus is Texture2D:
			_photo_textures["ground_grus" + suffix] = grus
	var alive: Array = []
	for entry: Variant in _tracked_materials:
		if not (entry is WeakRef):
			continue
		var mat: Variant = (entry as WeakRef).get_ref()
		if mat is ShaderMaterial and is_instance_valid(mat):
			_apply_photo(mat as ShaderMaterial)
			alive.append(entry)
	_tracked_materials = alive
static func make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = TerrainShader
	var t: Dictionary = get_shared_noise_textures()
	if t.get("noise_tex", null) is Texture2D:
		mat.set_shader_parameter("noise_tex", t["noise_tex"])
	if t.get("normal_tex", null) is Texture2D:
		mat.set_shader_parameter("normal_tex", t["normal_tex"])
	_apply_photo(mat)
	_tracked_materials.append(weakref(mat))
	return mat
static func _normal_at(heights: PackedFloat32Array, n: int, cell_size: float, w: Vector2) -> Vector3:
	var hx: float = (sample_grid_bilinear(heights, n, cell_size, w + Vector2(2.0, 0.0)) - sample_grid_bilinear(heights, n, cell_size, w - Vector2(2.0, 0.0))) / 4.0
	var hz: float = (sample_grid_bilinear(heights, n, cell_size, w + Vector2(0.0, 2.0)) - sample_grid_bilinear(heights, n, cell_size, w - Vector2(0.0, 2.0))) / 4.0
	return Vector3(-hx, 1.0, -hz).normalized()
static func relief_amplitude(raw_bid: int) -> float:
	if raw_bid >= 0 and raw_bid < 7:
		return [0.04, 0.18, 0.07, 0.20, 0.24, 0.36, 0.10][raw_bid]
	return 0.03
## 높이 격자를 읽는다. 습지 둘레에서는 읽는 자리를 0~7m 흔들고 바닥에 깊낮이를 주어 물골이 굽게 한다.
## 낮은 칸이 격자선 하나에만 있으면 자로 그은 듯한 도랑(X자)이 되기 때문이다. 옮김이 늘 +쪽이라 물 칸 안에 남는다
static func ground_base(waterways: Dictionary, n: int, cell_size: float, world: Vector2) -> float:
	var heights: PackedFloat32Array = waterways["heights"]
	var h: float = sample_grid_bilinear(heights, n, cell_size, world)
	var mask: Variant = waterways.get("wetland_mask", null)
	if not (mask is PackedByteArray) or (mask as PackedByteArray).size() != n * n or h > 6.0:
		return h
	var wet: PackedByteArray = mask
	var gx: float = clampf((world.x + 1024.0) / cell_size, 0.0, float(n - 1))
	var gz: float = clampf((world.y + 1024.0) / cell_size, 0.0, float(n - 1))
	var x0: int = floori(gx)
	var z0: int = floori(gz)
	var x1: int = mini(x0 + 1, n - 1)
	var z1: int = mini(z0 + 1, n - 1)
	var near: float = lerpf(lerpf(float(wet[z0 * n + x0]), float(wet[z0 * n + x1]), gx - float(x0)), lerpf(float(wet[z1 * n + x0]), float(wet[z1 * n + x1]), gx - float(x0)), gz - float(z0))
	if near <= 0.0:
		return h
	# 값 잡음은 가운데에 몰리므로 2.6배로 펴서 0~9m를 다 쓴다
	var off := Vector2(clampf((_value_noise(world.x, world.y, 15.0, 41.3) - 0.5) * 2.6 + 0.5, 0.0, 1.0), clampf((_value_noise(world.x, world.y, 15.0, 57.9) - 0.5) * 2.6 + 0.5, 0.0, 1.0)) * 9.0
	var moved: float = sample_grid_bilinear(heights, n, cell_size, world - off)
	# 도랑 둘레를 군데군데 깎아 넓은 웅덩이를 만들고, 다른 데는 메워 끊는다
	moved += clampf((_value_noise(world.x, world.y, 9.0, 63.1) - 0.5) * 2.4, -0.5, 1.0) * -0.7 * (1.0 - smoothstep(0.7, 2.2, moved)) + 0.06
	return lerpf(h, moved, smoothstep(0.0, 0.35, near))
## 그려지는(걷는) 땅의 높이: LOD0 삼각형 위. 대각선은 world_builder.height_at 과 같다
static func surface_height(waterways: Dictionary, biomes: Dictionary, world: Vector2) -> float:
	var step: float = CHUNK_SIZE / float(subdivs_for_lod(0))
	var gx: float = clampf((world.x + 1024.0) / step, 0.0, 512.0)
	var gz: float = clampf((world.y + 1024.0) / step, 0.0, 512.0)
	var ix: int = mini(int(gx), 511)
	var iz: int = mini(int(gz), 511)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var b: float = vertex_height(waterways, biomes, ix + 1, iz)
	var c: float = vertex_height(waterways, biomes, ix, iz + 1)
	if fx + fz <= 1.0:
		var a: float = vertex_height(waterways, biomes, ix, iz)
		return a + (b - a) * fx + (c - a) * fz
	var d: float = vertex_height(waterways, biomes, ix + 1, iz + 1)
	return d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)
## LOD0 메시 꼭짓점의 높이. ix, iz는 4m 격자 번호. build_mesh_data와 같은 식이다
static func vertex_height(waterways: Dictionary, biomes: Dictionary, ix: int, iz: int, relief: float = NAN) -> float:
	var n: int = int(waterways["size"])
	var cell_size: float = float(waterways["cell_size"])
	var step: float = CHUNK_SIZE / float(subdivs_for_lod(0))
	var world := Vector2(-1024.0 + float(ix) * step, -1024.0 + float(iz) * step)
	if waterways.has("region"):
		return Region.ground(world)
	var bid: int = 3
	var ids: Variant = biomes.get("biome_ids", null)
	if ids is PackedByteArray and (ids as PackedByteArray).size() == n * n:
		var gx: int = clampi(floori((world.x + 1024.0) / cell_size), 0, n - 1)
		var gz: int = clampi(floori((world.y + 1024.0) / cell_size), 0, n - 1)
		bid = int((ids as PackedByteArray)[gz * n + gx])
	var h: float = ground_base(waterways.get("base", waterways), n, cell_size, world) + (_relief(world) if is_nan(relief) else relief) * relief_amplitude(bid)
	return Shape2.ground(world, h) if waterways.has("shape2") else h
static func build_mesh_data(chunk_coord: Vector2i, waterways: Dictionary, biomes: Dictionary, lod: int = 0) -> Dictionary:
	if waterways == null or not waterways.has("size") or not waterways.has("cell_size") or not waterways.has("heights"):
		return {}
	var raw_n: Variant = waterways["size"]
	var raw_cs: Variant = waterways["cell_size"]
	var raw_h: Variant = waterways["heights"]
	if not (raw_n is int or raw_n is float) or not (raw_cs is int or raw_cs is float) or not (raw_h is PackedFloat32Array):
		return {}
	var n: int = int(raw_n)
	var cell_size: float = float(raw_cs)
	var heights: PackedFloat32Array = raw_h
	if n < 1 or heights.size() != n * n or not is_finite(cell_size) or cell_size <= 0.0:
		return {}
	var biome_ids: PackedByteArray = PackedByteArray()
	var has_b: bool = false
	if biomes != null and biomes.get("biome_ids", null) is PackedByteArray:
		var b: PackedByteArray = biomes["biome_ids"]
		if b.size() == n * n:
			biome_ids = b
			has_b = true
	var base_ways: Dictionary = waterways.get("base", waterways)  # 섬 모양 2: 지금 높이
	heights = base_ways["heights"]
	var moisture_arr: PackedFloat32Array = PackedFloat32Array()
	var has_m: bool = false
	if biomes != null and biomes.get("moisture", null) is PackedFloat32Array:
		var mm: PackedFloat32Array = biomes["moisture"]
		if mm.size() == n * n:
			moisture_arr = mm
			has_m = true
	var sub: int = subdivs_for_lod(lod)
	var origin_xz: Vector2 = Vector2(-1024.0 + float(chunk_coord.x) * CHUNK_SIZE, -1024.0 + float(chunk_coord.y) * CHUNK_SIZE)
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var uv2s: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var forest_flags: PackedFloat32Array = PackedFloat32Array()
	var moss_values: PackedFloat32Array = PackedFloat32Array()
	var gravel_values: PackedFloat32Array = PackedFloat32Array()
	var zones := PackedByteArray()  # 산허리: 자갈 길, 얇은 흙, 산허리인 몫(CUSTOM1). 나머지는 드러난 바위
	var step: float = CHUNK_SIZE / float(sub)
	for iz in range(sub + 1):
		for ix in range(sub + 1):
			var local: Vector2 = Vector2(float(ix) * step, float(iz) * step)
			var world: Vector2 = origin_xz + local
			var warp_relief: Dictionary = _warp_relief_noise(world)
			var warp: Vector2 = warp_relief["warp"]
			var relief: float = float(warp_relief["relief"])
			var raw_gx: int = clampi(floori((world.x + 1024.0) / cell_size), 0, n - 1)
			var raw_gz: int = clampi(floori((world.y + 1024.0) / cell_size), 0, n - 1)
			var raw_bid: int = int(biome_ids[raw_gz * n + raw_gx]) if has_b else 3
			var amplitude: float = relief_amplitude(raw_bid)
			var base_h: float = ground_base(base_ways, n, cell_size, world)
			var h: float = base_h + relief * amplitude
			var east_relief: float = float(_warp_relief_noise(world + Vector2(2.0, 0.0))["relief"])
			var west_relief: float = float(_warp_relief_noise(world - Vector2(2.0, 0.0))["relief"])
			var south_relief: float = float(_warp_relief_noise(world + Vector2(0.0, 2.0))["relief"])
			var north_relief: float = float(_warp_relief_noise(world - Vector2(0.0, 2.0))["relief"])
			var grad_x: float = (east_relief - west_relief) / 4.0 * amplitude
			var grad_z: float = (south_relief - north_relief) / 4.0 * amplitude
			var base_normal: Vector3 = _normal_at(heights, n, cell_size, world)
			if absf(base_h - sample_grid_bilinear(heights, n, cell_size, world)) > 0.01:
				base_normal = Vector3((ground_base(base_ways, n, cell_size, world - Vector2(2.0, 0.0)) - ground_base(base_ways, n, cell_size, world + Vector2(2.0, 0.0))) / 4.0, 1.0, (ground_base(base_ways, n, cell_size, world - Vector2(0.0, 2.0)) - ground_base(base_ways, n, cell_size, world + Vector2(0.0, 2.0))) / 4.0).normalized()
			var normal: Vector3 = Vector3(base_normal.x - grad_x * base_normal.y, base_normal.y, base_normal.z - grad_z * base_normal.y).normalized()
			if waterways.has("shape2"):  # 섬 모양 2의 새 강
				h = Shape2.ground(world, h)
				normal = Shape2.normal(world, normal)
				if step > 4.0:
					h = Shape2.far_ground(world, h, step)
			elif waterways.has("region"):  # 다른 동네: 자료의 높이 그대로
				h = Region.ground(world)
				normal = Region.normal(world)
			var slope: float = sqrt(normal.x * normal.x + normal.z * normal.z)
			var ids_here: Vector2i = ground_ids(waterways, world, biome_ids, n, cell_size, warp, raw_bid) if has_b else Vector2i(3, Woods2.ground_bid(waterways, world, 3))
			var was: int = ids_here.x
			var bid: int = ids_here.y
			var moist: float = sample_grid_bilinear(moisture_arr, n, cell_size, world) if has_m else 0.5
			var mix: Dictionary = ground_mix(world, slope, moist, bid)
			vertices.append(Vector3(local.x, h, local.y))
			normals.append(normal)
			uvs.append(Vector2(local.x / CHUNK_SIZE, local.y / CHUNK_SIZE))
			uv2s.append(Vector2(clampf(moist, 0.0, 1.0), Woods2.ground_mark(waterways, world, clampf(h / 120.0, 0.0, 1.0))))
			if bool(mix.get("ok", false)):
				if bid == 3:
					colors.append(Color(clampf(float(mix["grass"]) + float(mix["dry"]), 0.0, 1.0), clampf(float(mix["dirt"]), 0.0, 1.0), clampf(float(mix["sand"]), 0.0, 1.0), clampf(float(mix["rock"]), 0.0, 1.0)))
				else:
					colors.append(Color(clampf(float(mix["grass"]), 0.0, 1.0), clampf(float(mix["dirt"]), 0.0, 1.0), clampf(float(mix["sand"]) + float(mix["dry"]), 0.0, 1.0), clampf(float(mix["rock"]), 0.0, 1.0)))
				moss_values.append(clampf(float(mix["moss"]), 0.0, 1.0))
				gravel_values.append(clampf(float(mix["gravel"]), 0.0, 1.0))
			else:
				colors.append(compute_weights(h, slope, clampf(moist, 0.0, 1.0), bid))
				moss_values.append(0.0)
				gravel_values.append(0.0)
			if waterways.has("region"):  # 제방, 길, 논, 갈대 바닥은 4m 덮개 자료를 따른다
				var tint: Array = Region.tint(world, slope)
				if not tint.is_empty():
					colors[colors.size() - 1] = tint[0]
					moss_values[moss_values.size() - 1] = tint[1]
					gravel_values[gravel_values.size() - 1] = tint[2]
			# 4_t32: 산등성이 비탈은 기울기와 물길에 따라 맨바위, 부스러기, 얇은 흙과 마른 풀로 나뉜다(그림만, 메시를 만들 때 한 번)
			forest_flags.append(forest_share(world, biome_ids, n, cell_size, waterways.get("woods_edge", PackedByteArray())) if has_b and raw_bid != 255 else (1.0 if bid == 4 else 0.0))
			# t90: 능선 숲(render/ridge_forest.gd)의 나무 밑에는 낙엽과 흙이 깔린다. 바위는 너럭바위 자리(나무가 드문 곳)에만 드러난다
			if bid == 5 and raw_bid != 255 and int(waterways.get("shape", 1)) == 2:  # 섬 모양 1의 땅색은 옛 저장의 기준이라 그대로
				var top: Array = ridge_ground(waterways["heights"], n, cell_size, world, normal, slope, colors[colors.size() - 1], gravel_values[gravel_values.size() - 1], forest_flags[forest_flags.size() - 1])
				colors[colors.size() - 1] = top[0]
				gravel_values[gravel_values.size() - 1] = top[1]
				forest_flags[forest_flags.size() - 1] = top[2]
			var zone := Vector3.ZERO
			if raw_bid != 255 and has_b:
				zone = ridge_zone(waterways, biome_ids, n, cell_size, world, warp, normal, slope, h)
			if zone.z == 0.0 and waterways.has("region"):  # 동네의 흙길은 산길과 같은 마사토로 깐다
				zone = Region.trail(world)
			# 넷째 칸: 논 꼭짓점은 127, 그밖은 255. 벼가 안 그려지는 먼 곳의 논 땅을 벼 빛깔로 칠한다(0 은 CUSTOM1 이 없는 메시)
			var paddy: bool = waterways.has("region") and Region.cover_at(world) == Region.PADDY
			var mark: int = 127 if paddy else 255
			if waterways.has("region") and not paddy:  # 동네의 땅(셰이더 v_region)
				mark = 191
			zones.append_array(PackedByteArray([int(zone.x * 255.0), int(zone.y * 255.0), int(zone.z * 255.0), mark]))
			# 안쪽 풀밭과 물가 모래 섞기(soften_ground). 발밑 판정(step_ground.gd)도 같은 함수를 부른다
			var soft: Array = soften_ground(waterways, world, slope, moist, h, was, has_b and raw_bid != 255, biome_ids, n, cell_size, colors[colors.size() - 1], moss_values[moss_values.size() - 1], gravel_values[gravel_values.size() - 1])
			colors[colors.size() - 1] = soft[0]
			moss_values[moss_values.size() - 1] = soft[1]
			gravel_values[gravel_values.size() - 1] = soft[2]
	var indices: PackedInt32Array = PackedInt32Array()
	for iz in range(sub):
		for ix in range(sub):
			var a: int = iz * (sub + 1) + ix
			var b: int = a + 1
			var c: int = a + sub + 1
			var d: int = c + 1
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))
	var top_count: int = vertices.size()
	var tops: Array[int] = []
	for i in range(sub + 1):
		tops.append(i)
	for i in range(sub + 1):
		tops.append(sub * (sub + 1) + i)
	for i in range(sub + 1):
		tops.append(i * (sub + 1))
	for i in range(sub + 1):
		tops.append(i * (sub + 1) + sub)
	for ti in range(tops.size()):
		var tv: Vector3 = vertices[int(tops[ti])]
		vertices.append(Vector3(tv.x, tv.y - SKIRT_DEPTH_M, tv.z))
		normals.append(normals[int(tops[ti])])
		uvs.append(uvs[int(tops[ti])])
		uv2s.append(uv2s[int(tops[ti])])
		colors.append(colors[int(tops[ti])])
		forest_flags.append(forest_flags[int(tops[ti])])
		moss_values.append(moss_values[int(tops[ti])])
		gravel_values.append(gravel_values[int(tops[ti])])
		zones.append_array(zones.slice(int(tops[ti]) * 4, int(tops[ti]) * 4 + 4))
	for side in range(4):
		for i in range(sub):
			var ta: int = int(tops[side * (sub + 1) + i])
			var tb: int = int(tops[side * (sub + 1) + i + 1])
			var sa: int = top_count + side * (sub + 1) + i
			var pa: Vector3 = vertices[ta]
			var pb: Vector3 = vertices[tb]
			var mid: Vector3 = (pa + pb) * 0.5
			var out_dir: Vector3 = Vector3(mid.x - CHUNK_SIZE * 0.5, 0.0, mid.z - CHUNK_SIZE * 0.5)
			var front: Vector3 = (vertices[sa + 1] - pa).cross(vertices[sa] - pa)
			if front.dot(out_dir) < 0.0:
				indices.append_array(PackedInt32Array([ta, sa + 1, sa, ta, tb, sa + 1]))
			else:
				indices.append_array(PackedInt32Array([ta, sa, sa + 1, ta, sa + 1, tb]))
	var custom0: PackedFloat32Array = PackedFloat32Array()
	custom0.resize(vertices.size() * 4)
	for vi in range(vertices.size()):
		custom0[vi * 4 + 0] = forest_flags[vi]
		custom0[vi * 4 + 1] = moss_values[vi]
		custom0[vi * 4 + 2] = gravel_values[vi]
		custom0[vi * 4 + 3] = 1.0 if vi < top_count else 0.0
	return {"chunk_coord": chunk_coord, "lod": clampi(lod, 0, 2), "subdivs": sub, "origin_xz": origin_xz, "vertices": vertices, "normals": normals, "uvs": uvs, "uv2s": uv2s, "colors": colors, "custom0": custom0, "custom1": zones, "indices": indices, "top_vertex_count": top_count, "skirt_vertex_count": vertices.size() - top_count, "skirt_depth_m": SKIRT_DEPTH_M, "has_skirt": true}

static func build_mesh(chunk_coord: Vector2i, waterways: Dictionary, biomes: Dictionary, lod: int = 0) -> ArrayMesh:
	var data: Dictionary = build_mesh_data(chunk_coord, waterways, biomes, lod)
	if data.is_empty():
		return null
	if not (data["vertices"] is PackedVector3Array and data["normals"] is PackedVector3Array and data["uvs"] is PackedVector2Array and data["uv2s"] is PackedVector2Array and data["colors"] is PackedColorArray and data["custom0"] is PackedFloat32Array and data["indices"] is PackedInt32Array):
		return null
	var sea_ids: Variant = biomes.get("biome_ids", null) if biomes != null else null
	if sea_ids is PackedByteArray and (sea_ids as PackedByteArray).size() == int(waterways["size"]) * int(waterways["size"]):
		var n: int = int(waterways["size"])
		var cell_size: float = float(waterways["cell_size"])
		var verts: PackedVector3Array = data["vertices"]
		var colors: PackedColorArray = data["colors"]
		var origin: Vector2 = data["origin_xz"]
		for i in range(verts.size()):
			var at: Vector2 = origin + Vector2(verts[i].x, verts[i].z)
			var gx: int = clampi(floori((at.x + 1024.0) / cell_size), 0, n - 1)
			var gz: int = clampi(floori((at.y + 1024.0) / cell_size), 0, n - 1)
			if int((sea_ids as PackedByteArray)[gz * n + gx]) != 255:
				continue
			var top_y: float = verts[i].y if i < int(data["top_vertex_count"]) else verts[i].y + SKIRT_DEPTH_M
			colors[i] = seafloor_weights(top_y, at)
		data["colors"] = colors
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["vertices"]
	arrays[Mesh.ARRAY_NORMAL] = data["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_TEX_UV2] = data["uv2s"]
	arrays[Mesh.ARRAY_COLOR] = data["colors"]
	arrays[Mesh.ARRAY_CUSTOM0] = data["custom0"]
	arrays[Mesh.ARRAY_CUSTOM1] = data["custom1"]
	arrays[Mesh.ARRAY_INDEX] = data["indices"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT))
	if mesh.get_surface_count() <= 0:
		return null
	mesh.set_meta("lod", int(data["lod"]))
	# 충돌 면: 메시를 렌더 서버에서 되읽지 않게 여기서(작업 스레드) 만든다
	var points: PackedVector3Array = data["vertices"]
	var order: PackedInt32Array = data["indices"]
	var faces := PackedVector3Array()
	faces.resize(order.size())
	for i: int in order.size():
		faces[i] = points[order[i]]
	mesh.set_meta("faces", faces)
	mesh.set_meta("has_skirt", bool(data["has_skirt"]))
	mesh.set_meta("skirt_depth_m", float(data["skirt_depth_m"]))
	return mesh

## 산허리의 [자갈 길 몫, 얇은 흙 몫]. 자갈은 골을 따라 아래로 길게(너비 10m 남짓), 흙은 턱 밑과 오목한 곳에. 나머지가 드러난 바위
## 땅색 군계 [섞기 전, 섞은 뒤]: 워프한 자리의 군계. 원래 바다인 자리에는 워프로 끌려온 육지의 숲·이끼·자갈을 싣지 않는다
static func ground_ids(waterways: Dictionary, world: Vector2, ids: PackedByteArray, n: int, cell_size: float, warp: Vector2, raw_bid: int) -> Vector2i:
	var bid: int = rounded_bid(world + Woods2.ground_warp(waterways, world), ids, n, cell_size, warp)
	if bid == 255 and raw_bid != 255:
		bid = raw_bid
	if raw_bid == 255:
		bid = 255
	return Vector2i(bid, Woods2.ground_bid(waterways, world, bid))


## 땅색에 나중에 얹는 두 가지 섞기. 메시와 발밑 판정이 함께 부른다. [색, 이끼, 자갈]
## 1) 섬 2 안쪽 하구·민물 땅을 풀밭 빛깔로(16 m 칸, 4 m 꼭짓점 선에서 뚝 바뀌지 않게 몫으로)
## 2) 모래와 뭍이 만나는 낮은 땅은 칸이 아니라 높이를 따라 가른다. 칸 모양 직각 경계가 물가 선처럼 굽는다
static func soften_ground(waterways: Dictionary, world: Vector2, slope: float, moist: float, h: float, was: int, land_here: bool, ids: PackedByteArray, n: int, cell_size: float, color: Color, moss: float, gravel: float) -> Array:
	var grassy: float = Woods2.meadow_share(waterways, world, was)
	if grassy >= 0.0:
		var wet_mix: Dictionary = ground_mix(world, slope, moist, was)
		var dry_mix: Dictionary = ground_mix(world, slope, moist, 3)
		color = ground_color(world, slope, moist, h, was).lerp(ground_color(world, slope, moist, h, 3), grassy)
		moss = clampf(lerpf(float(wet_mix["moss"]), float(dry_mix["moss"]), grassy), 0.0, 1.0)
		gravel = clampf(lerpf(float(wet_mix["gravel"]), float(dry_mix["gravel"]), grassy), 0.0, 1.0)
	if land_here and h < 2.6:
		var shore: Vector2 = shore_mix(world, h, ids, n, cell_size)
		if shore.y >= 0.0 and int(waterways.get("shape", 1)) == 2:
			shore.x *= 1.0 - Woods2.marsh_share(world)  # 염습지는 바다에 닿아도 펄이다. 모래를 섞으면 흰 얼룩이 뜬다(01-01)
		if shore.y >= 0.0:
			var turned: float = Woods2.meadow_share(waterways, world, int(shore.y))
			var land: Color = ground_color(world, slope, moist, h, int(shore.y) if turned >= 0.0 else Woods2.ground_bid(waterways, world, int(shore.y)))
			if turned >= 0.0:
				land = land.lerp(ground_color(world, slope, moist, h, 3), turned)
			var two: Color = ground_color(world, slope, moist, h, 0).lerp(land, 1.0 - shore.x)
			color = color.lerp(two, 1.0 - smoothstep(2.0, 2.6, h))
	return [color, moss, gravel]


## 섬 2 산등성이 땅: 비탈의 마루와 골(hillside), 그 위의 숲 낙엽(ridge_litter, outcrop)까지 얹은 [색, 자갈, 숲 몫]. 메시와 발밑 판정이 함께 부른다(m80)
static func ridge_ground(heights: PackedFloat32Array, n: int, cell_size: float, at: Vector2, normal: Vector3, slope: float, color: Color, gravel: float, forest: float) -> Array:
	if slope > 0.15:
		var split: Array = hillside(heights, n, cell_size, at, normal, slope, color, gravel)
		color = split[0]
		gravel = split[1]
	var under: float = ridge_litter(heights, n, cell_size, at, slope)
	under *= 1.0 - 0.95 * outcrop(color, gravel, slope)
	return [color.lerp(Color(0.22, 0.66, 0.04, 0.02), under * 0.85), gravel * (1.0 - 0.8 * under), maxf(forest, under)]


## 산허리의 (자갈 길 몫, 얇은 흙 몫, 산허리인 몫). 산등성이 몫은 칸이 바뀌는 자리에서 곧은 선이 서지 않게 둘레 12m 를 함께 본다
static func ridge_zone(waterways: Dictionary, ids: PackedByteArray, n: int, cell_size: float, at: Vector2, warp: Vector2, normal: Vector3, slope: float, h: float) -> Vector3:
	if slope <= 0.12 or h <= 6.0:
		return Vector3.ZERO
	var ridge := 0.0
	for off: Vector2 in [Vector2.ZERO, Vector2(12.0, 0.0), Vector2(-12.0, 0.0), Vector2(0.0, 12.0), Vector2(0.0, -12.0)]:
		if rounded_bid(at + off + Woods2.ground_warp(waterways, at + off), ids, n, cell_size, warp) == 5:
			ridge += 0.2
	if ridge <= 0.0:
		return Vector3.ZERO
	var two_way: Vector2 = mountain_zone(waterways["heights"], n, cell_size, at, normal, slope)
	return Vector3(two_way.x, two_way.y, smoothstep(0.12, 0.22, slope) * ridge)


static func mountain_zone(heights: PackedFloat32Array, n: int, cell_size: float, at: Vector2, normal: Vector3, slope: float) -> Vector2:
	var down := Vector2(normal.x, normal.z).normalized()
	var side := down.orthogonal()
	var here: float = sample_grid_bilinear(heights, n, cell_size, at)
	var hollow: float = (sample_grid_bilinear(heights, n, cell_size, at + side * 14.0) + sample_grid_bilinear(heights, n, cell_size, at - side * 14.0)) * 0.5 - here
	var ledge: float = (sample_grid_bilinear(heights, n, cell_size, at + down * 12.0) + sample_grid_bilinear(heights, n, cell_size, at - down * 12.0)) * 0.5 - here
	var big := Vector2(sample_grid_bilinear(heights, n, cell_size, at - Vector2(32.0, 0.0)) - sample_grid_bilinear(heights, n, cell_size, at + Vector2(32.0, 0.0)), sample_grid_bilinear(heights, n, cell_size, at - Vector2(0.0, 32.0)) - sample_grid_bilinear(heights, n, cell_size, at + Vector2(0.0, 32.0)))
	var fall: Vector2 = big.normalized() if big.length() > 1.0 else Vector2(0.0, 1.0)
	var across: float = at.dot(fall.orthogonal()) + (_value_noise(at.x, at.y, 27.0, 5.1) - 0.5) * 17.0 + (_value_noise(at.x, at.y, 10.0, 83.3) - 0.5) * 6.0  # 길이 굽고 갈라진다
	var lane: float = 0.5 + 0.5 * cos(TAU * across / 11.0)  # 11m 마다 골 하나. 잡음이 길을 넓히고 끊는다
	var run: float = _value_noise(across * 5.0, at.dot(fall), 40.0, 61.7)
	var gravel: float = smoothstep(0.38, 0.92, lane + (run - 0.5) * 1.5 + clampf(hollow * 0.4, -0.2, 0.25)) * (1.0 - 0.7 * smoothstep(0.60, 0.78, slope)) * smoothstep(0.17, 0.34, slope)  # 완만한 곳에는 길이 나지 않는다
	var damp: float = _value_noise(at.x, at.y, 9.0, 29.3) + clampf(hollow * 0.35 + ledge * 0.12, -0.2, 0.2)
	var soil: float = smoothstep(0.45, 0.70, damp) * (1.0 - smoothstep(0.62, 0.80, slope)) * (1.0 - gravel)
	return Vector2(gravel, soil)

## 비탈의 [색, 자갈 몫]. 골(등고선 쪽으로 오목한 곳과 내리막을 따라 흘러내린 띠)에는 흙과 마른 풀, 그 둘레에 부스러기, 나머지 마루는 맨바위
static func hillside(heights: PackedFloat32Array, n: int, cell_size: float, at: Vector2, normal: Vector3, slope: float, color: Color, gravel: float) -> Array:
	var down := Vector2(normal.x, normal.z).normalized()
	var side := down.orthogonal()
	var here: float = sample_grid_bilinear(heights, n, cell_size, at)
	var hollow: float = (sample_grid_bilinear(heights, n, cell_size, at + side * 14.0) + sample_grid_bilinear(heights, n, cell_size, at - side * 14.0)) * 0.5 - here
	# 흘러내린 띠: 등고선 쪽으로는 잘고(13m) 내리막 쪽으로는 긴(70m) 무늬. 방향은 64m 너비의 큰 비탈면에서 잰다
	var big := Vector2(sample_grid_bilinear(heights, n, cell_size, at - Vector2(32.0, 0.0)) - sample_grid_bilinear(heights, n, cell_size, at + Vector2(32.0, 0.0)), sample_grid_bilinear(heights, n, cell_size, at - Vector2(0.0, 32.0)) - sample_grid_bilinear(heights, n, cell_size, at + Vector2(0.0, 32.0)))
	var fall: Vector2 = big.normalized() if big.length() > 1.0 else Vector2(0.0, 1.0)
	var run: float = _value_noise(at.dot(fall.orthogonal()) * 5.0, at.dot(fall), 70.0, 47.9) * 0.7 + _value_noise(at.x, at.y, 17.0, 13.3) * 0.3
	var gully: float = clampf(smoothstep(0.52, 0.68, run) + clampf(hollow * 1.6, 0.0, 1.0), 0.0, 1.0)
	var steep: float = smoothstep(0.55, 0.72, slope)
	gully *= 1.0 - 0.8 * steep
	var rib: float = clampf(maxf(smoothstep(0.50, 0.34, run), -hollow * 1.6) + steep, 0.0, 1.0)
	var soil := Color(0.62, 0.38, 0.0, 0.0)  # 풀, 흙, 모래, 바위
	var bare := Color(0.02, 0.04, 0.0, 0.94)
	var out: Color = color.lerp(soil, gully * 0.92).lerp(bare, rib * 0.9)
	# 부스러기: 골과 마루 사이의 가장자리
	var scree: float = clampf(1.0 - absf(run - 0.50) * 9.0, 0.0, 1.0) * (1.0 - steep)
	return [out, clampf(gravel * (1.0 - gully) * (1.0 - rib) + 0.75 * scree, 0.0, 1.0)]

static func ground_mix(world_xz: Vector2, slope: float, moisture: float, biome_id: int) -> Dictionary:
	if not is_finite(world_xz.x) or not is_finite(world_xz.y) or not is_finite(slope) or not is_finite(moisture) or biome_id < 0 or biome_id > 6:
		return {"ok": false}
	var s: float = clampf(slope, 0.0, 1.0)
	var m: float = clampf(moisture, 0.0, 1.0)
	var x: float = world_xz.x
	var y: float = world_xz.y
	var gx: float = x / 24.0
	var gz: float = y / 24.0
	var ix: int = floori(gx)
	var iz: int = floori(gz)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var sx: float = fx * fx * (3.0 - 2.0 * fx)
	var sz: float = fz * fz * (3.0 - 2.0 * fz)
	var h00: int = (ix * 374761393 + iz * 668265263) & 0x7FFFFFFF
	h00 = (h00 ^ (h00 >> 16)) & 0x7FFFFFFF
	h00 = (h00 * 2246822507) & 0x7FFFFFFF
	h00 = (h00 ^ (h00 >> 13)) & 0x7FFFFFFF
	h00 = (h00 * 3266489917) & 0x7FFFFFFF
	h00 = (h00 ^ (h00 >> 16)) & 0x7FFFFFFF
	var v00: float = float((h00 >> 15) & 0xFFFF) / 65535.0
	var h10: int = ((ix + 1) * 374761393 + iz * 668265263) & 0x7FFFFFFF
	h10 = (h10 ^ (h10 >> 16)) & 0x7FFFFFFF
	h10 = (h10 * 2246822507) & 0x7FFFFFFF
	h10 = (h10 ^ (h10 >> 13)) & 0x7FFFFFFF
	h10 = (h10 * 3266489917) & 0x7FFFFFFF
	h10 = (h10 ^ (h10 >> 16)) & 0x7FFFFFFF
	var v10: float = float((h10 >> 15) & 0xFFFF) / 65535.0
	var h01: int = (ix * 374761393 + (iz + 1) * 668265263) & 0x7FFFFFFF
	h01 = (h01 ^ (h01 >> 16)) & 0x7FFFFFFF
	h01 = (h01 * 2246822507) & 0x7FFFFFFF
	h01 = (h01 ^ (h01 >> 13)) & 0x7FFFFFFF
	h01 = (h01 * 3266489917) & 0x7FFFFFFF
	h01 = (h01 ^ (h01 >> 16)) & 0x7FFFFFFF
	var v01: float = float((h01 >> 15) & 0xFFFF) / 65535.0
	var h11: int = ((ix + 1) * 374761393 + (iz + 1) * 668265263) & 0x7FFFFFFF
	h11 = (h11 ^ (h11 >> 16)) & 0x7FFFFFFF
	h11 = (h11 * 2246822507) & 0x7FFFFFFF
	h11 = (h11 ^ (h11 >> 13)) & 0x7FFFFFFF
	h11 = (h11 * 3266489917) & 0x7FFFFFFF
	h11 = (h11 ^ (h11 >> 16)) & 0x7FFFFFFF
	var v11: float = float((h11 >> 15) & 0xFFFF) / 65535.0
	var n_big: float = (v00 * (1.0 - sx) + v10 * sx) * (1.0 - sz) + (v01 * (1.0 - sx) + v11 * sx) * sz
	var value_noise: Callable = func(cell: float, salt: int) -> float:
		var cx: int = floori(world_xz.x / cell)
		var cz: int = floori(world_xz.y / cell)
		var u: float = world_xz.x / cell - float(cx)
		var w: float = world_xz.y / cell - float(cz)
		var su: float = u * u * (3.0 - 2.0 * u)
		var sw: float = w * w * (3.0 - 2.0 * w)
		var a: int = (cx * 374761393 + cz * 668265263 + salt * 1442695041) & 0x7FFFFFFF
		a = (a ^ (a >> 16)) & 0x7FFFFFFF
		a = (a * 2246822507) & 0x7FFFFFFF
		a = (a ^ (a >> 13)) & 0x7FFFFFFF
		a = (a * 3266489917) & 0x7FFFFFFF
		a = (a ^ (a >> 16)) & 0x7FFFFFFF
		var va: float = float((a >> 15) & 0xFFFF) / 65535.0
		var b: int = ((cx + 1) * 374761393 + cz * 668265263 + salt * 1442695041) & 0x7FFFFFFF
		b = (b ^ (b >> 16)) & 0x7FFFFFFF
		b = (b * 2246822507) & 0x7FFFFFFF
		b = (b ^ (b >> 13)) & 0x7FFFFFFF
		b = (b * 3266489917) & 0x7FFFFFFF
		b = (b ^ (b >> 16)) & 0x7FFFFFFF
		var vb: float = float((b >> 15) & 0xFFFF) / 65535.0
		var c: int = (cx * 374761393 + (cz + 1) * 668265263 + salt * 1442695041) & 0x7FFFFFFF
		c = (c ^ (c >> 16)) & 0x7FFFFFFF
		c = (c * 2246822507) & 0x7FFFFFFF
		c = (c ^ (c >> 13)) & 0x7FFFFFFF
		c = (c * 3266489917) & 0x7FFFFFFF
		c = (c ^ (c >> 16)) & 0x7FFFFFFF
		var vc: float = float((c >> 15) & 0xFFFF) / 65535.0
		var d: int = ((cx + 1) * 374761393 + (cz + 1) * 668265263 + salt * 1442695041) & 0x7FFFFFFF
		d = (d ^ (d >> 16)) & 0x7FFFFFFF
		d = (d * 2246822507) & 0x7FFFFFFF
		d = (d ^ (d >> 13)) & 0x7FFFFFFF
		d = (d * 3266489917) & 0x7FFFFFFF
		d = (d ^ (d >> 16)) & 0x7FFFFFFF
		var vd: float = float((d >> 15) & 0xFFFF) / 65535.0
		return (va * (1.0 - su) + vb * su) * (1.0 - sw) + (vc * (1.0 - su) + vd * su) * sw
	var n_med: float = value_noise.call(9.0, 1)
	var n_small: float = value_noise.call(5.0, 2)
	var grass_r: float = 0.22 + 0.42 * n_big + 0.08 * n_med
	var dry_r: float = 0.05 + 0.22 * (1.0 - m) + 0.34 * n_big + 0.10 * n_med + 0.04 * n_small
	var dirt_r: float = 0.06 + 0.36 * n_big + 0.08 * n_med + 0.04 * n_small
	var sand_r: float = 0.05 + 0.05 * n_big
	var rock_r: float = 0.05 + 0.05 * n_med
	if s >= 0.65:
		rock_r = 0.80 + 0.25 * n_med
		grass_r *= 0.30
		dry_r *= 0.35
		dirt_r *= 0.40
		sand_r *= 0.30
	elif s >= 0.35:
		rock_r = 0.48 + 0.18 * n_med
		grass_r *= 0.55
		dry_r *= 0.60
		dirt_r *= 0.70
		sand_r *= 0.50
	elif s >= 0.15:
		rock_r = 0.15 + 0.08 * n_med
		grass_r *= 0.85
		dry_r *= 0.90
		sand_r *= 0.80
	match biome_id:
		0:
			sand_r = 0.70 + 0.25 * n_big
			grass_r *= 0.35
			dry_r *= 0.50
			dirt_r *= 0.60
			rock_r *= 0.50
		1:
			rock_r += 0.25
			sand_r = 0.28 + 0.10 * n_big
			grass_r *= 0.60
		2:
			sand_r = 0.35 + 0.10 * n_big
			dirt_r += 0.12
			grass_r *= 0.70
		3:
			grass_r += 0.08
			dirt_r += 0.04
			sand_r *= 0.80
		4:
			grass_r += 0.12
			dirt_r += 0.05
			sand_r *= 0.50
		5:
			rock_r += 0.20
			grass_r *= 0.50
			sand_r *= 0.40
		6:
			sand_r = 0.40 + 0.10 * n_big
			dirt_r += 0.10
			grass_r *= 0.60
	grass_r = maxf(grass_r, 0.0)
	dry_r = maxf(dry_r, 0.0)
	dirt_r = maxf(dirt_r, 0.0)
	sand_r = maxf(sand_r, 0.0)
	rock_r = maxf(rock_r, 0.0)
	var total: float = grass_r + dry_r + dirt_r + sand_r + rock_r
	if not is_finite(total) or total <= 0.0:
		return {"ok": false}
	var grass: float = clampf(grass_r / total, 0.0, 1.0)
	var dry: float = clampf(dry_r / total, 0.0, 1.0)
	var dirt: float = clampf(dirt_r / total, 0.0, 1.0)
	var sand: float = clampf(sand_r / total, 0.0, 1.0)
	var rock: float = clampf(rock_r / total, 0.0, 1.0)
	if biome_id != 0:
		var dry_original: float = dry
		grass += 0.70 * dry_original
		dirt += 0.30 * dry_original
		dry = 0.0
	var moss: float = clampf(0.04 + 0.30 * m + 0.38 * n_big + 0.14 * n_med + 0.06 * n_small, 0.0, 1.0) * (1.0 - 0.5 * s)
	if biome_id == 4:
		moss = minf(moss + 0.15, 1.0)
	elif biome_id == 0:
		moss *= 0.40
	elif biome_id == 5:
		moss *= 0.60
	if biome_id == 3:
		moss = clampf(moss * m, 0.0, 1.0)
	if biome_id != 2 and biome_id != 6:
		moss *= 0.15
	moss = clampf(moss, 0.0, 1.0)
	var gravel: float = 0.06 + 0.08 * n_med + 0.04 * n_small
	if s >= 0.65:
		gravel = 0.38 + 0.18 * n_med + 0.06 * n_small
	elif s >= 0.35:
		gravel = 0.24 + 0.14 * n_med + 0.05 * n_small
	elif s >= 0.15:
		gravel = 0.12 + 0.08 * n_med
	if biome_id == 5 or biome_id == 1:
		gravel += 0.10
	elif biome_id == 0:
		gravel *= 0.50
	gravel = clampf(gravel, 0.0, 1.0)
	return {"ok": true, "grass": grass, "dry": dry, "dirt": dirt, "sand": sand, "rock": rock, "moss": moss, "gravel": gravel}

static func _value_noise(px: float, pz: float, cell: float, seed: float) -> float:
	var gx: float = px / cell
	var gz: float = pz / cell
	var x0: int = int(floor(gx))
	var z0: int = int(floor(gz))
	var fx: float = gx - float(x0)
	var fz: float = gz - float(z0)
	var sx: float = fx * fx * (3.0 - 2.0 * fx)
	var sz: float = fz * fz * (3.0 - 2.0 * fz)
	var hash00: float = sin(float(x0) * 127.1 + float(z0) * 311.7 + seed * 74.7) * 43758.5453123
	var hash10: float = sin(float(x0 + 1) * 127.1 + float(z0) * 311.7 + seed * 74.7) * 43758.5453123
	var hash01: float = sin(float(x0) * 127.1 + float(z0 + 1) * 311.7 + seed * 74.7) * 43758.5453123
	var hash11: float = sin(float(x0 + 1) * 127.1 + float(z0 + 1) * 311.7 + seed * 74.7) * 43758.5453123
	var v00: float = hash00 - floor(hash00)
	var v10: float = hash10 - floor(hash10)
	var v01: float = hash01 - floor(hash01)
	var v11: float = hash11 - floor(hash11)
	var top: float = lerpf(v00, v10, sx)
	var bottom: float = lerpf(v01, v11, sx)
	return lerpf(top, bottom, sz)

## LOD0 꼭짓점의 잔기복. 자리만으로 정해진다
static func vertex_relief(ix: int, iz: int) -> float:
	var step: float = CHUNK_SIZE / float(subdivs_for_lod(0))
	return _relief(Vector2(-1024.0 + float(ix) * step, -1024.0 + float(iz) * step))

## 잔기복 -1..1. 높이만 필요할 때는 이것만 부른다
static func _relief(world_xz: Vector2) -> float:
	return clampf((0.6 * _value_noise(world_xz.x, world_xz.y, 20.0, 23.1) + 0.4 * _value_noise(world_xz.x, world_xz.y, 9.0, 31.7) - 0.5) * 2.0, -1.0, 1.0)

static func _warp_relief_noise(world_xz: Vector2) -> Dictionary:
	var warp_x_value: float = 0.65 * _value_noise(world_xz.x, world_xz.y, 72.0, 3.1) + 0.35 * _value_noise(world_xz.x, world_xz.y, 36.0, 5.7)
	var warp_y_value: float = 0.65 * _value_noise(world_xz.x, world_xz.y, 72.0, 11.9) + 0.35 * _value_noise(world_xz.x, world_xz.y, 36.0, 17.3)
	var warp: Vector2 = Vector2(clampf((warp_x_value - 0.5) * 12.0, -6.0, 6.0), clampf((warp_y_value - 0.5) * 12.0, -6.0, 6.0))
	var relief: float = _relief(world_xz)
	return {"warp": warp, "relief": relief}

static func seafloor_weights(h: float, world_xz: Vector2) -> Color:
	var gx: float = world_xz.x / 12.0
	var gz: float = world_xz.y / 12.0
	var ix: int = floori(gx)
	var iz: int = floori(gz)
	var fx: float = smoothstep(0.0, 1.0, gx - float(ix))
	var fz: float = smoothstep(0.0, 1.0, gz - float(iz))
	var v: Array[float] = []
	for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var k: int = posmod((ix + o.x) * 73856093 ^ (iz + o.y) * 19349663, 1009)
		v.append(float(k) / 1008.0)
	var noise: float = lerpf(lerpf(v[0], v[1], fx), lerpf(v[2], v[3], fx), fz)
	var depth: float = -h + (noise - 0.5) * 0.8
	var sand: Color = Color(0.0, 0.10, 0.90, 0.0)
	var gravel: Color = Color(0.0, 0.55, 0.25, 0.20)
	var rock: Color = Color(0.0, 0.15, 0.05, 0.80)
	var out: Color = sand.lerp(gravel, smoothstep(0.4, 0.9, depth))
	return out.lerp(rock, smoothstep(1.7, 2.6, depth))

static func _wrapped_hash(ix: int, iy: int, seed_value: int) -> float:
	var s: float = sin(float(ix) * 127.1 + float(iy) * 311.7 + float(seed_value) * 74.7) * 43758.5453123
	return s - floor(s)

static func _wrapped_value_noise(px: float, py: float, period: int, seed_value: int) -> float:
	if period < 1:
		return 0.5
	var gx: float = px * float(period) / float(NOISE_TEX_SIZE)
	var gy: float = py * float(period) / float(NOISE_TEX_SIZE)
	var ix0: int = int(floor(gx))
	var iy0: int = int(floor(gy))
	var fx: float = gx - float(ix0)
	var fy: float = gy - float(iy0)
	var sx: float = fx * fx * (3.0 - 2.0 * fx)
	var sy: float = fy * fy * (3.0 - 2.0 * fy)
	var x0: int = ((ix0 % period) + period) % period
	var y0: int = ((iy0 % period) + period) % period
	var x1: int = x0 + 1
	if x1 >= period:
		x1 = 0
	var y1: int = y0 + 1
	if y1 >= period:
		y1 = 0
	var c00: float = _wrapped_hash(x0, y0, seed_value)
	var c10: float = _wrapped_hash(x1, y0, seed_value)
	var c01: float = _wrapped_hash(x0, y1, seed_value)
	var c11: float = _wrapped_hash(x1, y1, seed_value)
	var top: float = lerpf(c00, c10, sx)
	var bottom: float = lerpf(c01, c11, sx)
	return clampf(lerpf(top, bottom, sy), 0.0, 1.0)

