extends Node3D
# 아침 발자국(t107): 밤에 실제로 빈터까지 온 짐승의 걸음만 적어 두었다가 05:30~08:00 에 무른 흙 자국으로 보인다. 아무도 안 왔으면 아무것도 없다

const NEAR_M := 16.0     # 빈터 안
const STRIDE_M := 0.45
const MOST := 70
const SOIL := Color(0.22, 0.15, 0.09, 0.62)
const DENT := Color(0.06, 0.04, 0.025, 0.95)
const ROW := 6           # beasts.gd rows: x, z, 방향, ...
const NIGHT_FROM := 1200 # 20:00
const SEEN_FROM := 330   # 05:30
const SEEN_TO := 480     # 08:00

var prints: Array = []   # [Vector2, 방향]
var _last: Dictionary = {}  # 몇째 짐승 -> 마지막 자국 자리
var _night := -1
var _shown := false
var _wait := 0.0
var _host: Node
var _world: Object

## 밤(20:00~05:30)마다 하나의 번호. 밤이 아니면 -1
static func night_of(minute: int) -> int:
	var m := posmod(minute, 1440)
	if m >= NIGHT_FROM:
		return minute / 1440
	return minute / 1440 - 1 if m < SEEN_FROM else -1

static func morning(minute: int) -> bool:
	var m := posmod(minute, 1440)
	return m >= SEEN_FROM and m < SEEN_TO

## 한 번 살핀다. rows 는 짐승마다 ROW 칸, clearing 은 빈터 가운데
func note(rows: PackedFloat32Array, minute: int, clearing: Vector2) -> void:
	var night := night_of(minute)
	if night >= 0:
		if night != _night:
			_night = night
			prints.clear()
			_last.clear()
		for i in rows.size() / ROW:
			var at := Vector2(rows[i * ROW], rows[i * ROW + 1])
			if at.distance_to(clearing) > NEAR_M or prints.size() >= MOST:
				continue
			if not _last.has(i) or at.distance_to(_last[i]) >= STRIDE_M:
				_last[i] = at
				prints.append([at, rows[i * ROW + 2]])
	elif not morning(minute):
		prints.clear()

func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = 0.5
	if _host == null:
		var up: Node = get_parent()
		while up != null and not up.has_method("get_simulation"):
			up = up.get_parent()
		_host = up
	if _host == null or _host.get_simulation() == null or not _host.has_meta("beasts"):
		return
	var minute: int = _host.get_simulation().get_total_minutes()
	note(_host.get_meta("beasts").rows, minute, Vector2(position.x, position.z))
	var show := morning(minute) and not prints.is_empty()
	if show != _shown:
		_shown = show
		draw(show, _host.get("_world"))

func draw(show: bool, world: Object) -> void:
	for old in get_children():
		old.free()
	if not show or world == null:
		return
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.6
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	var side := 1.0
	for one: Array in prints:
		var ahead := Vector2(-sin(float(one[1])), -cos(float(one[1])))  # beasts.gd 흔적과 같은 방향 셈
		side = -side
		var at: Vector2 = one[0] + ahead.orthogonal() * 0.05 * side
		# 무른 흙이 비친 자리, 그 위에 발바닥 하나와 발가락 셋
		for pad: Array in [[Vector2.ZERO, 0.085, SOIL, 0.0], [Vector2.ZERO, 0.032, DENT, 0.006], [Vector2(0.026, 0.044), 0.014, DENT, 0.006], [Vector2(0.0, 0.056), 0.014, DENT, 0.006], [Vector2(-0.026, 0.044), 0.014, DENT, 0.006]]:
			var c: Vector2 = at + ahead.orthogonal() * (pad[0] as Vector2).x + ahead * (pad[0] as Vector2).y
			var mid := Vector3(c.x - position.x, float(world.call("height_at", c)) + 0.022 + float(pad[3]) - position.y, c.y - position.z)
			for k in 8:
				var rim := 0.0 if pad[2] == SOIL else 0.8   # 흙 자리는 풀 속으로 스며든다
				for corner: Array in [[0.0, 0.0, 1.0], [1.0, float(k), rim], [1.0, float(k + 1), rim]]:
					var ragged := 1.0
					if pad[2] == SOIL:
						ragged = 0.55 + 0.9 * fposmod(sin(float(int(corner[1]) % 8) * 12.9898 + at.x * 37.0 + at.y * 61.0) * 43758.5453, 1.0)
					var turn := Vector2.from_angle(TAU * float(corner[1]) / 8.0) * float(corner[0]) * float(pad[1]) * ragged
					verts.append(mid + Vector3(turn.x, 0.0, turn.y))
					colors.append(Color(pad[2], (pad[2] as Color).a * float(corner[2])))
					normals.append(Vector3.UP)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
