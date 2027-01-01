# file: render/tread.gd
extends RefCounted
# 밟힌 풀. 짐승이 지나간 길, 먹은 자리, 주인공의 발자취를 작은 그림 한 장에 적고 풀 셰이더가 그것을 읽어 눕는다.
# 그림은 72m마다 되풀이된다(칸 하나가 세계의 한 자리에 묶여 있어 걸어도 밀리지 않는다). 셰이더는 카메라 34m 안만 쓴다.
# 색: r 눌린 세기, g와 b 누운 쪽(-1~1을 0~1로), a 늘 1

const SPAN := 72.0
const SIZE := 384
const REACH := 34.0
const PER_FRAME := 40  # 한 프레임에 찍는 수
const MOST := 900
const STEP_M := 0.35
const STEP_SEC := 90.0  # 주인공이 밟은 풀이 다시 서는 데 걸리는 시간
const KINDS := {"move": [0.26, 0.88], "forage": [0.62, 0.95], "kill": [0.95, 0.95], "grass": [0.5, 0.8]}  # 반지름 m, 갓 생겼을 때의 세기
const SOFT := ["grass_", "sward_", "fern", "herb", "forest_patch", "flower_"]  # 밟으면 눕는 것. 관목과 어린 나무는 안 눕는다
const LIGHT := {"A07": 0.4, "A05": 0.75}  # 가벼운 짐승은 덜 눕힌다

var texture: ImageTexture
var stamps: int = 0  # 지난번 그림에 찍은 수(시험과 재기용)
var _next: Image
var _todo: Array = []
var _busy := false
var _wait := 0.0
var _clock := 0.0
var _steps: Array = []  # [자리, 방향, 밟은 때]
var _last_step := Vector2.INF
var _brushes: Dictionary = {}


func _init() -> void:
	_next = Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	_next.fill(Color(0, 0.5, 0.5, 1))
	texture = ImageTexture.create_from_image(_next)


## 무릎 아래 풀의 재질에 그림을 건다. 재질은 함께 쓰는 것이라 한 번이면 된다
func bind(assets: Dictionary) -> int:
	var seen := {}
	var stiff := {}  # 안 눕는 식물도 쓰는 재질. 눌리면 길에 걸친 잎만 내려가 기둥처럼 늘어난다
	for pass_no: int in 2:
		for kind: Variant in assets:
			var soft := SOFT.any(func(p: String) -> bool: return str(kind).begins_with(p))
			if not (assets[kind] is Array) or soft != (pass_no == 1): continue
			_bind_kind(assets[kind], soft, seen, stiff)
	return seen.size()


func _bind_kind(variants: Array, soft: bool, seen: Dictionary, stiff: Dictionary) -> void:
	for variant: Variant in variants:
		if not (variant is Dictionary): continue
		for mesh: Variant in variant.get("lods", []):
			if not (mesh is Mesh): continue
			for i: int in (mesh as Mesh).get_surface_count():
				var mat := (mesh as Mesh).surface_get_material(i) as ShaderMaterial
				if mat == null or seen.has(mat) or stiff.has(mat) or mat.shader == null or not mat.shader.resource_path.ends_with("foliage.gdshader"): continue
				if not soft:
					stiff[mat] = true
					continue
				seen[mat] = true
				mat.set_shader_parameter("tread_tex", texture)
				mat.set_shader_parameter("tread_on", 1.0)


## 불러온 뒤: 옛 자리의 눌린 풀과 걸음을 버리고 다음 프레임에 새 장부로 다시 찍는다
func clear() -> void:
	_steps.clear()
	_todo.clear()
	_last_step = Vector2.INF
	_busy = false
	_wait = 0.0
	_next.fill(Color(0, 0.5, 0.5, 1))
	texture.update(_next)


func tick(delta: float, events: Callable, here: Vector2, walking: bool, animals: Array) -> void:
	_clock += delta
	if walking and here.distance_to(_last_step) > STEP_M:
		if _last_step.is_finite() and here.distance_to(_last_step) < 3.0:
			_steps.append([here, (here - _last_step).normalized(), _clock])
			if _steps.size() > 260: _steps.pop_front()
		_last_step = here
	_wait -= delta
	if not _busy and _wait <= 0.0:
		_wait = 0.7
		_plan(events.call(), here, animals)
	if _busy: _draw(PER_FRAME)


