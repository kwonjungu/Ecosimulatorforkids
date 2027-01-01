# file: ecology/trace_log.gd
extends RefCounted

const MAX_ROWS: int = 512
const WASH_BONUS: int = 360

var _now: int = 0
var _kind: PackedStringArray = PackedStringArray()
var _species: PackedStringArray = PackedStringArray()
var _cell: PackedInt32Array = PackedInt32Array()
var _minute: PackedInt32Array = PackedInt32Array()
var _px: PackedFloat32Array = PackedFloat32Array()
var _py: PackedFloat32Array = PackedFloat32Array()
var _pz: PackedFloat32Array = PackedFloat32Array()
var _dx: PackedFloat32Array = PackedFloat32Array()
var _dz: PackedFloat32Array = PackedFloat32Array()
var _nx: PackedFloat32Array = PackedFloat32Array()
var _ny: PackedFloat32Array = PackedFloat32Array()
var _nz: PackedFloat32Array = PackedFloat32Array()
var _wash: PackedInt32Array = PackedInt32Array()


var _actor: PackedInt32Array = PackedInt32Array()
var _by: Dictionary = {}  # 사냥 자리의 잡은 종("분:칸:잡힌 종"). 모르면 없다
var _expired_at: int = -1  # _rained 에서 바랜 시각을 마지막으로 뺀 때. 게임 1분에 한 번이면 된다
var _rained: Dictionary = {}  # 칸 -> 장부에서 밀려난 비를 적은 시각들. 발자국이 남는 동안(12시간) 둔다
## events()가 마지막으로 만든 목록. 시각이 흐르거나 흔적이 늘거나 되돌리면 비운다(그 사이에는 몇 번을 물어도 다시 만들지 않는다)
var _listed: Array = []
var _listed_ok: bool = false
## 자리가 모자라 지울 때 끝까지 남길 발자국: 지금 쫓는 동물의 것과 주인공 둘레의 것. 저장하지 않는다
const KEEP_NEAR_M: float = 40.0
var _keep_actor: int = -1
var _keep_at: Vector2 = Vector2.INF

const SLACK_ROWS: int = 128  # 적는 동안에는 이만큼 넘쳐도 둔다. 읽거나 저장하기 전에는 늘 MAX_ROWS로 줄인다

func guard(actor: int, at: Vector2) -> void:
	_keep_actor = actor
	_keep_at = at

func _lifetime(kind: String) -> int:
	match kind:
		"move", "grass", "rain":
			return 720
		"visit", "forage":
			return 1440
		"kill":
			return 2880
	return 0


func _int_like(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return true
	return t == TYPE_FLOAT and is_finite(float(v)) and float(v) == floor(float(v))


func _to_int(v: Variant) -> int:
	return v if typeof(v) == TYPE_INT else int(float(v))


func _num(v: Variant) -> bool:
	var t: int = typeof(v)
	return (t == TYPE_INT or t == TYPE_FLOAT) and is_finite(float(v))


func advance(minute: int) -> void:
	if minute <= _now:
		return
	_now = minute
	_listed_ok = false
	_prune()

## 다 바랜 줄을 빼고, 그래도 한도를 넘으면 덜 아까운 줄부터 뺀다. 남는 줄의 차례는 그대로다

func _prune() -> void:
	_expire_rained()
	while _actor.size() < _kind.size():
		_actor.append(-1)
	var gone: PackedInt32Array = PackedInt32Array()
	for i: int in range(_kind.size()):
		var life: int = _lifetime(_kind[i])
		var age: int = _now - _minute[i]
		if life <= 0 or age < 0 or age + _wash[i] >= life:
			gone.append(i)
	var excess: int = _kind.size() - gone.size() - MAX_ROWS
	if excess > 0:
		var skip: PackedByteArray = PackedByteArray()
		skip.resize(_kind.size())
		for i: int in gone:
			skip[i] = 1
		# 쫓던 발자국이 눈앞에서 사라졌다(12-30): 멀리 있고 쫓지 않는 발자국부터 오래된 차례로 지운다. 주인 없는 것이 먼저고,
		# 발자국이 사건 흔적(먹은 자리, 사냥)을 밀어내지 않는다
		var ranks: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
		for i: int in range(_kind.size()):
			if skip[i] == 0:
				ranks[_worth(i)].append(i)
		for rank: PackedInt32Array in ranks:
			for i: int in rank:
				if excess <= 0:
					break
				gone.append(i)
				excess -= 1
		gone.sort()
	for n: int in range(gone.size() - 1, -1, -1):
		_drop(gone[n])

## 지우는 차례. 작을수록 먼저 지운다

func record(kind: String, species_id: String, cell: int, minute: int, pos: Vector3, delta: Vector2 = Vector2.ZERO, normal: Vector3 = Vector3.UP, actor: int = -1) -> bool:
	if _lifetime(kind) <= 0 or cell < 0 or minute < 0 or minute < _now or actor < -1:
		return false
	if kind == "rain":
		if species_id != "":
			return false
	elif species_id == "":
		return false
	if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z):
		return false
	if not is_finite(delta.x) or not is_finite(delta.y):
		return false
	if not is_finite(normal.x) or not is_finite(normal.y) or not is_finite(normal.z):
		return false
	if normal.y <= 0.0:
		return false
	var nlen: float = normal.length()
	if not is_finite(nlen) or nlen <= 0.0:
		return false
	if kind == "move" and delta.length() <= 0.0:
		return false
	advance(minute)
	_listed_ok = false
	while _actor.size() < _kind.size():
		_actor.append(-1)
	if _actor.size() > _kind.size():
		_actor.resize(_kind.size())
	_actor.append(actor)
	_kind.append(kind)
	_species.append(species_id)
	_cell.append(cell)
	_minute.append(minute)
	_px.append(pos.x)
	_py.append(pos.y)
	_pz.append(pos.z)
	_dx.append(delta.x)
	_dz.append(delta.y)
	_nx.append(normal.x / nlen)
	_ny.append(normal.y / nlen)
	_nz.append(normal.z / nlen)
	_wash.append(0)
	if kind == "rain":
		for i: int in range(_kind.size() - 1):
			if (_kind[i] == "move" or _kind[i] == "kill") and _cell[i] == cell:
				_wash[i] += WASH_BONUS
	if kind == "rain" or _kind.size() > MAX_ROWS + SLACK_ROWS:
		_prune()
	return true

