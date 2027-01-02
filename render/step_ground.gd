# file: render/step_ground.gd
extends RefCounted
# 발밑 땅의 겉모습: sand, mud, grass, dirt, rock.
# 군계 이름은 16m 칸마다 하나라 눈에 보이는 땅과 어긋난다(모래밭인데 "숲"인 칸). 땅 메시가 색을 고르는 계산을 그대로 쓴다.
# 한 번에 땅 정점 하나 값이라, 걸음마다 부르는 데만 쓰고 매 프레임 부르지 않는다.

const Terrain := preload("res://render/terrain_mesh.gd")
const Region := preload("res://world/region.gd")
const LeveePath := preload("res://world/levee_path.gd")
static var trail: Dictionary = {}  # 오솔길이 덮은 0.5m 칸 -> 그 길 띠 마디(사라지면 무효). render/trail_ribbon.gd 가 채운다
static var rocky: float = 0.0  # 마지막으로 물어본 자리에서 돌과 자갈이 차지하는 몫


static func at(world: Object, xz: Vector2) -> String:
	rocky = 0.0
	if is_instance_id_valid(trail.get(Vector2i(floori(xz.x * 2.0), floori(xz.y * 2.0)), 0)):
		return "dirt"
	var ways: Variant = world.get("_waterways")
	var life: Variant = world.get("_biomes")
	if not (ways is Dictionary) or not (life is Dictionary) or not (life as Dictionary).has("biome_ids") or not (ways as Dictionary).has("cell_size"):
		return "sand" if world.has_method("biome_at") and String(world.call("biome_at", xz)) == "BEACH" else "dirt"
	var ids: PackedByteArray = life["biome_ids"]
	var n: int = int(ways["size"])
	var cell: float = float(ways["cell_size"])
	if n < 1 or ids.size() != n * n:
		return "dirt"
	var h: float = float(world.call("height_at", xz))
	var gx: float = float(world.call("height_at", xz + Vector2(1.0, 0.0))) - float(world.call("height_at", xz - Vector2(1.0, 0.0)))
	var gz: float = float(world.call("height_at", xz + Vector2(0.0, 1.0))) - float(world.call("height_at", xz - Vector2(0.0, 1.0)))
	if not is_finite(h) or not is_finite(gx) or not is_finite(gz):
		return "dirt"
	var normal: Vector3 = Vector3(-gx * 0.5, 1.0, -gz * 0.5).normalized()
	var up: float = normal.y
	var slope: float = sqrt(maxf(0.0, 1.0 - up * up))
	var moist: float = 0.5
	var field: Variant = (life as Dictionary).get("moisture", null)
	if field is PackedFloat32Array and (field as PackedFloat32Array).size() == n * n:
		moist = clampf(Terrain.sample_grid_bilinear(field, n, cell, xz), 0.0, 1.0)
	var raw: int = int(ids[clampi(floori((xz.y + 1024.0) / cell), 0, n - 1) * n + clampi(floori((xz.x + 1024.0) / cell), 0, n - 1)])
	if raw == 255:
		return "sand"
	var warp: Vector2 = Terrain._warp_relief_noise(xz)["warp"]
	var ids_here: Vector2i = Terrain.ground_ids(ways, xz, ids, n, cell, warp, raw)
	var c: Color = Terrain.ground_color(xz, slope, moist, h, ids_here.y)
	var mix: Dictionary = Terrain.ground_mix(xz, slope, moist, ids_here.y)
	var moss: float = float(mix.get("moss", 0.0))
	var gravel: float = float(mix.get("gravel", 0.0))
	var region: bool = (ways as Dictionary).has("region")
	if region:  # t103: 동네의 제방·논·길·마당은 땅 메시처럼 4m 덮개의 빛깔을 따른다
		var tint: Array = Region.tint(xz, slope)
		if not tint.is_empty():
			c = tint[0]
			moss = tint[1]
			gravel = tint[2]
	var forest: float = Terrain.forest_share(xz, ids, n, cell, (ways as Dictionary).get("woods_edge", PackedByteArray()))  # 화면의 낙엽 몫과 같은 값
	if ids_here.y == 5 and int((ways as Dictionary).get("shape", 1)) == 2:  # 산등성이의 마루, 부스러기, 숲 낙엽(m80)
		var top: Array = Terrain.ridge_ground(ways["heights"], n, cell, xz, normal, slope, c, gravel, forest)
		c = top[0]
		gravel = top[1]
		forest = top[2]
	var soft: Array = Terrain.soften_ground(ways, xz, slope, moist, h, ids_here.x, true, ids, n, cell, c, moss, gravel)
	var kind: String = kind_of(soft[0], soft[1], soft[2], forest, moist, slope, up, h, inland_at(ways, xz))
	if region:  # 흙길에는 마사토를 입힌다(terrain.gdshader 의 길 몫). 숲 낙엽 밑에서는 옅어진다
		if forest < 0.3 and LeveePath.on_track(xz):  # t118: 둑길은 바퀴 자국 두 줄만 흙이다
			rocky = 0.15
			return "dirt"
		return kind
	var zone: Vector3 = Terrain.ridge_zone(ways, ids, n, cell, xz, warp, normal, slope, h)
	return on_slope(kind, zone, forest, up)


