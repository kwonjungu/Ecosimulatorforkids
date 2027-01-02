# file: player/vault.gd
# 스페이스바: 앞이 트였으면 점프, 낮고 얇은 것은 딛고 타고 넘고, 두껍거나 높은 것은 붙잡고 올라선다. 사다리는 타고 오르내린다.
# 넘는 동안에는 정해 둔 길로 몸을 옮긴다(부딪힘을 보지 않는다). 그래서 시작하기 전에 윗면, 건너편 땅, 설 자리를 모두 확인한다.
# 몸의 길은 구운 동작의 골반 길(forge/player/out_moves/jump_path.json)과 같다. 그래서 손과 발이 디딘 자리에서 미끄러지지 않는다.
extends RefCounted

const LOW_M := 0.37  # 이보다 낮으면 걸어서 올라선다(controller STEP_HEIGHT)
const OVER_M := 1.25  # 여기까지는 딛고 넘는다
const LOW_CLIP_M := 1.35  # 여기까지는 한 손 짚고 한 발 올려 오른다
const UP_M := 2.25  # 여기까지는 두 손으로 붙잡고 오른다
const REACH_M := 0.95  # 이 안에 있어야 잡는다
const THICK_M := 1.1  # 이보다 두꺼우면 넘지 않고 위에 선다
const DROP_M := 1.3  # 건너편이 이보다 깊으면 넘지 않는다
const BODY_R := 0.28
const BODY_H := 1.7
const LIFT_M := 0.12  # 비탈에 세운 몸통이 땅에 걸리지 않을 만큼
const HANG_M := 0.3  # 매달렸을 때 몸에서 벽까지

# 구운 동작의 골반이 오른 높이와 나아간 거리. 진행도 0..1 을 고르게 나눈 값
const LOW_UP: PackedFloat32Array = [0.0, 0.081, 0.183, 0.282, 0.364, 0.428, 0.488, 0.558, 0.634, 0.706, 0.78, 0.854, 0.926, 0.991, 1.022, 1.022]
const LOW_ON: PackedFloat32Array = [0.0, 0.044, 0.113, 0.194, 0.275, 0.355, 0.442, 0.537, 0.632, 0.722, 0.811, 0.9, 0.999, 1.109, 1.229, 1.354]
const LOW_EDGE := 0.84  # 나아간 거리가 이만큼일 때 몸이 모서리 위에 온다
const HIGH_UP: PackedFloat32Array = [0.0, 0.058, 0.199, 0.387, 0.585, 0.757, 0.88, 0.964, 1.03, 1.098, 1.187, 1.29, 1.384, 1.448, 1.47, 1.475, 1.496, 1.567, 1.685, 1.823, 1.942, 2.017, 2.062, 2.086, 2.095, 2.095]
const HIGH_ON: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.005, 0.016, 0.034, 0.052, 0.074, 0.107, 0.153, 0.203, 0.251, 0.289, 0.315, 0.33, 0.339, 0.343, 0.346, 0.349, 0.349, 0.349]
const SCALE := 0.921  # 우리 몸은 원본 동작의 사람보다 이만큼 작다

# 전망대 사다리(world/structures.gd build_lookout). 시설 좌표
const DECK_Y := 3.4
const DECK_EDGE_Z := 1.7
const DECK_STAND := Vector3(0.0, 3.42, 0.85)
const FOOT := Vector3(0.0, 0.0, 2.55)
const ALONG := Vector3(0.0, 0.97401, -0.22651)  # 사다리가 뻗은 쪽(0, 4.3, -1)
const OFF := Vector3(0.0, 0.22651, 0.97401)  # 사다리에서 몸 쪽
const OFF_M := 0.38  # 사다리에서 몸까지
const RUNG_FIRST := 0.2567  # 첫 디딤널 윗면까지, 사다리를 따라 잰 길이
const RUNG_STEP := 0.3542
const SOLE_M := 0.415  # 진행도 0 에서 높은 발바닥이 발 자리보다 이만큼 위
const LADDER_MPS := 0.95
const LADDER_TOP := 2.43  # 여기까지 오르면 마루로 올라선다
const GRAB_SEC := 0.25

