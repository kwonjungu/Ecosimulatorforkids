# 다른 동네(우포)의 흩뿌림: 덮개로 정한다. 계산은 Rust(BionRegion), 결과 꼴은 scatter.gd place() 와 같다
extends RefCounted

const Region := preload("res://world/region.gd")
const Rules := preload("res://world/region_rules.gd")

# t110: 우포 목포제방에서 남쪽 물과 새가 보이게 낸 창 셋. 다 놓은 뒤에 0.9 m 넘는 것만 뺀다(버들은 창 사이에 무리로 남는다).
# 한 줄: 눈 x, z(보는 자리 5 m 뒤: 카메라), 보는 쪽 x, z, 눈에서의 반 폭, 1 m 마다 넓어지는 폭, 길이
const VIEWS: Array = [
	-556.0, -168.0, 0.0, 1.0, 6.0, 0.18, 75.0,
	-519.7, -168.0, 0.0, 1.0, 6.0, 0.18, 75.0,
	-470.0, -169.5, 0.0, 1.0, 6.0, 0.18, 75.0,
]


## 우포의 트인 창에 걸리는 큰 나무 자리인가(흩뿌림 밖에서 심는 것이 묻는다. 셈은 Rust open_view)
static func blocks_view(world: Object, at: Vector2, tall: float, wide: float) -> bool:
	var ways: Variant = world.get("_waterways")
	if not (ways is Dictionary) or int((ways as Dictionary).get("region", 0)) != 3:
		return false
	var item := PackedFloat32Array()
	item.resize(17)
	item[1] = 1.0
	item[10] = at.x
	item[12] = at.y
	var core: Object = ClassDB.instantiate(&"BionRegion")
	return (core.call("open_view", item, PackedFloat32Array([tall]), PackedFloat32Array([wide]), PackedFloat32Array(VIEWS)) as PackedFloat32Array).is_empty()


## 지금 있는 에셋으로 종류를 고른다: [숫자 표, 종류 이름, 종류별 모양 키]
static func table(assets: Dictionary) -> Array:
	var names: Array[String] = []
	var heights: Array = []
	var flat := PackedFloat32Array()
	for row: Array in Rules.rows():
		if int(row[4]) == Rules.GRID and (assets.get(String(row[1]), []) as Array).is_empty():
			row = Rules.OLD_PADDY
		if int(row[4]) == Rules.EDGE and (assets.get("rice", []) as Array).is_empty():
			continue  # 벼가 없으면 옛 풀이 경계까지 덮는다
		var kind: String = String(row[1])
		if (assets.get(kind, []) as Array).is_empty():
			kind = String(row[2])
		if kind == "" or (assets.get(kind, []) as Array).is_empty():
			continue
		if not names.has(kind):
			names.append(kind)
			var tall := PackedFloat32Array()
			for v: Variant in assets[kind]:
				tall.append(float((v as Dictionary).get("height", 0.0)))
			heights.append(tall)
		var small: float = float(row[7])
		var big: float = float(row[8])
		var far: float = float(row[14])
		# 마름과 생이가래 모델이 없을 때의 개구리밥은 잎이 1~2cm 라 안 보인다: 마름 한 포기 크기(반지름 20cm)로 키운다
		if kind == "duckweed" and String(row[1]) != "duckweed":
			var wide: float = 0.0
			for v: Variant in assets[kind]:
				wide = maxf(wide, float((v as Dictionary).get("radius", 0.0)))
			if wide > 0.0:
				big = 0.32 / wide
				small = big * 0.6
				far = maxf(far, 110.0)
		var cap: float = float(row[18])
		if cap > 0.0:  # 가장 큰 모양도 키 한도 안
			var top: float = 0.0
			for h: float in heights[names.find(kind)]:
				top = maxf(top, h)
			if top > 0.0:
				big = minf(big, cap / top)
				small = minf(small, big * 0.7)
		flat.append_array(PackedFloat32Array([row[0], names.find(kind), row[3], row[4], row[5], row[6], small, big, row[9], row[10], row[11], row[12], row[13], far, row[15], row[16], row[17]]))
	return [flat, names, heights]