## 낙엽이 덮지 않은 산허리는 셰이더가 마사토 길, 얇은 흙, 바위로 다시 깐다(terrain.gdshader 의 path_g, path_s, path_r)
static func on_slope(kind: String, zone: Vector3, forest: float, up: float) -> String:
	var mtn: float = zone.z * (1.0 - smoothstep(0.30, 0.52, 1.0 - up)) * (1.0 - smoothstep(0.0, 0.6, forest))
	if mtn <= 0.5:
		return kind
	var grit: float = smoothstep(0.30, 0.64, zone.x)
	var soil: float = smoothstep(0.30, 0.64, zone.y) * (1.0 - grit)
	var stone: float = maxf(1.0 - grit - soil, 0.0) + 0.5 * soil
	rocky = mtn * (grit + stone) + (1.0 - mtn) * rocky
	return "rock" if stone > grit + 0.4 * soil else "dirt"


## 셰이더가 UV2.y 에서 읽는 안쪽 몫(경계를 흔드는 잡음은 가운데 값). 섬 1이면 0
static func inland_at(ways: Dictionary, xz: Vector2) -> float:
	var mark: float = Terrain.Woods2.ground_mark(ways, xz, 0.0)
	var share: float = clampf(-mark - 1.0, 0.0, 1.0)
	return smoothstep(0.30, 0.70, share) if mark < -0.75 else share


## 땅 메시의 꼭짓점 값(색, 이끼, 자갈, 숲)을 terrain.gdshader 가 섞는 식으로 가른다. 잔무늬 잡음은 가운데 값
static func kind_of(c: Color, moss: float, gravel: float, forest: float, moist: float, slope: float, up: float, h: float, inland: float) -> String:
	var wet: float = clampf(moist * 0.7 + 0.1, 0.0, 1.0) * (1.0 - 0.8 * inland)
	var grass: float = c.r * (1.0 - 0.75 * forest)
	var dirt: float = c.g + 0.30 * forest * c.r + wet * 0.2 + 0.45 * forest * c.r  # 뒤의 것은 낙엽
	var damp: float = (moss + wet * 0.6 * (1.0 - 0.8 * forest)) * (1.0 - inland)
	var rock: float = c.a + gravel + slope * 0.5
	var all: float = maxf(grass + dirt + c.b + damp + rock, 0.0001)
	rocky = rock / all
	# 젖은 모래에 펄 색이 섞여도 화면에는 모래로 보인다. 모래가 가장 두터우면 진흙보다 먼저다
	if c.b >= maxf(maxf(grass, dirt), maxf(damp, rock)):
		return "sand"
	if (1.0 - smoothstep(1.3, 2.8, h)) * (1.0 - smoothstep(0.30, 0.55, 1.0 - up)) * (1.0 - smoothstep(0.55, 0.85, (grass + c.b) / all)) * (1.0 - inland) > 0.5:
		return "mud"
	var most: float = maxf(maxf(grass, dirt), maxf(c.b, rock))
	if grass == most:
		return "grass"
	return "rock" if rock == most else "dirt"


