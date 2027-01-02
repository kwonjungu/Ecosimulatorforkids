# 들꽃(01-02). 꽃 모델이 실제 10월 들꽃이 되면서 한 무리가 30~50cm 로 커졌다: 수를 3분의 1로 줄이고 몇 m 씩 무리 지운다.
# 흩뿌림은 난수 하나를 차례로 나눠 쓴다(scatter.gd). 규칙표에서 줄이면 뒤의 나무와 바위 자리가 모두 바뀌므로 다 놓은 뒤에 솎는다.
# 종류 이름은 옛것이다: white 구절초, daisy 닭의장풀, buttercup 산국, bell 개망초, blue 쑥부쟁이, mixed 개여뀌
extends RefCounted

const Patches := preload("res://world/scatter_patches.gd")
const Region := preload("res://world/region.gd")
const KINDS: PackedStringArray = Patches.FLOWERS
const DRIFT := 0.42  # 이보다 짙은 자리에만 난다(땅의 1할 남짓)
const SLOPE := 0.8
## 능선의 마른 틈에는 구절초와 산국이 드문드문
const RIDGE: PackedStringArray = ["flower_white", "flower_buttercup"]
## 우포: 덮개마다 나는 꽃. 4 풀밭, 7 둑, 8 마을, 10 밭
const COVERS: Dictionary = {4: ["flower_mixed", "flower_daisy"], 7: ["flower_blue", "flower_bell", "flower_mixed"], 8: ["flower_buttercup", "flower_bell"], 10: ["flower_buttercup", "flower_mixed", "flower_blue"]}


## 꽃마다 따로 노는 무리 자리
static func in_drift(kind: String, xz: Vector2, seed_value: int) -> bool:
	return Patches._make_noise(seed_value + 707 + KINDS.find(kind) * 31, 1.0 / 11.0).get_noise_2d(xz.x, xz.y) > DRIFT


static func _rng(chunk: Vector2i, seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed_value) * 7919 + chunk.x * 4099 + chunk.y * 257 + 77
	return rng


## 강화도(섬 모양 2): 풀밭의 꽃을 솎아 무리 지우고 능선의 꽃을 더한다
static func dress(world: Object, chunk: Vector2i, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	var rng: RandomNumberGenerator = _rng(chunk, seed_value)
	for kind: String in KINDS:
		if not result.has(kind):
			continue
		var out: Array = []
		for old: Dictionary in result[kind]:
			var at: Vector3 = (old["xform"] as Transform3D).origin
			var xz := Vector2(at.x, at.z)
			if not in_drift(kind, xz, seed_value):
				continue
			_add(world, out, assets[kind], xz, rng)
			# 둘레에 하나 더: 외톨이로 서 있지 않는다
			var side: Vector2 = xz + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.5, 1.3)
			if _inside(chunk, side) and absf(float(world.call("height_at", side)) - float(world.call("height_at", xz))) < 0.15 and not _kept(keep, side):
				_add(world, out, assets[kind], side, rng)
		result[kind] = out
	var corner := Vector2(-1024.0, -1024.0) + Vector2(chunk) * 64.0
	for i: int in 36:
		var xz: Vector2 = corner + Vector2(rng.randf(), rng.randf()) * 64.0
		var kind: String = RIDGE[i % RIDGE.size()]
		if assets.has(kind) and in_drift(kind, xz, seed_value) and String(world.call("biome_at", xz)) == "RIDGE" and not _kept(keep, xz):
			_group(world, chunk, result, assets, kind, xz, rng)


## 우포(섬 모양 3): 둑과 풀밭, 마을, 밭의 꽃. 논과 물과 길에는 없다
static func dress_region(world: Object, chunk: Vector2i, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	var rng: RandomNumberGenerator = _rng(chunk, seed_value)
	var corner := Vector2(-1024.0, -1024.0) + Vector2(chunk) * 64.0
	for i: int in 130:
		var xz: Vector2 = corner + Vector2(rng.randf(), rng.randf()) * 64.0
		var pick: float = rng.randf()
		var cover: int = Region.cover_at(xz)
		if not COVERS.has(cover) or _kept(keep, xz):
			continue
		var kind: String = COVERS[cover][int(pick * (COVERS[cover] as Array).size())]
		if assets.has(kind) and in_drift(kind, xz, seed_value):
			_group(world, chunk, result, assets, kind, xz, rng, cover)


## 한 무리 1~3포기
static func _group(world: Object, chunk: Vector2i, result: Dictionary, assets: Dictionary, kind: String, xz: Vector2, rng: RandomNumberGenerator, cover: int = -1) -> void:
	var out: Array = result.get(kind, [])
	_add(world, out, assets[kind], xz, rng)
	for i: int in rng.randi_range(0, 2):
		var side: Vector2 = xz + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.5, 1.6)
		if _inside(chunk, side) and (cover < 0 or Region.cover_at(side) == cover):
			_add(world, out, assets[kind], side, rng)
	if not out.is_empty():
		result[kind] = out


static func _add(world: Object, out: Array, variants: Array, xz: Vector2, rng: RandomNumberGenerator) -> void:
	var variant: int = rng.randi_range(0, variants.size() - 1)
	var size: float = rng.randf_range(0.82, 1.18)
	var turn: float = rng.randf() * TAU
	var tint := Color(rng.randf(), rng.randf(), rng.randf(), 0.6)
	var y: float = world.call("height_at", xz)
	var grad := Vector2(float(world.call("height_at", xz + Vector2(1.0, 0.0))) - y, float(world.call("height_at", xz + Vector2(0.0, 1.0))) - y)
	if grad.length() > SLOPE:
		return
	# 줄기는 비탈에서도 거의 곧게 선다
	var lean := Basis(Vector3(-grad.y, 0.0, grad.x).normalized(), atan(grad.length()) * 0.2) if grad.length() > 0.001 else Basis()
	var tall: float = float((variants[variant] as Dictionary).get("height", 0.0))
	out.append({"variant": variant, "xform": Transform3D(lean * Basis(Vector3.UP, turn) * Basis().scaled(Vector3.ONE * size), Vector3(xz.x, y - 0.02 * tall * size - grad.length() * 0.05, xz.y)), "custom": tint})


## 곁포기가 옆 조각으로 넘어가지 않게(조각마다 따로 싣고 내린다)
static func _inside(chunk: Vector2i, xz: Vector2) -> bool:
	return Rect2(Vector2(-1024.0, -1024.0) + Vector2(chunk) * 64.0, Vector2(64.0, 64.0)).has_point(xz)


static func _kept(keep: Array, xz: Vector2) -> bool:
	for rect: Variant in keep:
		if rect is Rect2 and (rect as Rect2).has_point(xz):
			return true
	return false