## 방금 적은 사냥의 잡은 종. 임자(개체)가 없으면 남기지 않는다
func name_hunter(minute: int, cell: int, species_id: String, by: String) -> void:
	for i: int in range(_kind.size() - 1, -1, -1):
		if _kind[i] == "kill" and _minute[i] == minute and _cell[i] == cell and _species[i] == species_id:
			if by != "" and _actor[i] >= 0:
				_by["%d:%d:%s" % [minute, cell, species_id]] = by
				_listed_ok = false
			return

func events() -> Array:
	if _listed_ok:
		return _listed.duplicate()
	_prune()
	var out: Array = []
	var recent: Dictionary = {}
	for i: int in range(_kind.size()):
		if _kind[i] == "rain":
			recent[_cell[i]] = _minute[i]
		out.append(_row(i, recent))
	_listed = out
	_listed_ok = true
	return out.duplicate()

## events()에서 kind(와 species_id)가 같은 줄만, 같은 차례와 같은 값으로. 자주 묻는 안내문은 이것을 쓴다(512줄을 다 만들지 않는다)
func events_of(kind: String, species_id: String = "") -> Array:
	if _listed_ok:
		return _listed.filter(func(e: Dictionary) -> bool: return e["kind"] == kind and (species_id == "" or e["species_id"] == species_id))
	_prune()
	var out: Array = []
	var recent: Dictionary = {}
	for i: int in range(_kind.size()):
		if _kind[i] == "rain":
			recent[_cell[i]] = _minute[i]
		if _kind[i] == kind and (species_id == "" or _species[i] == species_id):
			out.append(_row(i, recent))
	return out

## i번째 줄. recent는 그 줄까지 지나온 비(칸 -> 시각)
func _row(i: int, recent: Dictionary) -> Dictionary:
	var age: int = _now - _minute[i]
	var d: Vector2 = Vector2(_dx[i], _dz[i])
	var dir: Vector2 = d / d.length() if d.length() > 0.0 else Vector2.ZERO
	var wet: bool = false
	if _kind[i] == "move" and _cell[i] in recent:
		var rain_age: int = _minute[i] - int(recent[_cell[i]])
		wet = rain_age >= 0 and rain_age <= 120
	if not wet and _kind[i] == "move" and _cell[i] in _rained:  # 밀려난 비도 적시는 것은 같다
		for t: int in _rained[_cell[i]]:
			wet = wet or (_minute[i] >= t and _minute[i] - t <= 120)
	var row: Dictionary = {
		"kind": _kind[i], "species_id": _species[i], "cell": _cell[i],
		"minute": _minute[i], "position": Vector3(_px[i], _py[i], _pz[i]),
		"delta": d, "direction": dir,
		"normal": Vector3(_nx[i], _ny[i], _nz[i]),
		"age": age, "wash": _wash[i], "wet": wet,
		"freshness": 1.0 - float(age + _wash[i]) / float(_lifetime(_kind[i])),
		"actor": _actor[i] if i < _actor.size() else -1}
	if _kind[i] == "kill":
		row["by"] = _by.get("%d:%d:%s" % [_minute[i], _cell[i], _species[i]], "")
	return row