## t100 전의 판정. 흩뿌림의 난수 차례(나무와 바위 자리)를 지키는 데만 쓴다: world/scatter.gd 의 염습지 풀. 화면과 맞는 판정은 at()
static func before_t100(world: Object, xz: Vector2) -> String:
	rocky = 0.0
	if is_instance_id_valid(trail.get(Vector2i(floori(xz.x * 2.0), floori(xz.y * 2.0)), 0)):
		return "dirt"
	var ways: Variant = world.get("_waterways")
	var life: Variant = world.get("_biomes")
	if not (ways is Dictionary) or not (life is Dictionary) or not (life as Dictionary).has("biome_ids") or not (ways as Dictionary).has("cell_size"):
		return "sand" if world.has_method("biome_at") and String(world.call("biome_at", xz)) == "BEACH" else "dirt"
	var ids: PackedByteArray = life["biome_ids"]
	var n: int = int(ways["size"])
	var cell: float = float(ways["cell_size"])
	if n < 1 or ids.size() != n * n:
		return "dirt"
	var h: float = float(world.call("height_at", xz))
	var gx: float = float(world.call("height_at", xz + Vector2(1.0, 0.0))) - float(world.call("height_at", xz - Vector2(1.0, 0.0)))
	var gz: float = float(world.call("height_at", xz + Vector2(0.0, 1.0))) - float(world.call("height_at", xz - Vector2(0.0, 1.0)))
	if not is_finite(h) or not is_finite(gx) or not is_finite(gz):
		return "dirt"
	var up: float = Vector3(-gx * 0.5, 1.0, -gz * 0.5).normalized().y
	var slope: float = sqrt(maxf(0.0, 1.0 - up * up))
	var moist: float = 0.5
	var field: Variant = (life as Dictionary).get("moisture", null)
	if field is PackedFloat32Array and (field as PackedFloat32Array).size() == n * n:
		moist = clampf(Terrain.sample_grid_bilinear(field, n, cell, xz), 0.0, 1.0)
	var raw: int = int(ids[clampi(floori((xz.y + 1024.0) / cell), 0, n - 1) * n + clampi(floori((xz.x + 1024.0) / cell), 0, n - 1)])
	if raw == 255:
		return "sand"
	var id: int = Terrain.rounded_bid(xz, ids, n, cell, Terrain._warp_relief_noise(xz)["warp"])
	if id == 255:
		id = raw
	var c: Color = Terrain.ground_color(xz, slope, moist, h, id)
	if h < 2.6:
		var shore: Vector2 = Terrain.shore_mix(xz, h, ids, n, cell)
		if shore.y >= 0.0:
			var two: Color = Terrain.ground_color(xz, slope, moist, h, 0).lerp(Terrain.ground_color(xz, slope, moist, h, int(shore.y)), 1.0 - shore.x)
			c = c.lerp(two, 1.0 - smoothstep(2.0, 2.6, h))
	# terrain.gdshader가 층을 섞는 식. 잔무늬 잡음은 가운데 값으로 본다
	var forest: float = Terrain.forest_share(xz, ids, n, cell, (ways as Dictionary).get("woods_edge", PackedByteArray()))  # 화면의 낙엽 몫과 같은 값
	var wet: float = clampf(moist * 0.7 + 0.1, 0.0, 1.0)
	var mix: Dictionary = Terrain.ground_mix(xz, slope, moist, id)
	var grass: float = c.r * (1.0 - 0.75 * forest)
	var dirt: float = c.g + 0.30 * forest * c.r + wet * 0.2 + 0.45 * forest * c.r  # 뒤의 것은 낙엽
	var damp: float = float(mix.get("moss", 0.0)) + wet * 0.6 * (1.0 - 0.8 * forest)
	var rock: float = c.a + float(mix.get("gravel", 0.0)) + slope * 0.5
	var all: float = maxf(grass + dirt + c.b + damp + rock, 0.0001)
	rocky = rock / all
	# 젖은 모래에 펄 색이 섞여도 화면에는 모래로 보인다. 모래가 가장 두터우면 진흙보다 먼저다
	if c.b >= maxf(maxf(grass, dirt), maxf(damp, rock)):
		return "sand"
	if (1.0 - smoothstep(1.3, 2.8, h)) * (1.0 - smoothstep(0.30, 0.55, 1.0 - up)) * (1.0 - smoothstep(0.55, 0.85, (grass + c.b) / all)) > 0.5:
		return "mud"
	var most: float = maxf(maxf(grass, dirt), maxf(c.b, rock))
	if grass == most:
		return "grass"
	return "rock" if rock == most else "dirt"
