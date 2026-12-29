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
	_prune()

func _prune() -> void:
	if _kind.is_empty():
		return
	if _kind.size() <= MAX_ROWS:
		var all_valid: bool = true
		for i: int in range(_kind.size()):
			var life: int = _lifetime(_kind[i])
			var age: int = _now - _minute[i]
			if life <= 0 or age < 0 or age + _wash[i] >= life:
				all_valid = false
				break
		if all_valid:
			return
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
	for i: int in range(_kind.size()):
		var life: int = _lifetime(_kind[i])
		var age: int = _now - _minute[i]
		if life <= 0 or age < 0 or age + _wash[i] >= life:
			continue
		k.append(_kind[i])
		s.append(_species[i])
		c.append(_cell[i])
		m.append(_minute[i])
		ax.append(_px[i])
		ay.append(_py[i])
		az.append(_pz[i])
		bx.append(_dx[i])
		bz.append(_dz[i])
		ux.append(_nx[i])
		uy.append(_ny[i])
		uz.append(_nz[i])
		w.append(_wash[i])
		a.append(_actor[i] if i < _actor.size() else -1)
	if k.size() <= MAX_ROWS:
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
		return
	var excess: int = k.size() - MAX_ROWS
	var drop: PackedInt32Array = PackedInt32Array()
	drop.resize(k.size())
	for i: int in range(k.size()):
		if excess <= 0:
			break
		if a[i] < 0 and k[i] == "move":
			drop[i] = 1
			excess -= 1
	for i: int in range(k.size()):
		if excess <= 0:
			break
		if drop[i] == 0 and a[i] < 0:
			drop[i] = 1
			excess -= 1
	for i: int in range(k.size()):
		if excess <= 0:
			break
		if drop[i] == 0 and a[i] >= 0:
			drop[i] = 1
			excess -= 1
	var fk: PackedStringArray = PackedStringArray()
	var fs: PackedStringArray = PackedStringArray()
	var fc: PackedInt32Array = PackedInt32Array()
	var fm: PackedInt32Array = PackedInt32Array()
	var fax: PackedFloat32Array = PackedFloat32Array()
	var fay: PackedFloat32Array = PackedFloat32Array()
	var faz: PackedFloat32Array = PackedFloat32Array()
	var fbx: PackedFloat32Array = PackedFloat32Array()
	var fbz: PackedFloat32Array = PackedFloat32Array()
	var fux: PackedFloat32Array = PackedFloat32Array()
	var fuy: PackedFloat32Array = PackedFloat32Array()
	var fuz: PackedFloat32Array = PackedFloat32Array()
	var fw: PackedInt32Array = PackedInt32Array()
	var fa: PackedInt32Array = PackedInt32Array()
	for i: int in range(k.size()):
		if drop[i] != 0:
			continue
		fk.append(k[i])
		fs.append(s[i])
		fc.append(c[i])
		fm.append(m[i])
		fax.append(ax[i])
		fay.append(ay[i])
		faz.append(az[i])
		fbx.append(bx[i])
		fbz.append(bz[i])
		fux.append(ux[i])
		fuy.append(uy[i])
		fuz.append(uz[i])
		fw.append(w[i])
		fa.append(a[i])
	_kind = fk
	_species = fs
	_cell = fc
	_minute = fm
	_px = fax
	_py = fay
	_pz = faz
	_dx = fbx
	_dz = fbz
	_nx = fux
	_ny = fuy
	_nz = fuz
	_wash = fw
	_actor = fa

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
			if _kind[i] == "move" and _cell[i] == cell:
				_wash[i] += WASH_BONUS
	if kind == "rain" or _kind.size() > MAX_ROWS:
		_prune()
	return true

func events() -> Array:
	_prune()
	var out: Array = []
	var recent: Dictionary = {}
	for i: int in range(_kind.size()):
		var life: int = _lifetime(_kind[i])
		var age: int = _now - _minute[i]
		var d: Vector2 = Vector2(_dx[i], _dz[i])
		var dir: Vector2 = d / d.length() if d.length() > 0.0 else Vector2.ZERO
		var wet: bool = false
		if _kind[i] == "rain":
			recent[_cell[i]] = _minute[i]
		elif _kind[i] == "move" and _cell[i] in recent:
			var rain_age: int = _minute[i] - int(recent[_cell[i]])
			wet = rain_age >= 0 and rain_age <= 120
		out.append({
			"kind": _kind[i], "species_id": _species[i], "cell": _cell[i],
			"minute": _minute[i], "position": Vector3(_px[i], _py[i], _pz[i]),
			"delta": d, "direction": dir,
			"normal": Vector3(_nx[i], _ny[i], _nz[i]),
			"age": age, "wash": _wash[i], "wet": wet,
			"freshness": 1.0 - float(age + _wash[i]) / float(life),
			"actor": _actor[i] if i < _actor.size() else -1})
	return out

func get_state() -> Dictionary:
	_prune()
	var rows: Array = []
	for i: int in range(_kind.size()):
		rows.append({
			"kind": _kind[i], "species_id": _species[i], "cell": _cell[i],
			"minute": _minute[i], "position": [_px[i], _py[i], _pz[i]],
			"delta": [_dx[i], _dz[i]], "normal": [_nx[i], _ny[i], _nz[i]],
			"wash": _wash[i], "actor": (_actor[i] if i < _actor.size() else -1)})
	return {"now": _now, "rows": rows}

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
		ux.append(n.x / n.length())
		uy.append(n.y / n.length())
		uz.append(n.z / n.length())
		w.append(wash)
		a.append(actor_val)
	_now = now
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
	if _kind.size() > MAX_ROWS:
		_prune()
	return true