func place(world: RefCounted, chunk: Vector2i, assets: Dictionary, seed_value: int, keep_out: Array = []) -> Dictionary:
	if not ClassDB.class_exists(&"BionRegion"):
		return {}
	var ways: Variant = world.get("_waterways")
	if not (ways is Dictionary) or not (ways as Dictionary).has("region") or not Region._load(int(ways["region"])):
		return {}
	var surface: PackedFloat32Array = (ways["river_surface"] as PackedFloat32Array).duplicate()
	var lake: PackedByteArray = ways["lake_mask"]
	for i: int in surface.size():
		if lake[i] == 0:
			surface[i] = NAN
	var keep := PackedFloat32Array()
	var rect := Rect2(Vector2(-1024.0, -1024.0) + Vector2(chunk) * 64.0, Vector2(64.0, 64.0))
	for k: Variant in keep_out:
		if k is Rect2 and rect.intersects(k):
			keep.append_array(PackedFloat32Array([k.position.x, k.position.y, k.size.x, k.size.y]))
	var made: Array = table(assets)
	var core: Object = ClassDB.instantiate(&"BionRegion")
	var got: Dictionary = core.call("place", chunk, seed_value, Region._cover, Region._h, surface, made[0], made[2], keep)
	var out: Dictionary = {}
	for index: int in got:
		var a: PackedFloat32Array = got[index]
		if int(ways["region"]) == 3:
			var wide := PackedFloat32Array()
			for v: Variant in assets[made[1][index]]:
				wide.append(float((v as Dictionary).get("radius", 0.0)))
			a = core.call("open_view", a, made[2][index], wide, PackedFloat32Array(VIEWS))
		out[made[1][index]] = _list(a, String(made[1][index]))
	if int(ways["region"]) == 3:  # t118: 튼 창의 맨 흙 물가를 무릎 아래 풀로 메운다(규칙 줄과 다른 난수, Rust shore.rs)
		_more(core, out, assets, SHORE, keep, func(core_: Object, heights: Array) -> Dictionary: return core_.call("shore", chunk, seed_value, Region._cover, Region._h, surface, PackedFloat32Array(VIEWS), heights))
		var room: int = CHUNK_MOST
		for kind: String in out:
			room -= (out[kind] as Array).size()
		_more(core, out, assets, MATS, keep, func(core_: Object, heights: Array) -> Dictionary: return core_.call("mats", chunk, seed_value, Region._cover, Region._h, surface, heights), room)
	preload("res://world/scatter_flowers.gd").dress_region(world, chunk, out, assets, seed_value, keep_out)
	return out


# 줄 어린 포기, 고마리 자리(여뀌), 이삭사초와 골풀 자리(키 큰 풀), 씨 이삭 풀
const SHORE: Array[String] = ["zizania", "flower_mixed", "sward_tall", "grass_seed"]


# 물가에서 3~25 m 의 마름 무리, 안쪽의 자라풀과 생이가래(t118, Rust shore.rs mats)
const MATS: Array[String] = ["water_chestnut", "frogbit", "salvinia"]
const CHUNK_MOST := 2600  # 마름을 덧붙여도 한 청크가 이 수를 안 넘는다(그리기 몫)


## Rust 가 준 17칸짜리 수를 place() 의 목록 꼴로
static func _list(a: PackedFloat32Array, kind: String) -> Array:
	var lawn: bool = kind.begins_with("sward") or kind.begins_with("grass")
	var list: Array = []
	for k: int in range(0, a.size(), 17):
		var basis := Basis(Vector3(a[k + 1], a[k + 2], a[k + 3]), Vector3(a[k + 4], a[k + 5], a[k + 6]), Vector3(a[k + 7], a[k + 8], a[k + 9]))
		list.append({"variant": int(a[k]), "xform": Transform3D(basis, Vector3(a[k + 10], a[k + 11], a[k + 12])), "custom": Color(a[k + 13] * (0.35 if lawn else 1.0), a[k + 14] * (0.6 if lawn else 1.0), a[k + 15], a[k + 16])})  # 10월의 풀은 누런 기가 돌고, 둘레 땅보다 튀지 않는다
	return list


## BionRegion 에게 물어 kinds 순서의 결과를 out 에 덧붙인다. 비워 둘 네모 안은 뺀다
static func _more(core: Object, out: Dictionary, assets: Dictionary, kinds: Array[String], keep: PackedFloat32Array, ask: Callable, room: int = 100000) -> void:
	if not core.has_method("shore"):
		return
	var heights: Array = []
	for kind: String in kinds:
		var tall := PackedFloat32Array()
		for v: Variant in assets.get(kind, []):
			tall.append(float((v as Dictionary).get("height", 0.0)))
		heights.append(tall)
	var got: Dictionary = ask.call(core, heights)
	for index: int in got:
		var kind: String = kinds[index]
		for item: Dictionary in _list(got[index], kind):
			var o: Vector3 = (item["xform"] as Transform3D).origin
			var kept := false
			for k: int in range(0, keep.size(), 4):
				kept = kept or Rect2(keep[k], keep[k + 1], keep[k + 2], keep[k + 3]).has_point(Vector2(o.x, o.z))
			if kept or room <= 0:
				continue
			room -= 1
			if not out.has(kind):
				out[kind] = []
			(out[kind] as Array).append(item)
