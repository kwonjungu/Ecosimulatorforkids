extends RefCounted

const Water := preload("res://world/water.gd")
const WaterShader := preload("res://render/shaders/water.gdshader")
const CHUNK_SIZE := 64.0
const DEFAULT_CELL_SIZE := 16.0
const NORMAL_TEX_SIZE := 256

static var _normal_cache: Dictionary = {}

var _attached: Dictionary = {}
## 청크마다 수면을 구운 때의 물때와 습지 수위
var _baked: Dictionary = {}
var _materials: Dictionary = {}

const SUN_COLOR := Color(1.0, 0.92, 0.78)  # water.gdshader의 sun_color 기본값
static func _make_normal_texture(seed_value: int, freq: float, strength: float) -> Texture2D:
	var clean_freq: float = clampf(freq, 0.001, 0.25) if not is_nan(freq) and not is_inf(freq) else 0.035
	var clean_strength: float = clampf(strength, 0.0, 32.0) if not is_nan(strength) and not is_inf(strength) else 8.0
	var base_period: int = clampi(roundi(256.0 * clean_freq), 8, 12)
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(NORMAL_TEX_SIZE * NORMAL_TEX_SIZE)
	for octave: int in range(2):
		var period: int = base_period if octave == 0 else base_period * 2
		var amp: float = 1.0 if octave == 0 else 0.25
		var lattice: PackedFloat32Array = PackedFloat32Array()
		lattice.resize(period * period)
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = seed_value + octave * 7919 + period * 131
		for i: int in range(period * period):
			lattice[i] = rng.randf_range(-1.0, 1.0)
		for y: int in range(NORMAL_TEX_SIZE):
			for x: int in range(NORMAL_TEX_SIZE):
				var gx: float = float(x) * float(period) / float(NORMAL_TEX_SIZE)
				var gy: float = float(y) * float(period) / float(NORMAL_TEX_SIZE)
				var ix0: int = int(floor(gx))
				var fx: float = gx - float(ix0)
				var ix1: int = (ix0 + 1) % period
				var iy0: int = int(floor(gy))
				var fy: float = gy - float(iy0)
				var iy1: int = (iy0 + 1) % period
				var sx: float = fx * fx * fx * (fx * (fx * 6.0 - 15.0) + 10.0)
				var sy: float = fy * fy * fy * (fy * (fy * 6.0 - 15.0) + 10.0)
				var v00: float = lattice[iy0 * period + ix0]
				var v10: float = lattice[iy0 * period + ix1]
				var v01: float = lattice[iy1 * period + ix0]
				var v11: float = lattice[iy1 * period + ix1]
				var value: float = lerpf(lerpf(v00, v10, sx), lerpf(v01, v11, sx), sy)
				heights[y * NORMAL_TEX_SIZE + x] += (amp / 1.25) * value
	var img: Image = Image.create(NORMAL_TEX_SIZE, NORMAL_TEX_SIZE, false, Image.FORMAT_RGBA8)
	for y: int in range(NORMAL_TEX_SIZE):
		for x: int in range(NORMAL_TEX_SIZE):
			var xm: int = (x - 1 + NORMAL_TEX_SIZE) % NORMAL_TEX_SIZE
			var xp: int = (x + 1) % NORMAL_TEX_SIZE
			var ym: int = (y - 1 + NORMAL_TEX_SIZE) % NORMAL_TEX_SIZE
			var yp: int = (y + 1) % NORMAL_TEX_SIZE
			var dx: float = (heights[y * NORMAL_TEX_SIZE + xp] - heights[y * NORMAL_TEX_SIZE + xm]) * clean_strength * 0.5
			var dy: float = (heights[yp * NORMAL_TEX_SIZE + x] - heights[ym * NORMAL_TEX_SIZE + x]) * clean_strength * 0.5
			var inv: float = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
			var nx: float = clampf(-dx * inv * 0.5 + 0.5, 0.0, 1.0)
			var ny: float = clampf(-dy * inv * 0.5 + 0.5, 0.0, 1.0)
			var nz: float = clampf(inv * 0.5 + 0.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(nx, ny, nz, 1.0))
	img.generate_mipmaps(true)
	return ImageTexture.create_from_image(img)

static func get_shared_normal_textures() -> Dictionary:
	if _normal_cache.has("wave_normal_a") and _normal_cache.has("wave_normal_b"):
		return _normal_cache
	var a: Texture2D = _make_normal_texture(12345, 0.035, 8.0)
	var b: Texture2D = _make_normal_texture(67890, 0.06, 6.0)
	_normal_cache = {"wave_normal_a": a, "wave_normal_b": b}
	return _normal_cache

