# file: ecology/squirrel_bush.gd
# 밤송꼬리가 걸어가서 먹을 열매 덤불을 고른다. 덤불은 칸 한가운데에 그린다(render/bush_field.gd).
# 고른 자리는 store["bush"][id] 에 두고 이동(GDScript·Rust)과 일과표가 읽는다. 저장하지 않는다(다시 고르면 된다)
extends RefCounted

const Grid = preload("res://core/grid.gd")
const Wander = preload("res://ecology/wander.gd")
const Patches = preload("res://world/scatter_patches.gd")
const Flora = preload("res://render/flora_view.gd")

const STAND_M := 0.95      # 덤불 가운데에서 서는 거리
const ARRIVE_M := 0.3
const KEEP_M := 6.0        # 시설 자리: 덤불을 안 그리거나 옮겨 그린다
const HOME_WIDE_M := 40.0  # 사람 곁에서 고를 때
const HOME_M := 24.0      # 집 칸 둘레의 덤불을 먼저 돈다(멀리 떠돌지 않게)
const SEEN := Vector2(9.0, 25.0)  # 사람이 놀라게 하지 않고 볼 수 있는 거리(m)
const SHOW_M := 14.0
const EYE_M := 2.0         # 사람 눈길의 높이. 어깨 뒤 카메라는 이보다 높으니 넉넉하다
const BODY_M := 0.2        # 먹는 밤송꼬리의 가운데 높이
const GRASS_M := 0.65      # 가장 흔한 풀(sward_meadow)의 키. 짧은 잔디는 world/scatter_patches.gd height_share
const SHRUB_M := 1.25        # 덤불 곁에 따로 선 떨기나무(flora_view, 키 2m)가 가리는 반지름
const LEAF_M := 0.8        # 덤불 잎이 가리는 반지름
const NEXT_AFTER := 4      # 닿고 이만큼(게임 분) 뒤
const NEXT_NEEDS := 8      # 이동 시간이 이만큼 남았으면 다음 덤불로

static func plan(store: Dictionary, activation: RefCounted, waterways: Dictionary, biomass_map: Dictionary, landmarks: Dictionary, minute: int, person: Vector2) -> void:
	store["bush_person"] = person
	if not waterways.has("heights"):  # 지형이 없는 시험용 세계에는 그릴 덤불도 없다
		return
	var table: Dictionary = store.get("bush", {})
	store["bush"] = table
	var days: Variant = store.get("agents", null)
	if not days is Dictionary:
		return
	var mass: Variant = biomass_map.get("P03", null)
	if not mass is PackedFloat32Array:
		return
	# 일과표가 있는 것은 밤송꼬리뿐이다. 켜진 200마리를 베끼지 않고 안쪽 목록을 읽기만 한다
	var live: Variant = activation.get("_active")
	if not live is Dictionary:
		live = {}
		for copy: Variant in activation.get_active_agents():
			live[int((copy as Dictionary).get("agent_id", -1))] = copy
	for id: int in days:
		var raw: Variant = (live as Dictionary).get(id, null)
		if not raw is Dictionary or str((raw as Dictionary).get("species_id", "")) != "A06":
			continue
		var saved: Variant = (days as Dictionary).get(id, null)
		var day: Variant = (saved as Dictionary).get("day", null) if saved is Dictionary else null
		var state: String = str((day as RefCounted).get("_state")) if day is RefCounted else ""
		var entry: Dictionary = table.get(id, {})
		if state != "travel" and state != "eat":
			if entry.has("cell"):  # 방금 있던 덤불은 다음에 뺀다
				table[id] = {"last": entry["cell"]}
			continue
		var since: int = int((day as RefCounted).get("_state_since"))
		var at: Variant = (raw as Dictionary).get("position", null)
		if not at is Vector2:
			continue
		if state == "eat":  # 가던 길에 시간이 차 다른 덤불 곁에서 먹기 시작했으면 그 덤불 곁에 선다
			if entry.has("since") and (not entry.has("at") or (at as Vector2).distance_to(entry["at"]) > 1.6):
				var here: int = Grid.cell_id(Grid.world_to_cell(at))
				var center: Vector2 = Grid.cell_center(Grid.id_to_cell(here))
				var far: float = (at as Vector2).distance_to(center)
				entry.merge({"cell": here, "at": center, "stand": at if far >= 0.6 and far <= 1.6 else _stand(center, at, id)}, true)
			continue
		if entry.get("since", null) != since:
			_choose(store, table, raw, since, 0, at, int(entry.get("cell", entry.get("last", -1))), waterways, mass, landmarks)
			continue
		if not entry.has("stand") or (at as Vector2).distance_to(entry["stand"]) > ARRIVE_M:
			continue
		if not entry.has("there"):
			entry["there"] = minute
		elif not entry.has("shown") and minute - int(entry["there"]) >= NEXT_AFTER and since + 18 - minute >= NEXT_NEEDS:
			_choose(store, table, raw, since, int(entry["k"]) + 1, at, int(entry["cell"]), waterways, mass, landmarks)