var _mode: String = ""  # "over" | "up" | "ladder"
var _clip: String = ""
var _sec: float = 0.0
var _t: float = 0.0
var _from: Vector3 = Vector3.ZERO
var _land: Vector3 = Vector3.ZERO
var _edge: Vector3 = Vector3.ZERO  # 손을 짚는 모서리
var _into: Vector3 = Vector3.ZERO
var _out: Vector3 = Vector3.ZERO  # 끝난 뒤의 속도
var _begin: float = 0.0  # 동작을 여기서부터 튼다
var _back: bool = false  # 거꾸로(마루에서 사다리로 내려설 때)
var _path: PackedVector3Array = []
var _marks: PackedFloat32Array = []
var _rail: Transform3D = Transform3D.IDENTITY  # 사다리가 선 시설
var _s: float = 0.0  # 사다리를 따라 오른 길이
var _hold: float = 0.0
var _then: String = ""  # 이 길이 끝나면 이어질 것
var _push: float = 0.0

func busy() -> bool:
	return _mode != ""

func on_ladder() -> bool:
	return _mode == "ladder"

func stop(body: Node) -> void:
	_mode = ""
	_then = ""
	_push = 0.0
	if body.has_meta("stunt"):
		body.remove_meta("stunt")

static func _ray(body: CharacterBody3D, from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, body.collision_mask)
	query.exclude = [body.get_rid()]
	return body.get_world_3d().direct_space_state.intersect_ray(query)

## 그 자리에 사람이 설 수 있는가
static func _room(body: CharacterBody3D, feet: Vector3) -> bool:
	var shape := CapsuleShape3D.new()
	shape.radius = BODY_R
	shape.height = BODY_H
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = body.collision_mask
	query.exclude = [body.get_rid()]
	query.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * (LIFT_M + BODY_H * 0.5))
	return body.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

## 앞에 넘거나 오를 것이 있는가: {"kind": "over"|"up", "height", "edge", "into", "land", "crest", "thick"} 또는 {}
static func look(body: CharacterBody3D, dir: Vector3) -> Dictionary:
	var ahead := Vector3(dir.x, 0.0, dir.z).normalized()
	if ahead == Vector3.ZERO or not body.is_inside_tree():
		return {}
	var feet: Vector3 = body.global_position
	var wall: Dictionary = {}
	var near: float = INF
	for h: float in [0.45, 0.75, 1.1, 1.5, 1.95]:
		var from: Vector3 = feet + Vector3.UP * h
		var hit: Dictionary = _ray(body, from, from + ahead * REACH_M)
		if hit.is_empty() or (hit["normal"] as Vector3).y > 0.7:
			continue
		var far: float = from.distance_to(hit["position"])
		if far < near:
			near = far
			wall = hit
	if wall.is_empty():
		return {}
	var face: Vector3 = wall["normal"]
	var into := Vector3(-face.x, 0.0, -face.z).normalized()
	if into == Vector3.ZERO or ahead.dot(into) < 0.5:  # 비스듬히 스칠 때는 잡지 않는다
		return {}
	var foot := Vector3(wall["position"].x, feet.y, wall["position"].z)
	var top: Dictionary = {}
	for back: float in [0.12, 0.3]:  # 둥근 바위는 가장자리가 낮다
		var found: Dictionary = _ray(body, foot + into * back + Vector3.UP * (UP_M + 0.35), foot + into * back + Vector3.UP * LOW_M)
		if not found.is_empty() and (top.is_empty() or found["position"].y > top["position"].y):
			top = found
	if top.is_empty():
		return {}
	var height: float = top["position"].y - feet.y
	if height < LOW_M or height > UP_M:
		return {}
	if not _ray(body, feet + Vector3.UP * 1.0, feet + Vector3.UP * (height + 1.1)).is_empty():  # 머리 위가 막혔다
		return {}
	var edge := Vector3(foot.x, top["position"].y, foot.z)
	var row := {"height": height, "edge": edge, "into": into}
	if height <= OVER_M:
		var crest: float = edge.y
		var d: float = 0.1
		while d <= THICK_M + 0.001:
			var at: Vector3 = foot + into * d
			var under: Dictionary = _ray(body, Vector3(at.x, crest + 0.7, at.z), Vector3(at.x, feet.y - DROP_M, at.z))
			if under.is_empty():
				break  # 건너편이 낭떠러지다
			var y: float = under["position"].y
			if y > crest + 0.3:
				break  # 뒤가 더 높다
			crest = maxf(crest, y)
			if y < edge.y - 0.35:
				var land: Vector3 = foot + into * (d + 0.45)
				var ground: Dictionary = _ray(body, Vector3(land.x, crest + 0.3, land.z), Vector3(land.x, feet.y - DROP_M, land.z))
				if not ground.is_empty() and (ground["normal"] as Vector3).y > 0.7 and ground["position"].y < edge.y - 0.2 and _room(body, ground["position"]):
					row.merge({"kind": "over", "land": ground["position"], "crest": crest, "thick": d})
					return row
				break
			d += 0.1
	for back: float in [0.45, 0.65]:
		var spot: Vector3 = foot + into * back
		var stand: Dictionary = _ray(body, Vector3(spot.x, edge.y + 0.7, spot.z), Vector3(spot.x, edge.y - 0.3, spot.z))
		if not stand.is_empty() and (stand["normal"] as Vector3).y > 0.7 and _room(body, stand["position"]):
			row.merge({"kind": "up", "land": stand["position"], "crest": edge.y, "thick": THICK_M})
			return row
	return {}