static func compute_shader_params(minute: int, weather: Dictionary, wind_vec: Vector2 = Vector2(1.0, 0.3), planar_tex: Texture2D = null, reflection_strength: float = 0.0, time_sec: float = -1.0, sky_blend: Dictionary = {}) -> Dictionary:
	var tsec: float
	if is_finite(time_sec) and time_sec >= 0.0:
		tsec = time_sec
	else:
		tsec = float(posmod(minute, 14400)) * 0.25
	var wlen: float = wind_vec.length()
	var wdir: Vector2 = Vector2(1.0, 0.0) if wlen < 0.001 else wind_vec / wlen
	var wstrength: float = clampf(wlen * 0.35, 0.0, 1.5)
	var angle: float = 0.9
	var dir_b: Vector2 = (wdir * cos(angle) + Vector2(-wdir.y, wdir.x) * sin(angle)).normalized()
	var rain: float = float(weather.get("rain_mm_h", 0.0))
	if not is_finite(rain):
		rain = 0.0
	rain = maxf(0.0, rain)
	var refl: float = 0.0
	var has_planar: float = 0.0
	if planar_tex != null:
		refl = clampf(reflection_strength, 0.0, 1.0) if is_finite(reflection_strength) else 0.0
		has_planar = 1.0 if reflection_strength > 0.0 else 0.0
	var sun_direction: Vector3 = Vector3.UP
	var sun_elevation: float = 1.0
	var overcast_blend: float = 0.0
	var sky_color: Color = Color(0.55, 0.72, 0.90)
	var sunset_color: Color = Color(0.55, 0.72, 0.90)
	var sunset_strength: float = 0.0
	var raw_sun: Variant = sky_blend.get("sun_direction", Vector3.ZERO)
	var sun_ok: bool = false
	if not sky_blend.is_empty() and typeof(raw_sun) == TYPE_VECTOR3:
		var candidate: Vector3 = raw_sun
		if is_finite(candidate.x) and is_finite(candidate.y) and is_finite(candidate.z) and candidate.length() > 0.001:
			sun_ok = true
	if sun_ok:
		sun_direction = (raw_sun as Vector3).normalized()
		var raw_elev: Variant = sky_blend.get("sun_elevation", 0.0)
		if (typeof(raw_elev) == TYPE_FLOAT or typeof(raw_elev) == TYPE_INT) and is_finite(float(raw_elev)):
			sun_elevation = clampf(float(raw_elev), -1.0, 1.0)
		else:
			sun_elevation = sun_direction.y
		var raw_over: Variant = sky_blend.get("overcast_blend", 0.0)
		if (typeof(raw_over) == TYPE_FLOAT or typeof(raw_over) == TYPE_INT) and is_finite(float(raw_over)):
			overcast_blend = clampf(float(raw_over), 0.0, 1.0)
		else:
			overcast_blend = 0.0
		var horizon_map: Dictionary = {
			"DAWN": Color(0.92, 0.62, 0.42),
			"DAY": Color(0.46, 0.72, 0.96),
			"DUSK": Color(0.88, 0.50, 0.34),
			"NIGHT": Color(0.06, 0.10, 0.22),
			"OVERCAST": Color(0.62, 0.66, 0.72),
		}
		var zenith_map: Dictionary = {
			"DAWN": Color(0.16, 0.30, 0.62),
			"DAY": Color(0.08, 0.36, 0.86),
			"DUSK": Color(0.14, 0.22, 0.52),
			"NIGHT": Color(0.02, 0.04, 0.12),
			"OVERCAST": Color(0.42, 0.48, 0.56),
		}
		var preset_names: Array[String] = ["DAWN", "DAY", "DUSK", "NIGHT", "OVERCAST"]
		var raw_weights: Variant = sky_blend.get("weights", {})
		var weights_ok: bool = typeof(raw_weights) == TYPE_DICTIONARY
		var weight_sum: float = 0.0
		var horizon: Color = Color(0.46, 0.72, 0.96)
		var zenith: Color = Color(0.08, 0.36, 0.86)
		if weights_ok:
			var weights: Dictionary = raw_weights
			for pname: String in preset_names:
				var wval: Variant = weights.get(pname, 0.0)
				if not ((typeof(wval) == TYPE_FLOAT or typeof(wval) == TYPE_INT) and is_finite(float(wval))):
					weights_ok = false
					break
				weight_sum += float(wval)
			if weights_ok and weight_sum > 0.0:
				horizon = Color(0.0, 0.0, 0.0)
				zenith = Color(0.0, 0.0, 0.0)
				for pname: String in preset_names:
					var wv: float = float(weights.get(pname, 0.0))
					horizon += (horizon_map.get(pname, Color(0.46, 0.72, 0.96)) as Color) * wv
					zenith += (zenith_map.get(pname, Color(0.08, 0.36, 0.86)) as Color) * wv
		if not (weights_ok and weight_sum > 0.0):
			var raw_pa: Variant = sky_blend.get("preset_a", "DAY")
			var preset_a: String = raw_pa if typeof(raw_pa) == TYPE_STRING else "DAY"
			var raw_pb: Variant = sky_blend.get("preset_b", preset_a)
			var preset_b: String = raw_pb if typeof(raw_pb) == TYPE_STRING else preset_a
			var raw_blend: Variant = sky_blend.get("blend", 0.0)
			var blend: float = clampf(float(raw_blend), 0.0, 1.0) if (typeof(raw_blend) == TYPE_FLOAT or typeof(raw_blend) == TYPE_INT) and is_finite(float(raw_blend)) else 0.0
			var horizon_a: Color = horizon_map.get(preset_a, Color(0.46, 0.72, 0.96))
			var horizon_b: Color = horizon_map.get(preset_b, Color(0.46, 0.72, 0.96))
			var zenith_a: Color = zenith_map.get(preset_a, Color(0.08, 0.36, 0.86))
			var zenith_b: Color = zenith_map.get(preset_b, Color(0.08, 0.36, 0.86))
			horizon = horizon_a.lerp(horizon_b, blend)
			zenith = zenith_a.lerp(zenith_b, blend)
			horizon = horizon.lerp(Color(0.62, 0.66, 0.72), overcast_blend)
			zenith = zenith.lerp(Color(0.42, 0.48, 0.56), overcast_blend)
		# 섞인 구름 색은 낮 것이다. 해가 진 만큼 덜어 내야 흐린 밤의 수면이 낮처럼 밝지 않다
		var dim: float = lerpf(0.14, 1.0, smoothstep(-0.30, 0.0, sun_elevation))
		# 흐림 값은 천천히 바뀌고 weights는 바로 바뀐다. 색에 실제로 섞인 만큼만 덜어야 음수나 낮 밝기가 안 나온다
		var mixed_gray: float = overcast_blend
		if weights_ok and weight_sum > 0.0:
			mixed_gray = clampf(float((raw_weights as Dictionary).get("OVERCAST", 0.0)), 0.0, 1.0)
		sky_color = horizon.lerp(zenith, 0.5) - Color(0.52, 0.57, 0.64) * (mixed_gray * (1.0 - dim))
		sky_color = Color(maxf(sky_color.r, 0.0), maxf(sky_color.g, 0.0), maxf(sky_color.b, 0.0), 1.0)
		sunset_color = horizon.lerp(Color(1.0, 0.42, 0.16), 0.65)
		sunset_strength = clampf(clampf(1.0 - absf(sun_elevation) / 0.35, 0.0, 1.0) * (1.0 - overcast_blend), 0.0, 1.0)
	return {
		"time_sec": tsec,
		"tide_y": Water.tide_height(minute),
		"wet_y": Water.wet_level(weather),
		"wind_dir": wdir,
		"wind_strength": wstrength,
		"wind_dir_a": wdir,
		"wind_dir_b": dir_b,
		"wind_speed": clampf(wlen * 6.0, 0.0, 30.0),
		"wave_strength": clampf(0.05 + wstrength * 0.55, 0.05, 0.85),
		"wave_speed_a": 0.35 + wstrength * 0.4,
		"wave_speed_b": 0.25 + wstrength * 0.35,
		"foam_strength": clampf(wstrength * 0.45 + rain * 0.01, 0.0, 1.0),
		"rain_mm_h": rain,
		"has_planar_reflection": has_planar,
		"reflection_strength": refl,
		"sky_color": sky_color,
		"sun_direction": sun_direction,
		"sun_elevation": sun_elevation,
		"sunset_color": sunset_color,
		"sunset_strength": sunset_strength,
		"overcast_blend": overcast_blend,
		"shallow_color": Color(0.14, 0.48, 0.50),
		"deep_color": Color(0.03, 0.14, 0.24),
	}