static func _choose(store: Dictionary, table: Dictionary, agent: Dictionary, since: int, k: int, at: Vector2, avoid: int, waterways: Dictionary, mass: PackedFloat32Array, landmarks: Dictionary) -> void:
	var id: int = int(agent["agent_id"])
	var sources: Variant = (store.get("food_cache", {}) as Dictionary).get(id, [])
	var open: Array = []
	if sources is Array:
		for source: Variant in sources:
			if not source is Dictionary:
				continue
			var cell: int = int((source as Dictionary).get("id", -1))
			if cell < 0 or cell >= mass.size() or mass[cell] <= 0.0 or cell == avoid or open.has(cell):
				continue
			if _drawn(store, cell, waterways, landmarks):
				open.append(cell)
	if open.is_empty():
		table[id] = {"since": since, "k": k, "last": avoid}
		if not (sources is Array) or (sources as Array).is_empty():
			table[id].erase("since")  # 먹이 목록이 아직 없다: 다음 걸음에 다시
		return
	var home_id: int = int(agent.get("home_cell_id", -1))
	var wide: Array = open
	if home_id >= 0:
		var home: Vector2 = Grid.cell_center(Grid.id_to_cell(home_id))
		var near: Array = open.filter(func(cell: int) -> bool: return Grid.cell_center(Grid.id_to_cell(cell)).distance_to(home) <= HOME_M)
		wide = open.filter(func(cell: int) -> bool: return Grid.cell_center(Grid.id_to_cell(cell)).distance_to(home) <= HOME_WIDE_M)
		if not near.is_empty():
			open = near
	# 사람 눈에 보이는 거리의 덤불이 있으면, 그중 풀과 땅과 잎에 덜 가리는 덤불과 자리로 간다(먹는 모습과 자국이 눈앞에 남는다).
	# 22m 밖의 밤송꼬리는 화면에서 몇 화소뿐이라, 사람 곁에서는 집에서 조금 멀어도 가까운 덤불을 먼저 본다. 다른 밤송꼬리가 맡은 덤불은 뺀다
	var person: Vector2 = store.get("bush_person", Vector2.INF)
	var taken: Dictionary = {}
	for other: int in table:
		if other != id:
			taken[int((table[other] as Dictionary).get("cell", -1))] = true
	var best: Array = _in_sight(wide.filter(func(cell: int) -> bool: return not taken.has(cell)), person, waterways, mass)
	if not best.is_empty():
		var middle: Vector2 = Grid.cell_center(Grid.id_to_cell(best[2]))
		var side: Vector2 = best[3]
		var least: float = best[0]
		for i: int in 8:  # 그 덤불 둘레에서 가장 훤한 자리. 비슷하면 오던 쪽
			var stand: Vector2 = middle + Vector2.from_angle(TAU * i / 8.0) * STAND_M
			var share: float = hidden_share(person, stand, middle, waterways, mass)
			if share < least - 0.01 or (share <= least + 0.01 and stand.distance_squared_to(at) < side.distance_squared_to(at)):
				least = minf(least, share)
				side = stand
		table[id] = {"since": since, "k": k, "cell": best[2], "at": middle, "stand": side}
		if best[1] <= SHOW_M and least <= 0.02:
			table[id]["shown"] = true  # 사람 눈앞이다. 시간이 남아도 떠나지 않고 여기서 먹는다
		return
	open.sort()
	var picked: int = open[posmod(hash([id, since, k]), open.size())]
	var center: Vector2 = Grid.cell_center(Grid.id_to_cell(picked))
	table[id] = {"since": since, "k": k, "cell": picked, "at": center, "stand": _stand(center, at, id)}