## 넘기나 오르기를 시작한다. 할 것이 없으면 false
func begin(body: CharacterBody3D, dir: Vector3) -> bool:
	if grab(body, dir, true, 0.0):
		return true
	var row: Dictionary = look(body, dir)
	if row.is_empty():
		return false
	var land: Vector3 = row["land"] + Vector3.UP * 0.02
	var height: float = row["height"]
	var pace: float = Vector2(body.velocity.x, body.velocity.z).length()
	if row["kind"] == "over":
		_start(body, "over", "vault_over", land, row["edge"], row["into"])
		_sec = lerpf(0.7, 0.92, clampf(height / OVER_M, 0.0, 1.0)) * lerpf(1.0, 0.85, clampf(pace / 5.8, 0.0, 1.0))
		var crest: float = row["crest"]
		var away: float = maxf(0.0, (_edge - _from).dot(_into))
		var side: Vector3 = Vector3(_from.x, 0.0, _from.z) + _into * away  # 모서리 앞. 비스듬히 끌려가지 않게 몸의 줄을 지킨다
		var near: Vector3 = side - _into * minf(away, 0.42)
		var on: Vector3 = side - _into * 0.06
		var past: Vector3 = side + _into * float(row["thick"]) * 0.7
		_path = [_from, Vector3(near.x, _from.y + maxf(0.0, crest - _from.y - 0.75), near.z), Vector3(on.x, maxf(_from.y, crest - 0.32), on.z), Vector3(past.x, crest + 0.04, past.z), land]
		_marks = [0.0, 0.25, 0.5, 0.7, 1.0]
		_out = _into * maxf(1.8, pace * 0.85)
	else:
		_climb(body, land, row["edge"], row["into"], height)
	_tell(body)
	return true

func _start(body: CharacterBody3D, mode: String, clip: String, land: Vector3, edge: Vector3, into: Vector3) -> void:
	_mode = mode
	_clip = clip
	_from = body.global_position
	_land = land
	_edge = edge
	_into = into
	_t = 0.0
	_begin = 0.0
	_back = false
	_then = ""

func _climb(body: CharacterBody3D, land: Vector3, edge: Vector3, into: Vector3, height: float) -> void:
	var low: bool = height <= LOW_CLIP_M
	_start(body, "up", "climb_low" if low else "climb_high", land, edge, into)
	var table: PackedFloat32Array = LOW_UP if low else HIGH_UP
	# 벽이 원본보다 낮으면 이미 그만큼 오른 자세에서 시작한다. 그러면 손이 처음부터 모서리에 닿는다
	_begin = minf(_when(table, table[table.size() - 1] - height / SCALE), 0.25)
	_sec = lerpf(0.62, 1.05, clampf(height / LOW_CLIP_M, 0.0, 1.0)) if low else lerpf(1.35, 1.9, clampf((height - LOW_CLIP_M) / (UP_M - LOW_CLIP_M), 0.0, 1.0))
	_out = _into * 0.6

