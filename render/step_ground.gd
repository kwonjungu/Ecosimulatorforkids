# file: render/step_ground.gd
extends RefCounted
# 발밑 땅의 겉모습: sand, mud, grass, dirt, rock.
# 군계 이름은 16m 칸마다 하나라 눈에 보이는 땅과 어긋난다(모래밭인데 "숲"인 칸). 땅 메시가 색을 고르는 계산을 그대로 쓴다.
# 한 번에 땅 정점 하나 값이라, 걸음마다 부르는 데만 쓰고 매 프레임 부르지 않는다.

const Terrain := preload("res://render/terrain_mesh.gd")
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