func get_state() -> Dictionary:
	_prune()
	var rows: Array = []
	for i: int in range(_kind.size()):
		rows.append({
			"kind": _kind[i], "species_id": _species[i], "cell": _cell[i],
			"minute": _minute[i], "position": [_px[i], _py[i], _pz[i]],
			"delta": [_dx[i], _dz[i]], "normal": [_nx[i], _ny[i], _nz[i]],
			"wash": _wash[i], "actor": (_actor[i] if i < _actor.size() else -1)})
		var by: String = _by.get("%d:%d:%s" % [_minute[i], _cell[i], _species[i]], "") if _kind[i] == "kill" else ""
		if by != "":
			rows[rows.size() - 1]["by"] = by
	var state: Dictionary = {"now": _now, "rows": rows}
	var washed: Array = []
	for cell: int in _rained:
		for t: int in _rained[cell]:
			washed.append([cell, t])
	if not washed.is_empty():
		state["rained"] = washed
	return state

## 발자국이 남는 동안(12시간)이 지난 시각을 뺀다. 저장하지 않고 오래 놀아도 쌓이지 않는다
func _expire_rained() -> void:
	if _expired_at == _now:
		return
	_expired_at = _now
	for cell: int in _rained.keys():
		var kept: PackedInt32Array = PackedInt32Array()
		for t: int in _rained[cell]:
			if _now >= t and _now - t < _lifetime("rain"):
				kept.append(t)
		if kept.is_empty():
			_rained.erase(cell)
		else:
			_rained[cell] = kept

func restore(state: Dictionary) -> bool:
	if not state.has("now") or not state.has("rows"):
		return false
	if not _int_like(state["now"]):
		return false
	var now: int = _to_int(state["now"])
	if now < 0 or not (state["rows"] is Array):
		return false
	var k: PackedStringArray = PackedStringArray()
	var s: PackedStringArray = PackedStringArray()
	var c: PackedInt32Array = PackedInt32Array()
	var m: PackedInt32Array = PackedInt32Array()
	var ax: PackedFloat32Array = PackedFloat32Array()
	var ay: PackedFloat32Array = PackedFloat32Array()
	var az: PackedFloat32Array = PackedFloat32Array()
	var bx: PackedFloat32Array = PackedFloat32Array()
	var bz: PackedFloat32Array = PackedFloat32Array()
	var ux: PackedFloat32Array = PackedFloat32Array()
	var uy: PackedFloat32Array = PackedFloat32Array()
	var uz: PackedFloat32Array = PackedFloat32Array()
	var w: PackedInt32Array = PackedInt32Array()
	var a: PackedInt32Array = PackedInt32Array()
	var hunters: Dictionary = {}
	for rv: Variant in state["rows"]:
		if not (rv is Dictionary):
			return false
		var r: Dictionary = rv
		for key: String in ["kind", "species_id", "cell", "minute", "position", "delta", "normal", "wash"]:
			if not r.has(key):
				return false
		if not (r["kind"] is String) or not (r["species_id"] is String):
			return false
		var kind: String = r["kind"]
		var sp: String = r["species_id"]
		if _lifetime(kind) <= 0:
			return false
		if kind == "rain" and sp != "":
			return false
		if kind != "rain" and sp == "":
			return false
		if not _int_like(r["cell"]) or not _int_like(r["minute"]) or not _int_like(r["wash"]):
			return false
		var cell: int = _to_int(r["cell"])
		var minute: int = _to_int(r["minute"])
		var wash: int = _to_int(r["wash"])
		if cell < 0 or minute < 0 or minute > now or wash < 0:
			return false
		var actor_val: int = -1
		if r.has("actor"):
			if not _int_like(r["actor"]):
				return false
			actor_val = _to_int(r["actor"])
			if actor_val < -1:
				return false
		if not (r["position"] is Array) or not (r["delta"] is Array) or not (r["normal"] is Array):
			return false
		var pa: Array = r["position"]
		var da: Array = r["delta"]
		var na: Array = r["normal"]
		if pa.size() != 3 or da.size() != 2 or na.size() != 3:
			return false
		for v: Variant in pa:
			if not _num(v):
				return false
		for v: Variant in da:
			if not _num(v):
				return false
		for v: Variant in na:
			if not _num(v):
				return false
		var n: Vector3 = Vector3(float(na[0]), float(na[1]), float(na[2]))
		if n.y <= 0.0 or n.length() <= 0.0:
			return false
		if kind == "move" and Vector2(float(da[0]), float(da[1])).length() <= 0.0:
			return false
		k.append(kind)
		s.append(sp)
		c.append(cell)
		m.append(minute)
		ax.append(float(pa[0]))
		ay.append(float(pa[1]))
		az.append(float(pa[2]))
		bx.append(float(da[0]))
		bz.append(float(da[1]))
		var scale: float = n.length()
		if absf(scale - 1.0) <= 0.000001:
			scale = 1.0
		ux.append(n.x / scale)
		uy.append(n.y / scale)
		uz.append(n.z / scale)
		w.append(wash)
		if kind == "kill" and r.get("by") is String:
			hunters["%d:%d:%s" % [minute, cell, sp]] = r["by"]
		a.append(actor_val)
	_now = now
	_keep_actor = -1
	_keep_at = Vector2.INF
	_listed_ok = false
	_kind = k
	_species = s
	_cell = c
	_minute = m
	_px = ax
	_py = ay
	_pz = az
	_dx = bx
	_dz = bz
	_nx = ux
	_ny = uy
	_nz = uz
	_wash = w
	_actor = a
	_by = hunters
	_rained = {}
	_expired_at = -1
	for pair: Variant in (state.get("rained", []) if state.get("rained", []) is Array else []):
		if pair is Array and pair.size() == 2 and _int_like(pair[0]) and _int_like(pair[1]):
			var at: int = _to_int(pair[1])
			if _to_int(pair[0]) >= 0 and at >= 0 and at <= now:  # 앞날의 시각은 그때 가서 비를 적는 것을 막는다
				_note_rain(_to_int(pair[0]), at)
	if _kind.size() > MAX_ROWS:
		_prune()
	return true