static func _value(table: PackedFloat32Array, p: float) -> float:
	var x: float = clampf(p, 0.0, 1.0) * (table.size() - 1)
	var i: int = mini(int(x), table.size() - 2)
	return lerpf(table[i], table[i + 1], x - i)

## 표의 값이 처음으로 want 를 넘는 진행도
static func _when(table: PackedFloat32Array, want: float) -> float:
	for i: int in range(1, table.size()):
		if table[i] >= want:
			return (i - 1 + clampf((want - table[i - 1]) / maxf(table[i] - table[i - 1], 0.0001), 0.0, 1.0)) / (table.size() - 1)
	return 0.0

func step(body: CharacterBody3D, delta: float, climb: float = 0.0, fast: bool = false) -> void:
	if _mode == "ladder":
		_ladder_step(body, delta, climb, fast)
		return
	_t = minf(1.0, _t + delta / _sec)
	body.global_position = at(_t)
	body.velocity = _into * 0.5  # 몸이 넘는 쪽을 보게
	if _t < 1.0:
		_tell(body)
	elif _then == "ladder":
		_mode = "ladder"
		_clip = "climb_ladder"
		_then = ""
		_from = body.global_position
		_hold = 1.0
		_tell(body)
	else:
		body.velocity = _out
		stop(body)

## 길 위의 자리
func at(share: float) -> Vector3:
	if _mode == "over":
		var i: int = 0
		while i < _marks.size() - 2 and share > _marks[i + 1]:
			i += 1
		var span: float = _marks[i + 1] - _marks[i]
		var before: int = maxi(i - 1, 0)
		var after: int = mini(i + 2, _path.size() - 1)
		return _path[i].cubic_interpolate_in_time(_path[i + 1], _path[before], _path[after], clampf((share - _marks[i]) / span, 0.0, 1.0), span, _marks[before] - _marks[i] if before < i else -span, _marks[after] - _marks[i] if after > i + 1 else span * 2.0)
	var p: float = phase_at(share)
	var low: bool = _clip == "climb_low"
	var ups: PackedFloat32Array = LOW_UP if low else HIGH_UP
	var ons: PackedFloat32Array = LOW_ON if low else HIGH_ON
	var start: Vector3 = _land if _back else _from  # 거꾸로일 때 _from 은 마루, _land 는 사다리 위
	var goal: Vector3 = _from if _back else _land
	var risen: float = (_value(ups, p) - _value(ups, _begin)) / maxf(ups[ups.size() - 1] - _value(ups, _begin), 0.001)
	var level := Vector3(_edge.x, 0.0, _edge.z)
	var a := Vector3(start.x, 0.0, start.z)
	var b := Vector3(goal.x, 0.0, goal.z)
	level = a + _into * maxf(0.0, (level - a).dot(_into)) if low else level - _into * HANG_M
	var flat: Vector3
	if low:
		var on: float = _value(ons, p)
		var first: float = _value(ons, _begin)
		flat = a.lerp(level, clampf((on - first) / (LOW_EDGE - first), 0.0, 1.0)) if on < LOW_EDGE else level.lerp(b, (on - LOW_EDGE) / (ons[ons.size() - 1] - LOW_EDGE))
	else:
		flat = a.lerp(level, smoothstep(0.0, 1.0, clampf((p - _begin) / 0.12, 0.0, 1.0))).lerp(b, _value(ons, p) / ons[ons.size() - 1])
	return Vector3(flat.x, lerpf(start.y, goal.y, risen), flat.z)

func phase_at(share: float) -> float:
	if _mode == "over":
		return share
	if _back:  # 먼저 돌아서고 나서 내려간다
		return lerpf(1.0, _begin, smoothstep(0.25, 1.0, share))
	return lerpf(_begin, 1.0, share)

## 몸(render/player_rig.gd)이 읽는 것: 틀 동작, 진행도, 몸이 기댈 쪽
func _tell(body: CharacterBody3D) -> void:
	if _mode == "ladder":
		body.set_meta("stunt", {"clip": "climb_ladder", "phase": ladder_phase(_s), "up": Vector3.UP.lerp(_rail.basis * ALONG, _hold).normalized()})
	else:
		body.set_meta("stunt", {"clip": _clip, "phase": phase_at(_t)})