static func _get_or_make_layer(layers: Dictionary, kind: String) -> Dictionary:
	if not layers.has(kind):
		layers[kind] = {
			"vertices": PackedVector3Array(),
			"normals": PackedVector3Array(),
			"uvs": PackedVector2Array(),
			"uv2s": PackedVector2Array(),
			"colors": PackedColorArray(),
			"indices": PackedInt32Array(),
			"custom": [],
		}
	return layers[kind]

static func _append_cell_quad(layers: Dictionary, kind: String, gx: int, gz: int, cx0: float, cx1: float, cz0: float, cz1: float, surf: float, flow: Vector2, minute: int, weather: Dictionary, waterways: Dictionary) -> void:
	var layer: Dictionary = _get_or_make_layer(layers, kind)
	var verts: PackedVector3Array = layer["vertices"]
	var normals: PackedVector3Array = layer["normals"]
	var uvs: PackedVector2Array = layer["uvs"]
	var uv2s: PackedVector2Array = layer["uv2s"]
	var colors: PackedColorArray = layer["colors"]
	var indices: PackedInt32Array = layer["indices"]
	var base: int = verts.size()
	var corner_grid: Array = [[gx, gz], [gx + 1, gz], [gx + 1, gz + 1], [gx, gz + 1]]
	var corner_xz: Array = [[cx0, cz0], [cx1, cz0], [cx1, cz1], [cx0, cz1]]
	var flen: float = flow.length()
	for i: int in range(4):
		var cg: Array = corner_grid[i]
		var xz: Array = corner_xz[i]
		var y: float
		var ground: float
		if Water.unified:
			var profile: Color = Water.corner_profile(int(cg[0]), int(cg[1]), waterways, {"kind": kind, "fixed": surf})
			if profile.r <= Water.NO_LEVEL and (int(profile.a) & 3) == 0:  # 둘레에 물 몸이 없으면 받은 수면
				profile.r = surf
			y = Water.profile_level(profile, Water.tide_height(minute), Water.wet_level(weather))
			(layer["custom"] as Array).append_array([profile.r, profile.g, profile.b, profile.a])
			ground = profile.b
		else:
			# 고인 물(바다, 호수)은 그 칸의 수면 그대로, 흐르는 물만 모서리를 이웃과 고른다
			y = surf if kind == "OCEAN" or kind == "LAKE" else Water.corner_level(int(cg[0]), int(cg[1]), surf, minute, weather, waterways)
			ground = Water.corner_ground(int(cg[0]), int(cg[1]), waterways)
		var d: float = maxf(0.0, y - ground)
		var p: Vector3 = Vector3(float(xz[0]), y, float(xz[1]))
		verts.append(p)
		normals.append(Vector3.UP)
		uvs.append(flow)
		uv2s.append(Vector2(d, flen))
		colors.append(Color(flow.x, flow.y, d, planar_corner(int(cg[0]), int(cg[1]), kind, waterways)))
	indices.append(base)
	indices.append(base + 1)
	indices.append(base + 2)
	indices.append(base)
	indices.append(base + 2)
	indices.append(base + 3)
	layer["vertices"] = verts
	layer["normals"] = normals
	layer["uvs"] = uvs
	layer["uv2s"] = uv2s
	layer["colors"] = colors
	layer["indices"] = indices

