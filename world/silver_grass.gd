# 억새(t114): 강화도의 밝은 빈터와 숲 가장자리에 무리로 난다. 자기 난수(Rust BionRegion)로 따로 더해 다른 것의 자리는 그대로다
extends RefCounted

const Woods := preload("res://world/woods2.gd")
const KIND := "silvergrass"
const MOST := 60  # 섬 전체 얼룩 수
const HIGH_TIDE_MIN := 180
const RANGE_M := 260.0  # 산 위에서 은빛이 보여야 한다

static var _kept: Dictionary = {}  # [세계, 씨앗] -> 얼룩 [x, z, 반지름, ...]


## 밝고 마른 풀땅인가. 숲 속, 바닷가, 물속은 아니다
static func fits(world: RefCounted, at: Vector2) -> bool:
	if not (String(world.biome_at(at)) in ["MEADOW", "RIDGE"]):
		return false
	var ways: Variant = world.get("_waterways")
	var edge: PackedByteArray = (ways as Dictionary).get("woods_edge", PackedByteArray()) if ways is Dictionary else PackedByteArray()
	if Woods.edge_at(edge, at) in [Woods.RIPARIAN, Woods.GROVE]:
		return false
	for minute: int in [720, HIGH_TIDE_MIN]:
		if float((world.water_at(at, minute, {}) as Dictionary).get("depth", 0.0)) > 0.0:
			return false
	var h: float = world.height_at(at)
	var slope := Vector2(world.height_at(at + Vector2(1.5, 0)) - world.height_at(at - Vector2(1.5, 0)), world.height_at(at + Vector2(0, 1.5)) - world.height_at(at - Vector2(0, 1.5))) / 3.0
	return h > 0.0 and slope.length() < 0.8


## 섬 전체의 얼룩: 후보를 차례대로 보아 가운데와 둘레 네 곳 가운데 셋 넘게 맞는 곳
static func patches(world: RefCounted, seed_value: int) -> PackedFloat32Array:
	var key: Array = [world.get_instance_id(), seed_value]
	if _kept.has(key):
		return _kept[key]
	var out := PackedFloat32Array()
	if ClassDB.class_exists(&"BionRegion"):
		var all: PackedFloat32Array = ClassDB.instantiate(&"BionRegion").call("silver_patches", seed_value)
		for i: int in range(0, all.size(), 3):
			var at := Vector2(all[i], all[i + 1])
			if not fits(world, at):
				continue
			var ok := 0
			for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				ok += int(fits(world, at + d * all[i + 2]))
			if ok >= 3:
				out.append_array(PackedFloat32Array([all[i], all[i + 1], all[i + 2]]))
				if out.size() >= MOST * 3:
					break
	_kept[key] = out
	return out


static func add(world: RefCounted, chunk: Vector2i, assets: Dictionary, seed_value: int, keep: Array, out: Dictionary) -> void:
	var shapes: int = (assets.get(KIND, []) as Array).size()
	var where: PackedFloat32Array = patches(world, seed_value) if shapes > 0 else PackedFloat32Array()
	if where.is_empty():
		return
	var tufts: PackedFloat32Array = ClassDB.instantiate(&"BionRegion").call("silver_tufts", chunk, seed_value, where)
	var list: Array = []
	for i: int in range(0, tufts.size(), 5):
		var at := Vector2(tufts[i], tufts[i + 1])
		if not fits(world, at) or keep.any(func(r: Rect2) -> bool: return r.grow(0.6).has_point(at)):  # 길과 터는 비운다
			continue
		var s: float = tufts[i + 2]
		var basis := Basis(Vector3.UP, tufts[i + 4]).scaled(Vector3(s, s, s))
		list.append({"variant": mini(int(tufts[i + 3]), shapes - 1), "xform": Transform3D(basis, Vector3(at.x, float(world.height_at(at)) - 0.03, at.y)),
			"custom": Color(fposmod(at.x * 0.37, 1.0), fposmod(at.y * 0.53, 1.0), fposmod((at.x + at.y) * 0.29, 1.0), RANGE_M / 100.0)})
	if not list.is_empty():
		out[KIND] = list