# --- 사다리 ---

static func ladder_phase(s: float) -> float:
	return fposmod((s - (RUNG_FIRST + RUNG_STEP - SOLE_M)) / (RUNG_STEP * 2.0), 1.0)

static func ladder_spot(s: float) -> Vector3:
	return FOOT + ALONG * s + OFF * OFF_M

static func _tower(body: CharacterBody3D) -> Node3D:
	var host: Node = body.get_parent()
	var node := host.get_node_or_null("SettlementRoot/LM_lookout") as Node3D if host != null else null
	if node == null or not node.is_inside_tree() or node.global_position.distance_squared_to(body.global_position) > 64.0:
		return null
	return node

## 사다리를 잡는가. asked 는 스페이스바를 눌렀다는 뜻이고, 아니면 사다리 쪽으로 잠깐 밀고 있어야 잡는다
func grab(body: CharacterBody3D, dir: Vector3, asked: bool, delta: float) -> bool:
	var node: Node3D = _tower(body) if dir.length() > 0.1 and body.is_inside_tree() else null
	if node == null:
		_push = 0.0
		return false
	var rail := Transform3D(node.global_basis.orthonormalized(), node.global_position)
	var here: Vector3 = rail.affine_inverse() * body.global_position
	var into: Vector3 = rail.basis * Vector3.FORWARD
	var toward: float = dir.normalized().dot(into)
	if absf(here.x) < 0.55 and absf(here.y - DECK_Y) < 0.4 and here.z > 0.8 and here.z < DECK_EDGE_Z + 0.3 and toward < -0.5:
		if not asked and here.z < 1.15:
			return false
		_rail = rail
		_s = LADDER_TOP
		var low: Vector3 = rail * ladder_spot(_s)
		_start(body, "up", "climb_low", low, rail * Vector3(here.x, DECK_Y, DECK_EDGE_Z), into)
		_back = true
		_begin = 0.2
		_sec = 1.35
		_then = "ladder"
		_tell(body)
		return true
	var gap: float = here.z - (FOOT.z - here.y / 4.3)
	if absf(here.x) > 0.5 or here.y > 1.4 or gap < 0.0 or gap > (1.1 if asked else 0.75) or toward < 0.6:
		_push = 0.0
		return false
	_push += delta
	if not asked and _push < GRAB_SEC:
		return false
	_rail = rail
	_start(body, "ladder", "climb_ladder", body.global_position, Vector3.ZERO, into)
	_s = maxf(0.0, (here - FOOT).dot(ALONG))
	_hold = 0.0
	_tell(body)
	return true

func _ladder_step(body: CharacterBody3D, delta: float, climb: float, fast: bool) -> void:
	_hold = minf(1.0, _hold + delta / GRAB_SEC)
	_s += climb * LADDER_MPS * (1.5 if fast else 1.0) * delta
	var spot: Vector3 = _rail * ladder_spot(_s)
	body.velocity = _into * 0.5
	if _s >= LADDER_TOP and climb > 0.0:
		body.global_position = spot
		_climb(body, _rail * DECK_STAND, _rail * Vector3(0.0, DECK_Y, DECK_EDGE_Z), _into, DECK_Y - ladder_spot(_s).y)
		_begin = 0.2
		_sec = 1.0
		_tell(body)
		return
	if climb < 0.0:
		var ground: Dictionary = _ray(body, spot + Vector3.UP * 0.7, spot - Vector3.UP * 0.05)
		if not ground.is_empty() or _s < -1.5:
			body.global_position = ground["position"] + Vector3.UP * 0.02 if not ground.is_empty() else spot
			body.velocity = Vector3.ZERO
			stop(body)
			return
	body.global_position = _from.lerp(spot, smoothstep(0.0, 1.0, _hold)) if _hold < 1.0 and _from.distance_squared_to(spot) < 1.5 else spot
	_tell(body)

## 사다리에서 손을 놓고 뒤로 뛰어내린다
func let_go(body: CharacterBody3D) -> void:
	body.velocity = -_into * 1.6 + Vector3.UP * 1.5
	stop(body)