func _worth(i: int) -> int:
	var owned: bool = _actor[i] >= 0
	if _kind[i] != "move":
		return 5 if owned else 1
	var near: bool = _keep_at.is_finite() and Vector2(_px[i], _pz[i]).distance_squared_to(_keep_at) < KEEP_NEAR_M * KEEP_NEAR_M
	if near or (_keep_actor >= 0 and _actor[i] == _keep_actor):
		return 4 if owned else 3
	return 2 if owned else 0

func _drop(i: int) -> void:
	if _kind[i] == "rain" and _minute[i] <= _now:  # 장부가 차서 밀려난 비: 씻은 때는 따로 남는다
		if _now - _minute[i] < _lifetime("rain"):
			_note_rain(_cell[i], _minute[i])
	var hunted: bool = _kind[i] == "kill" and not _by.is_empty()
	var minute: int = _minute[i]
	var cell: int = _cell[i]
	var species: String = _species[i]
	_kind.remove_at(i)
	_species.remove_at(i)
	_cell.remove_at(i)
	_minute.remove_at(i)
	_px.remove_at(i)
	_py.remove_at(i)
	_pz.remove_at(i)
	_dx.remove_at(i)
	_dz.remove_at(i)
	_nx.remove_at(i)
	_ny.remove_at(i)
	_nz.remove_at(i)
	_wash.remove_at(i)
	_actor.remove_at(i)
	if hunted:  # 같은 열쇠의 다른 사냥 줄이 없으면 잡은 종도 지운다
		for j: int in range(_kind.size()):
			if _kind[j] == "kill" and _minute[j] == minute and _cell[j] == cell and _species[j] == species:
				return
		_by.erase("%d:%d:%s" % [minute, cell, species])

func _note_rain(cell: int, minute: int) -> void:
	var times: PackedInt32Array = _rained.get(cell, PackedInt32Array())
	if not times.has(minute):
		times.append(minute)
		_rained[cell] = times

## minute에서 볼 때 60분 안에 비를 적은 칸

func rained_cells(minute: int) -> Dictionary:
	var out: Dictionary = {}
	for cell: int in _rained:
		for t: int in _rained[cell]:
			if minute >= t and minute - t < 60:
				out[cell] = true
	for i: int in range(_kind.size()):
		if _kind[i] == "rain" and minute >= _minute[i] and minute - _minute[i] < 60:
			out[_cell[i]] = true
	return out