## 사람에게서 SEEN 거리의 덤불 가운데 가장 훤한 것(비슷하면 가까운 것): [가린 몫, 거리, 칸, 사람 쪽 옆자리]
static func _in_sight(cells: Array, person: Vector2, waterways: Dictionary, mass: PackedFloat32Array) -> Array:
	var best: Array = []
	var rows: Array = []
	for cell: int in cells:
		var far: float = Grid.cell_center(Grid.id_to_cell(cell)).distance_to(person)
		if is_finite(far) and far >= SEEN.x and far <= SEEN.y:
			rows.append([snappedf(far, 0.01), cell])
	rows.sort()  # 가까운 것부터 보고, 훤한 것이 나오면 거기서 멈춘다
	for row: Array in rows:
		var far: float = row[0]
		var cell: int = row[1]
		var middle: Vector2 = Grid.cell_center(Grid.id_to_cell(cell))
		for turn: float in [0.4, -0.4, 0.05]:  # 사람 쪽 두 옆과 앞
			var stand: Vector2 = middle + (person - middle).normalized().rotated(PI * turn) * STAND_M
			var share: float = hidden_share(person, stand, middle, waterways, mass, best[0] + 0.01 if not best.is_empty() else 1.0)
			if best.is_empty() or share < best[0] - 0.01:
				best = [share, far, cell, stand]
			if share <= 0.0:
				return best
	return best

## 사람 눈에서 그 자리의 짐승까지, 눈길이 풀이나 땅이나 덤불 잎에 걸리는 몫(0이면 훤하다)
static func hidden_share(person: Vector2, stand: Vector2, bush: Vector2, waterways: Dictionary, mass: PackedFloat32Array = PackedFloat32Array(), enough: float = 1.0) -> float:
	var far: float = person.distance_to(stand)
	if not is_finite(far) or far < 1.0:
		return 0.0
	var eye: float = Wander._bilinear(person, waterways) + EYE_M
	var body: float = Wander._bilinear(stand, waterways) + BODY_M
	var steps: int = ceili(far / 0.8)
	var caught: int = 0
	var cell: int = -1
	var shrub: Vector2 = Vector2.INF
	var big: float = 0.0
	for i: int in range(1, steps):
		if caught > enough * steps:  # 이미 진 자리는 끝까지 세지 않는다
			break
		var t: float = float(i) / steps
		var q: Vector2 = person.lerp(stand, t)
		if q.distance_to(stand) < 0.4:
			break
		var over: float = lerpf(eye, body, t) - Wander._bilinear(q, waterways)
		if over < GRASS_M and over < GRASS_M * Patches.height_share("sward_meadow", q) or (over < 1.6 and q.distance_to(bush) < LEAF_M):
			caught += 1
			continue
		var now: int = Grid.cell_id(Grid.world_to_cell(q))
		if now != cell:  # 떨기나무는 제 칸 밖으로 나가지 않는다
			cell = now
			big = clampf(mass[cell] / Flora.CAP, 0.1, 1.0) if cell >= 0 and cell < mass.size() and mass[cell] > 0.0 else 0.0
			shrub = Flora.shrub_spot(cell) if big > 0.0 else Vector2.INF
		if over < 2.0 * big and q.distance_to(shrub) < SHRUB_M * big:
			caught += 1
	return float(caught) / steps

static func _stand(center: Vector2, from: Vector2, id: int) -> Vector2:
	var side: Vector2 = from - center
	side = side.normalized() if side.length() > 0.01 else Vector2.from_angle(float(id % 8) * TAU / 8.0)
	return center + side * STAND_M

# 그 칸의 덤불이 칸 한가운데에 실제로 서 있는가
static func _drawn(store: Dictionary, cell: int, waterways: Dictionary, landmarks: Dictionary) -> bool:
	var known: Dictionary = store.get("bush_dry", {})
	store["bush_dry"] = known
	if not known.has(cell):
		var center: Vector2 = Grid.cell_center(Grid.id_to_cell(cell))
		var ok: bool = true
		for mark: Variant in landmarks.values():
			if mark is Vector2i and Grid.cell_center(mark).distance_to(center) < KEEP_M:
				ok = false
		if ok and waterways.has("heights"):
			for minute: int in [180, 720]:
				var sample: Dictionary = Wander.sample_ground_y(center, waterways, minute, {})
				ok = ok and float(sample.get("depth", 0.0)) <= 0.02 and float(sample.get("slope", 0.0)) <= 0.85
		known[cell] = ok
	return known[cell]
