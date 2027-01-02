extends RefCounted
## 다른 동네의 시설(U7). 우포늪 둘레는 보호 구역이라 야영장과 바다 잔교가 없다.
## 무엇을 세울지는 region_N_data.gd 의 FACILITIES 표가 정한다. 강화도(모양 1, 2)는 하나도 바뀌지 않는다.

const Region := preload("res://world/region.gd")
const GameData := preload("res://core/game_data.gd")
const MODELS := "res://assets/upo/upo_places.glb"
const BOAT_HALF := Vector3(0.5, 0.17, 2.1)

## 이 동네에서 landmarks 의 key 자리에 세울 것. 섬이면 key 그대로, 빈 글이면 세우지 않는다
static func what(waterways: Dictionary, key: String) -> String:
	var data: Script = Region.DATA.get(int(waterways.get("region", 0)))
	if data == null:
		return key
	var table: Dictionary = data.get_script_constant_map().get("FACILITIES", {})
	return table.get(key, key)

static func level(waterways: Dictionary) -> float:
	return Region.DATA[int(waterways["region"])].LEVELS[0]

## from 에서 가장 가까운 진흙 물가(물낯보다 2~35cm 높은 땅). 없으면 from
static func shore(from: Vector2, water_y: float) -> Vector2:
	for r: int in 80:
		for k: int in 64:
			var p: Vector2 = from + Vector2.from_angle(k * TAU / 64.0) * float(r)
			var h: float = Region.ground(p)
			if h >= water_y + 0.02 and h <= water_y + 0.35 and toward_water(p, water_y) != Vector2.ZERO:
				return p
	return from

## from 에서 가장 가까운 마른 땅. 얕은 늪가는 물이 12 m 안에서 깊어지지 않아 shore 는 멀리 간다
static func dry(from: Vector2, water_y: float) -> Vector2:
	for r: int in 60:
		for k: int in 64:
			var p: Vector2 = from + Vector2.from_angle(k * TAU / 64.0) * float(r)
			if Region.ground(p) >= water_y + 0.05:
				return p
	return from

## p 에서 12 m 안에 깊이 25cm 넘는 물이 있는 쪽. 없으면 0
static func toward_water(p: Vector2, water_y: float) -> Vector2:
	for r: int in range(2, 13):
		for k: int in 32:
			var d: Vector2 = Vector2.from_angle(k * TAU / 32.0)
			if Region.ground(p + d * float(r)) < water_y - 0.25:
				return d
	return Vector2.ZERO

static func _mesh(name: String) -> MeshInstance3D:
	var out := MeshInstance3D.new()
	out.name = name
	var data: Object = GameData
	var scene: Variant = data.call("_asset", MODELS) if data.has_method("_asset") else null
	if scene is PackedScene:
		var made: Node = (scene as PackedScene).instantiate()
		var found := made.find_child(name, true, false) as MeshInstance3D
		if found != null:
			out.mesh = found.mesh
		made.free()
	return out

## z 축이 dir 을 보고 땅에 눕는다(긴 축 길이 2*half 의 두 끝 높이로 기울임). 원점 기준은 base
static func _lay(at: Vector2, dir: Vector2, half: float, base: Vector3) -> Transform3D:
	var a: Vector2 = at - dir * half
	var b: Vector2 = at + dir * half
	var ha: float = Region.ground(a)
	var hb: float = Region.ground(b)
	var z := Vector3(b.x - a.x, hb - ha, b.y - a.y).normalized()
	var x := Vector3.UP.cross(z).normalized()
	return Transform3D(Basis(x, z.cross(x), z), Vector3(at.x, maxf((ha + hb) * 0.5, Region.ground(at)) - 0.02, at.y) - base)

## 소목나루터: 진흙 물가에 이마배 두 척, 물에 한 척, 대나무 장대, 그물, 붉은 대야
static func build_boats(center: Vector2, waterways: Dictionary, parent: Node3D) -> Node3D:
	var water_y: float = level(waterways)
	var land: Vector2 = shore(center, water_y)
	var out: Vector2 = toward_water(land, water_y)
	if out == Vector2.ZERO:
		out = Vector2.RIGHT
	var side: Vector2 = out.orthogonal()
	var root := Node3D.new()
	root.name = "UpoBoats"
	root.set_meta("structure_type", "upo_boats")
	root.position = Vector3(land.x, Region.ground(land), land.y)
	parent.add_child(root)
	for i: int in 2:  # 뭍에 반쯤 끌어 올린 두 척: 뱃머리가 물 쪽
		var at: Vector2 = land + side * (-1.4 if i == 0 else 1.4) - out * 0.6
		var boat: MeshInstance3D = _mesh("imabae")
		boat.name = "Imabae%d" % i
		boat.transform = _lay(at, out.rotated(-0.18 if i == 0 else 0.14), BOAT_HALF.z, root.position)
		root.add_child(boat)
		for row: Array in ([["net", Vector3(0.0, 0.05, -0.35)], ["basin", Vector3(0.05, 0.05, -1.25)]] if i == 0 else [["bamboo_pole", Vector3(0.12, 0.27, 0.0)]]):
			var thing: MeshInstance3D = _mesh(row[0])
			thing.position = row[1]
			boat.add_child(thing)
	var deep: Vector2 = land + out * 4.0
	for step: int in 20:
		var p: Vector2 = land + out * (4.0 + step * 0.5)
		if Region.ground(p) < water_y - 0.25:
			deep = p
			break
	var afloat := Float.new()
	afloat.name = "Imabae2"
	afloat.transform = Transform3D(Basis(Vector3.UP, atan2(side.x, side.y)), Vector3(deep.x, water_y - 0.09, deep.y) - root.position)
	afloat.base_y = afloat.position.y
	var hull: MeshInstance3D = _mesh("imabae")
	hull.name = "Hull"
	afloat.add_child(hull)
	root.add_child(afloat)
	return root

## 관찰 가림막: 땅에 서고 앞(+z)이 늪을 본다
static func build_blind(center: Vector2, waterways: Dictionary, parent: Node3D) -> Node3D:
	var water_y: float = level(waterways)
	var at: Vector2 = center
	if Region.ground(at) < water_y + 0.1:
		at = dry(center, water_y)
	var face := Vector2.ZERO
	for r: int in range(3, 61, 3):
		for k: int in 32:
			var d: Vector2 = Vector2.from_angle(k * TAU / 32.0)
			if face == Vector2.ZERO and Region.ground(at + d * float(r)) < water_y - 0.15:
				face = d
		if face != Vector2.ZERO:
			break
	if face == Vector2.ZERO:
		face = Vector2.DOWN
	var across: Vector2 = face.orthogonal() * 1.5
	var low: float = minf(Region.ground(at), minf(Region.ground(at + across), Region.ground(at - across)))
	var root := Node3D.new()
	root.name = "UpoBlind"
	root.set_meta("structure_type", "upo_blind")
	root.position = Vector3(at.x, low - 0.04, at.y)  # 가장 낮은 기둥도 땅에 닿게
	root.rotation.y = atan2(face.x, face.y)
	parent.add_child(root)
	root.add_child(_mesh("bird_blind"))
	return root

## 물에 뜬 배: 물낯을 따라 아주 조금(위아래 1.5cm)
class Float extends Node3D:
	var base_y := 0.0
	var t := 0.0
	func _process(delta: float) -> void:
		t += delta
		position.y = base_y + 0.012 * sin(t * 1.4) + 0.004 * sin(t * 2.9)
		rotation.z = 0.008 * sin(t * 1.1)