func _plan(events: Array, here: Vector2, animals: Array) -> void:
	_todo.clear()
	_next.fill(Color(0, 0.5, 0.5, 1))
	for row: Variant in animals:  # 서 있거나 먹는 짐승의 몸이 누른 풀. 풀이 몸을 뚫지 않는다
		if not (row is Dictionary) or not (row.get("position") is Vector3): continue
		var at := Vector2(row["position"].x, row["position"].z)
		if at.distance_to(here) < REACH: _todo.append([at, 0.42, 0.85 * float(LIGHT.get(row.get("species_id", ""), 1.0)), Vector2.ZERO])
	for i: int in range(events.size() - 1, -1, -1):
		if _todo.size() >= MOST: break
		var ev: Dictionary = events[i]
		var rule: Variant = KINDS.get(ev.get("kind", ""))
		if rule == null or not (ev.get("position") is Vector3): continue
		var end := Vector2(ev["position"].x, ev["position"].z)
		var delta: Vector2 = ev.get("delta", Vector2.ZERO) if ev.get("kind") == "move" else Vector2.ZERO
		if end.distance_to(here) > REACH + delta.length(): continue
		var fresh := clampf(float(ev.get("freshness", 1.0)), 0.0, 1.0)
		var press: float = rule[1] * (0.3 + 0.7 * fresh) * float(LIGHT.get(ev.get("species_id", ""), 1.0))
		if ev.get("kind") != "move":
			_todo.append([end, rule[0], press, Vector2.ZERO])
			continue
		var n := int(delta.length() / 0.28) + 1
		for k: int in n:
			var at := end - delta * (float(k) / float(n))
			if at.distance_to(here) < REACH: _todo.append([at, rule[0], press, delta.normalized()])
	while not _steps.is_empty() and _clock - float(_steps[0][2]) > STEP_SEC: _steps.pop_front()
	for s: Array in _steps:
		if (s[0] as Vector2).distance_to(here) < REACH: _todo.append([s[0], 0.24, 0.8 * (1.0 - (_clock - float(s[2])) / STEP_SEC), s[1]])
	stamps = _todo.size()
	_busy = true


func _draw(most: int) -> void:
	for i: int in mini(most, _todo.size()):
		var t: Array = _todo.pop_back()
		var brush: Image = _brush(t[1], t[2], t[3])
		var w: int = brush.get_width()
		var px := Vector2i((t[0] / SPAN * SIZE).floor()) - Vector2i(w / 2, w / 2)
		px = Vector2i(posmod(px.x, SIZE), posmod(px.y, SIZE))
		var all := Rect2i(0, 0, w, w)
		_next.blend_rect(brush, all, px)
		if px.x + w > SIZE: _next.blend_rect(brush, all, px - Vector2i(SIZE, 0))
		if px.y + w > SIZE: _next.blend_rect(brush, all, px - Vector2i(0, SIZE))
		if px.x + w > SIZE and px.y + w > SIZE: _next.blend_rect(brush, all, px - Vector2i(SIZE, SIZE))
	if _todo.is_empty():
		texture.update(_next)
		_busy = false


## 붓: 세기 8단계, 방향 16갈래(가만히 누른 것은 바깥으로 눕는다). 한 번 만든 것은 다시 쓴다
func _brush(radius: float, press: float, way: Vector2) -> Image:
	var level := clampi(roundi(press * 8.0), 1, 8)
	var turn := -1 if way == Vector2.ZERO else posmod(roundi(way.angle() / TAU * 16.0), 16)
	var key := Vector3i(roundi(radius * 100.0), level, turn)
	if _brushes.has(key): return _brushes[key]
	var cell := SPAN / SIZE
	var half := ceili(radius / cell) + 1
	var img := Image.create(half * 2 + 1, half * 2 + 1, false, Image.FORMAT_RGBA8)
	for y: int in half * 2 + 1:
		for x: int in half * 2 + 1:
			var off := Vector2(x - half, y - half) * cell
			var lean := Vector2.from_angle(TAU * turn / 16.0) if turn >= 0 else off.normalized()
			var soft := 1.0 - smoothstep(radius * 0.6, radius + cell, off.length())
			img.set_pixel(x, y, Color(level / 8.0, lean.x * 0.5 + 0.5, lean.y * 0.5 + 0.5, soft))
	_brushes[key] = img
	return img