## 평면 반사는 호수와 습지에만 있다. 바다나 강 칸에 닿는 모서리는 0: 셰이더가 여기서부터 풀어 경계가 곧은 변으로 안 선다
static func planar_corner(gx: int, gz: int, kind: String, waterways: Dictionary) -> float:
	if kind != "LAKE" and kind != "WETLAND":
		return 1.0
	var n: int = int(waterways.get("size", 128))
	for dz: int in [-1, 0]:
		for dx: int in [-1, 0]:
			var x: int = gx + dx
			var z: int = gz + dz
			if x < 0 or z < 0 or x >= n or z >= n:
				continue
			var other: String = String(Water.cell_body(z * n + x, waterways).get("kind", ""))
			if other == "OCEAN" or other == "RIVER":
				return 0.0
	return 1.0

static func build_chunk_water_data(chunk_coord: Vector2i, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	var n: int = int(waterways.get("size", 128))
	var cs: float = float(waterways.get("cell_size", DEFAULT_CELL_SIZE))
	if n <= 0 or cs <= 0.0 or not is_finite(cs):
		return {"chunk_coord": chunk_coord, "layers": {}, "total_cells": 0, "river_cells": 0, "surface_levels": {}}
	var half: float = float(n) * cs * 0.5
	var x0: float = -1024.0 + float(chunk_coord.x) * CHUNK_SIZE
	var x1: float = x0 + CHUNK_SIZE
	var z0: float = -1024.0 + float(chunk_coord.y) * CHUNK_SIZE
	var z1: float = z0 + CHUNK_SIZE
	var layers: Dictionary = {}
	var levels: Dictionary = {}
	var total: int = 0
	var river_count: int = 0
	for gz: int in range(n):
		var cz0: float = -half + float(gz) * cs
		var cz1: float = cz0 + cs
		if cz1 <= z0 or cz0 >= z1:
			continue
		for gx: int in range(n):
			var cx0: float = -half + float(gx) * cs
			var cx1: float = cx0 + cs
			if cx1 <= x0 or cx0 >= x1:
				continue
			var cid: int = gz * n + gx
			var res: Dictionary = Water.water_at_cell(cid, minute, weather, waterways)
			var kind: String = String(res.get("kind", "DRY"))
			if Water.unified:
				var body: Dictionary = Water.cell_body(cid, waterways)
				if kind == "OCEAN" or kind == "LAKE" or kind == "RIVER" or kind == "WETLAND":
					var surf: float = float(res.get("surface_y", 0.0))
					if kind == "RIVER":
						river_count += 1
					total += 1
					levels[cid] = surf
				if not body.is_empty():
					_append_cell_quad(layers, String(body["kind"]), gx, gz, cx0, cx1, cz0, cz1, float(body["fixed"]), res.get("flow", Vector2.ZERO), minute, weather, waterways)
			else:
				if kind == "OCEAN" or kind == "LAKE" or kind == "RIVER" or kind == "WETLAND":
					var surf: float = float(res.get("surface_y", 0.0))
					var flow: Vector2 = res.get("flow", Vector2.ZERO)
					if kind == "RIVER":
						river_count += 1
					total += 1
					levels[cid] = surf
					_append_cell_quad(layers, kind, gx, gz, cx0, cx1, cz0, cz1, surf, flow, minute, weather, waterways)
				else:
					var shore: Dictionary = Water.shore_water(cid, minute, weather, waterways)
					if not shore.is_empty():
						var skind: String = String(shore.get("kind", ""))
						if skind == "OCEAN" or skind == "LAKE" or skind == "RIVER" or skind == "WETLAND":
							var ssurf: float = float(shore.get("surface_y", 0.0))
							_append_cell_quad(layers, skind, gx, gz, cx0, cx1, cz0, cz1, ssurf, Vector2.ZERO, minute, weather, waterways)
	return {"chunk_coord": chunk_coord, "layers": layers, "total_cells": total, "river_cells": river_count, "surface_levels": levels}

static var ssr_steps := 20  # 화면 공간 반사의 걸음 수(화질에 따라 main_reflection_fx 가 정한다)
static var ssr_steps_low := 10  # LOW 에서 0 으로 두면 끈다
var _planar_tex: Texture2D = null

var _planar_strength: float = 0.0

func get_material_for_kind(kind: String) -> ShaderMaterial:
	if _materials.has(kind):
		return _materials[kind]
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = WaterShader
	_materials[kind] = mat
	var source: ShaderMaterial = null
	var fallback_source: ShaderMaterial = null
	for existing_kind: String in _materials.keys():
		if existing_kind == kind:
			continue
		var existing: ShaderMaterial = _materials[existing_kind]
		if existing == null:
			continue
		if fallback_source == null:
			fallback_source = existing
		if existing_kind == "LAKE" or existing_kind == "WETLAND":
			source = existing
			break
	if source == null:
		source = fallback_source
	if source == null:
		var base: Dictionary = compute_shader_params(0, {}, Vector2(1.0, 0.3), null, 0.0, -1.0)
		apply_params(base, null)
		return mat
	var source_params: Dictionary = {}
	var param_names: Array[String] = ["tide_level", "wet_level", "time_sec", "wind_dir", "wind_strength", "wind_dir_a", "wind_dir_b", "wave_speed_a", "wave_speed_b", "wave_strength", "foam_strength", "rain_mm_h", "sky_color", "sun_direction", "shallow_color", "deep_color", "has_planar_reflection", "reflection_strength"]
	for param_name: String in param_names:
		var param_value: Variant = source.get_shader_parameter(param_name)
		if param_value != null:
			source_params[param_name] = param_value
	if _planar_tex != null and is_instance_valid(_planar_tex) and _planar_strength > 0.0:
		source_params["has_planar_reflection"] = 1.0
		source_params["reflection_strength"] = _planar_strength
		apply_params(source_params, _planar_tex)
	else:  # 그림이 없으면 옛 재질에서 복사한 값이 비친 그림을 다시 켜지 않게 한다
		source_params["has_planar_reflection"] = 0.0
		source_params["reflection_strength"] = 0.0
		apply_params(source_params, null)
	# 셰이더에는 노을 세기가 없고 섞은 해 색만 있다. 그 색을 그대로 옮긴다
	var offset_names: Array[String] = ["wave_offset_a", "wave_offset_b", "sun_color", "overcast_blend", "tide_level", "wet_level"]  # 물때 값은 apply_params 가 tide_y 로만 받는다
	for offset_name: String in offset_names:
		var offset_value: Variant = source.get_shader_parameter(offset_name)
		if offset_value != null:
			mat.set_shader_parameter(offset_name, offset_value)
	return mat

func apply_params(params: Dictionary, planar_tex: Texture2D = null) -> void:
	if params.has("tide_y") and params.has("wet_y"):
		for level_mat: ShaderMaterial in _materials.values():
			level_mat.set_shader_parameter("tide_level", params["tide_y"])
			level_mat.set_shader_parameter("wet_level", params["wet_y"])
	if planar_tex != null:
		var raw_strength: float = float(params.get("reflection_strength", 0.0))
		var clean_strength: float = clampf(raw_strength, 0.0, 1.0) if is_finite(raw_strength) else 0.0
		var raw_has: float = float(params.get("has_planar_reflection", 1.0 if clean_strength > 0.0 else 0.0))
		if is_finite(raw_has) and raw_has > 0.0 and clean_strength > 0.0:
			_planar_tex = planar_tex
			_planar_strength = clean_strength
		else:
			_planar_tex = null
			_planar_strength = 0.0
	else:
		if _planar_tex != null and not is_instance_valid(_planar_tex):
			_planar_tex = null
			_planar_strength = 0.0
	var active_tex: Texture2D = _planar_tex if _planar_tex != null and _planar_strength > 0.0 else null
	var has_refl: float
	var refl_strength: float
	if active_tex != null:
		has_refl = 1.0
		refl_strength = _planar_strength
	else:
		var raw_has_fallback: float = float(params.get("has_planar_reflection", 0.0))
		has_refl = raw_has_fallback if is_finite(raw_has_fallback) else 0.0
		var raw_refl_fallback: float = float(params.get("reflection_strength", 0.0))
		refl_strength = raw_refl_fallback if is_finite(raw_refl_fallback) else 0.0
	var raw_sun_clean: Variant = params.get("sun_direction", Vector3.UP)
	var sun_direction_clean: Vector3 = Vector3.UP
	if typeof(raw_sun_clean) == TYPE_VECTOR3:
		var sun_candidate: Vector3 = raw_sun_clean
		if is_finite(sun_candidate.x) and is_finite(sun_candidate.y) and is_finite(sun_candidate.z) and sun_candidate.length() > 0.001:
			sun_direction_clean = sun_candidate.normalized()
	var raw_sunset_clean: Variant = params.get("sunset_color", Color(0.55, 0.72, 0.90))
	var sunset_color_clean: Color
	if typeof(raw_sunset_clean) == TYPE_COLOR:
		sunset_color_clean = raw_sunset_clean
	else:
		var raw_sky_clean: Variant = params.get("sky_color", Color(0.55, 0.72, 0.90))
		sunset_color_clean = raw_sky_clean if typeof(raw_sky_clean) == TYPE_COLOR else Color(0.55, 0.72, 0.90)
	var raw_strength_clean: Variant = params.get("sunset_strength", 0.0)
	var sunset_strength_clean: float = clampf(float(raw_strength_clean), 0.0, 1.0) if (typeof(raw_strength_clean) == TYPE_FLOAT or typeof(raw_strength_clean) == TYPE_INT) and is_finite(float(raw_strength_clean)) else 0.0
	var rain_raw: float = float(params.get("rain_mm_h", 0.0))
	var rain_clean: float = clampf(rain_raw, 0.0, 50.0) if is_finite(rain_raw) else 0.0
	var texs: Dictionary = get_shared_normal_textures()
	for key: String in _materials.keys():
		var mat: ShaderMaterial = _materials[key]
		var is_calm: bool = key == "LAKE" or key == "WETLAND"
		mat.set_shader_parameter("time_sec", float(params.get("time_sec", 0.0)))
		mat.set_shader_parameter("wind_dir", params.get("wind_dir", Vector2(1.0, 0.0)))
		mat.set_shader_parameter("wind_strength", float(params.get("wind_strength", 0.25)))
		mat.set_shader_parameter("wind_dir_a", params.get("wind_dir_a", Vector2(1.0, 0.0)))
		mat.set_shader_parameter("wind_dir_b", params.get("wind_dir_b", Vector2(0.6, 0.8)))
		mat.set_shader_parameter("wave_speed_a", float(params.get("wave_speed_a", 0.4)))
		mat.set_shader_parameter("wave_speed_b", float(params.get("wave_speed_b", 0.3)))
		mat.set_shader_parameter("wave_strength", float(params.get("wave_strength", 0.25)))
		mat.set_shader_parameter("foam_strength", float(params.get("foam_strength", 0.5)))
		mat.set_shader_parameter("rain_mm_h", rain_clean)
		if params.has("overcast_blend"):
			mat.set_shader_parameter("overcast_blend", clampf(float(params["overcast_blend"]), 0.0, 1.0))
		# 밀려오는 파도 줄은 바다에만 있다. 강과 호수에 그리면 얕은 곳이 흰 고리로 덮인다
		mat.set_shader_parameter("ssr_steps", ssr_steps)
		mat.set_shader_parameter("surf_on", 1.0 if key == "OCEAN" else 0.0)
		mat.set_shader_parameter("shore_foam", 0.12 if is_calm else 1.0)
		mat.set_shader_parameter("sky_color", params.get("sky_color", Color(0.55, 0.72, 0.90)))
		mat.set_shader_parameter("sun_direction", sun_direction_clean)
		mat.set_shader_parameter("sunset_color", sunset_color_clean)
		mat.set_shader_parameter("sunset_strength", sunset_strength_clean)
		# 해 반짝임: 낮게 걸린 해에서는 노을빛. 한낮(세기 0)은 셰이더 기본색 그대로
		if params.has("sunset_strength"):
			mat.set_shader_parameter("sun_color", SUN_COLOR.lerp(sunset_color_clean, sunset_strength_clean))
		mat.set_shader_parameter("shallow_color", params.get("shallow_color", Color(0.14, 0.48, 0.50)))
		mat.set_shader_parameter("deep_color", params.get("deep_color", Color(0.03, 0.14, 0.24)))
		mat.set_shader_parameter("wave_normal_a", texs.get("wave_normal_a"))
		mat.set_shader_parameter("wave_normal_b", texs.get("wave_normal_b"))
		if is_calm:
			mat.set_shader_parameter("has_planar_reflection", has_refl)
			mat.set_shader_parameter("reflection_strength", refl_strength)
			if active_tex != null:
				mat.set_shader_parameter("planar_reflection_tex", active_tex)
		else:
			mat.set_shader_parameter("has_planar_reflection", 0.0)
			mat.set_shader_parameter("reflection_strength", 0.0)

func attach_chunk(parent: Node3D, chunk_coord: Vector2i, minute: int, weather: Dictionary, waterways: Dictionary, planar_tex: Texture2D = null, reflection_strength: float = 0.0, time_sec: float = -1.0) -> Node3D:
	var had_chunks: bool = not _attached.is_empty()
	var had_live_params: bool = false
	if _planar_tex != null and is_instance_valid(_planar_tex) and _planar_strength > 0.0:
		had_live_params = true
	var base_params: Dictionary = compute_shader_params(0, {}, Vector2(1.0, 0.3), null, 0.0, -1.0)
	var numeric_names: Array[String] = ["time_sec", "wind_strength", "wave_speed_a", "wave_speed_b", "wave_strength", "foam_strength", "rain_mm_h", "sunset_strength", "has_planar_reflection", "reflection_strength"]
	var vector_names: Array[String] = ["wind_dir", "wind_dir_a", "wind_dir_b"]
	for existing_kind: String in _materials.keys():
		var existing: ShaderMaterial = _materials[existing_kind]
		if existing == null:
			continue
		for param_name: String in numeric_names:
			var existing_value: Variant = existing.get_shader_parameter(param_name)
			var base_value: Variant = base_params.get(param_name, null)
			if (existing_value is float or existing_value is int) and (base_value is float or base_value is int) and absf(float(existing_value) - float(base_value)) > 0.001:
				had_live_params = true
				break
		if had_live_params:
			break
		for vector_name: String in vector_names:
			var existing_vector: Variant = existing.get_shader_parameter(vector_name)
			var base_vector: Variant = base_params.get(vector_name, null)
			if existing_vector is Vector2 and base_vector is Vector2 and (existing_vector as Vector2).distance_to(base_vector as Vector2) > 0.001:
				had_live_params = true
				break
		if had_live_params:
			break
	var has_explicit_params: bool = planar_tex != null or reflection_strength > 0.0 or (is_finite(time_sec) and time_sec >= 0.0)
	if _attached.has(chunk_coord):
		detach_chunk(chunk_coord)
	var data: Dictionary = build_chunk_water_data(chunk_coord, minute, weather, waterways)
	var sensitive: bool = (data["layers"] as Dictionary).is_empty() or (data["layers"] as Dictionary).has("OCEAN") or (data["layers"] as Dictionary).has("WETLAND") or _tidal_chunk(chunk_coord, waterways)  # 뒤의 것: 지금은 말라도 잠길 수 있는 칸
	_baked[chunk_coord] = {"parent": parent, "tide": Water.tide_height(minute), "wet": _wet_level(weather), "sensitive": sensitive}
	var has_drawable_layer: bool = false
	for kind: String in (data["layers"] as Dictionary).keys():
		var layer: Dictionary = (data["layers"] as Dictionary)[kind]
		var layer_verts: PackedVector3Array = layer.get("vertices", PackedVector3Array())
		if not layer_verts.is_empty():
			has_drawable_layer = true
			break
	if not has_drawable_layer:
		return null
	var params: Dictionary = compute_shader_params(minute, weather, Vector2(1.0, 0.3), planar_tex, reflection_strength, time_sec)
	var root: Node3D = Node3D.new()
	root.name = "Water_%d_%d" % [chunk_coord.x, chunk_coord.y]
	parent.add_child(root)
	for kind: String in (data["layers"] as Dictionary).keys():
		var layer: Dictionary = (data["layers"] as Dictionary)[kind]
		var mesh: ArrayMesh = ArrayMesh.new()
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = layer["vertices"]
		arrays[Mesh.ARRAY_NORMAL] = layer["normals"]
		arrays[Mesh.ARRAY_TEX_UV] = layer["uvs"]
		arrays[Mesh.ARRAY_TEX_UV2] = layer["uv2s"]
		arrays[Mesh.ARRAY_COLOR] = layer["colors"]
		arrays[Mesh.ARRAY_INDEX] = layer["indices"]
		if Water.unified:
			arrays[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array(layer["custom"])
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			mesh.custom_aabb = mesh.get_aabb().grow(2.0)
		else:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var inst: MeshInstance3D = MeshInstance3D.new()
		inst.name = "Water_" + kind
		inst.mesh = mesh
		inst.material_override = get_material_for_kind(kind)
		inst.layers = 1 << 19
		root.add_child(inst)
	_attached[chunk_coord] = root
	if has_explicit_params or (not had_chunks and not had_live_params):
		apply_params(params, planar_tex)
	return root

static func _tidal_chunk(chunk_coord: Vector2i, waterways: Dictionary) -> bool:
	var n: int = int(waterways.get("size", 128))
	var cs: float = float(waterways.get("cell_size", DEFAULT_CELL_SIZE))
	if n <= 0 or not (cs > 0.0):
		return false
	var half: float = float(n) * cs * 0.5
	var from := Vector2(-1024.0 + float(chunk_coord.x) * CHUNK_SIZE + half, -1024.0 + float(chunk_coord.y) * CHUNK_SIZE + half)
	# 새 물은 모서리 높이와 물가가 옆 칸의 물을 함께 읽는다. 두 칸 바깥까지 본다
	var pad: int = 2 if Water.unified else 0
	for gz: int in range(maxi(0, floori(from.y / cs) - pad), mini(n, ceili((from.y + CHUNK_SIZE) / cs) + pad)):
		for gx: int in range(maxi(0, floori(from.x / cs) - pad), mini(n, ceili((from.x + CHUNK_SIZE) / cs) + pad)):
			for key: String in ["ocean_mask", "coast_mask", "wetland_mask", "intertidal_mask"]:
				var mask: PackedByteArray = waterways.get(key, PackedByteArray())
				if gz * n + gx < mask.size() and mask[gz * n + gx] == 1:
					return true
	return false

static func _wet_level(weather: Dictionary) -> float:
	var rain: float = float(weather.get("rain_mm_h", 0.0))
	return 0.25 + clampf(maxf(0.0, rain) * 0.015, 0.0, 0.35) if is_finite(rain) else 0.25

## 물때나 비로 수위가 threshold_m 넘게 달라진 청크를 한 번에 하나만 다시 붙인다
func refresh_tide(parent: Node3D, minute: int, weather: Dictionary, waterways: Dictionary, threshold_m: float = 0.12) -> Dictionary:
	if parent == null or not is_instance_valid(parent) or not waterways.has("size"):
		return {"ok": false, "refreshed": false, "chunks": 0, "delta_m": 0.0}
	# 조각을 다시 굽지 않는다. 공유 값만 올리면 모든 조각이 같은 순간에 따라온다
	var tide: float = Water.tide_height(minute)
	if Water.unified:
		var wet: float = Water.wet_level(weather)
		for mat: ShaderMaterial in _materials.values():
			mat.set_shader_parameter("tide_level", tide)
			mat.set_shader_parameter("wet_level", wet)
		return {"ok": true, "refreshed": false, "chunks": 0, "delta_m": 0.0}
	var wet: float = _wet_level(weather)
	var worst: float = 0.0
	var worst_key: Variant = null
	for key: Vector2i in _baked.keys():
		var row: Dictionary = _baked[key]
		if not bool(row["sensitive"]) or row["parent"] != parent:
			continue
		var delta: float = maxf(absf(tide - float(row["tide"])), absf(wet - float(row["wet"])))
		if delta > worst:
			worst = delta
			worst_key = key
	if worst_key == null or worst <= threshold_m:
		return {"ok": true, "refreshed": false, "chunks": 0, "delta_m": worst}
	attach_chunk(parent, worst_key, minute, weather, waterways)
	return {"ok": true, "refreshed": true, "chunks": 1, "delta_m": worst}

func detach_chunk(chunk_coord: Vector2i) -> bool:
	_baked.erase(chunk_coord)
	if not _attached.has(chunk_coord):
		return false
	var node: Node3D = _attached[chunk_coord]
	_attached.erase(chunk_coord)
	if is_instance_valid(node):
		node.free()
	return true

func clear_all() -> void:
	for key: Vector2i in _attached.keys():
		var node: Node3D = _attached[key]
		if is_instance_valid(node):
			node.free()
	_attached.clear()
	_baked.clear()
	_materials.clear()
	_planar_tex = null
	_planar_strength = 0.0

func get_loaded_chunk_count() -> int:
	return _attached.size()

func get_loaded_chunks() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for key: Vector2i in _attached.keys():
		out.append(key)
	return out

func get_material_count() -> int:
	return _materials.size()

func clear_planar_reflection() -> void:
	_planar_tex = null
	_planar_strength = 0.0
	for key: String in _materials.keys():
		var mat: ShaderMaterial = _materials[key]
		mat.set_shader_parameter("has_planar_reflection", 0.0)
		mat.set_shader_parameter("reflection_strength", 0.0)
		mat.set_shader_parameter("planar_reflection_tex", null)

static func sky_reflection_color(reflection_dir: Vector3, params: Dictionary) -> Color:
	var raw_sky: Variant = params.get("sky_color", Color(0.55, 0.72, 0.90))
	var sky_color: Color = raw_sky if typeof(raw_sky) == TYPE_COLOR else Color(0.55, 0.72, 0.90)
	var raw_sunset: Variant = params.get("sunset_color", sky_color)
	var sunset_color: Color = raw_sunset if typeof(raw_sunset) == TYPE_COLOR else sky_color
	var raw_strength: Variant = params.get("sunset_strength", 0.0)
	var strength: float = clampf(float(raw_strength), 0.0, 1.0) if (typeof(raw_strength) == TYPE_FLOAT or typeof(raw_strength) == TYPE_INT) and is_finite(float(raw_strength)) else 0.0
	var raw_sun: Variant = params.get("sun_direction", Vector3.UP)
	var sun_direction: Vector3 = Vector3.UP
	if typeof(raw_sun) == TYPE_VECTOR3:
		var candidate: Vector3 = raw_sun
		if is_finite(candidate.x) and is_finite(candidate.y) and is_finite(candidate.z) and candidate.length() > 0.001:
			sun_direction = candidate.normalized()
	if not (is_finite(reflection_dir.x) and is_finite(reflection_dir.y) and is_finite(reflection_dir.z)) or reflection_dir.length() <= 0.001:
		return sky_color
	var nd: Vector3 = reflection_dir.normalized()
	var dot_value: float = clampf(nd.dot(sun_direction), -1.0, 1.0)
	var t: float = clampf(pow(maxf((dot_value + 1.0) * 0.5, 0.0), 3.0) * strength, 0.0, 1.0)
	return sky_color.lerp(sunset_color, t)
