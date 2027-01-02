extends RefCounted
## 구운 흩뿌림·숲 풀 읽기. 실행판의 grove/bake_reader.gd 로 복사된다. 굽는 쪽(show/bake.gd)도 여기의 모양과 해시를 쓴다.
## 입력이 하나라도 다르거나 파일이 없으면 null. 부르는 쪽은 그때 지금처럼 계산한다.

const DIR := "res://assets/baked/"
const SEED := 7
const RECT := Rect2(-48, -48, 96, 96)
const SCATTER_SRC: Array = ["world/scatter.gd", "world/scatter_rules.gd", "world/scatter_patches.gd", "world/terrain.gd", "world/hydrology.gd",
	"world/stream_bed.gd", "world/biomes.gd", "world/water.gd", "world/world_builder.gd", "core/grid.gd", "render/terrain_mesh.gd",
	"world/shape2.gd", "world/shape2_data.gd", "world/woods2.gd", "world/woods2_data.gd", "world/silver_grass.gd"]  # 섬 모양 2(없으면 빈 값)
const GRASS_SRC: Array = ["grove/field.gd", "grove/trees.gd", "grove/grass.gd"]

var _manifest: Variant = null
var _md5s: Dictionary = {}

func _md5(paths: Array) -> Array:
	var out: Array = []
	for p: String in paths:
		if not _md5s.has(p):
			_md5s[p] = FileAccess.get_md5("res://" + p) if FileAccess.file_exists("res://" + p) else ""
		out.append(_md5s[p])
	return out

func scatter_sig(world: Object, assets: Dictionary) -> String:
	var table: Array = []
	var kinds: Array = assets.keys()
	kinds.sort()
	for kind: Variant in kinds:
		var heights: Array = []
		for v: Variant in assets[kind]:
			heights.append(float((v as Dictionary).get("height", 0.0)) if v is Dictionary else 0.0)
		table.append([str(kind), heights])
	var ground := PackedFloat64Array()
	for i in 16:
		ground.append(float(world.height_at(Vector2(-900.0 + float(i % 4) * 577.0, -870.0 + float(i / 4) * 563.0))))
	var ways: Variant = world.get("_waterways")  # 섬 모양이 다르면 구운 것을 섞어 쓰지 않는다(시작 자리 흩뿌림도 이 서명을 쓴다)
	var shape: int = int((ways as Dictionary).get("shape", 1)) if ways is Dictionary else 1
	return var_to_str([_md5(SCATTER_SRC), SEED, table, ground] + ([shape] if shape != 1 else []))

func grass_sig() -> String:
	return var_to_str([_md5(GRASS_SRC), SEED, RECT])

func pack_trunks(trunks: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for t: Variant in trunks:
		var origin: Vector3 = (t["xform"] as Transform3D).origin
		out.append_array(PackedFloat64Array([origin.x, origin.z, float(t["trunk"])]))
	return out

static func _put(out: PackedFloat32Array, i: int, x: Transform3D, c: Color) -> void:
	var b: Basis = x.basis
	var o: Vector3 = x.origin
	out[i] = b.x.x; out[i + 1] = b.x.y; out[i + 2] = b.x.z; out[i + 3] = b.y.x
	out[i + 4] = b.y.y; out[i + 5] = b.y.z; out[i + 6] = b.z.x; out[i + 7] = b.z.y
	out[i + 8] = b.z.z; out[i + 9] = o.x; out[i + 10] = o.y; out[i + 11] = o.z
	out[i + 12] = c.r; out[i + 13] = c.g; out[i + 14] = c.b; out[i + 15] = c.a

static func _xform(f: PackedFloat32Array, i: int) -> Transform3D:
	return Transform3D(Vector3(f[i], f[i + 1], f[i + 2]), Vector3(f[i + 3], f[i + 4], f[i + 5]), Vector3(f[i + 6], f[i + 7], f[i + 8]), Vector3(f[i + 9], f[i + 10], f[i + 11]))

## place() 결과(chunk)나 grass.run() 결과를 {종류: [변종 바이트, 16개씩의 실수]} 로
func pack(result: Dictionary, grass: bool) -> Dictionary:
	var out: Dictionary = {}
	for kind: Variant in result:
		var list: Array = result[kind]
		var variants := PackedByteArray()
		variants.resize(list.size())
		var floats := PackedFloat32Array()
		floats.resize(list.size() * 16)
		for n in list.size():
			var e: Variant = list[n]
			if grass:
				variants[n] = e[0]
				_put(floats, n * 16, e[1], e[2])
			else:
				variants[n] = e["variant"]
				_put(floats, n * 16, e["xform"], e["custom"])
		out[kind] = [variants, floats]
	return out

func unpack(packed: Dictionary, grass: bool) -> Dictionary:
	var out: Dictionary = {}
	for kind: Variant in packed:
		var variants: PackedByteArray = packed[kind][0]
		var f: PackedFloat32Array = packed[kind][1]
		var list: Array = []
		list.resize(variants.size())
		for n in variants.size():
			var i: int = n * 16
			var custom := Color(f[i + 12], f[i + 13], f[i + 14], f[i + 15])
			list[n] = [int(variants[n]), _xform(f, i), custom] if grass else {"variant": int(variants[n]), "xform": _xform(f, i), "custom": custom}
		out[kind] = list
	return out

func _read(name: String) -> Variant:
	var f: FileAccess = FileAccess.open_compressed(DIR + name, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return null
	var v: Variant = f.get_var()
	return v if v is Dictionary else null

func _sig_of(key: String) -> String:
	if _manifest == null:
		var path: String = DIR + "manifest.json"
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		if not (parsed is Dictionary):
			return ""
		_manifest = parsed
	return str(_manifest.get(key, ""))

func scatter_chunk(world: Object, chunk: Vector2i, assets: Dictionary, seed_value: int) -> Variant:
	if world == null or assets.is_empty() or seed_value != SEED or chunk.x < 0 or chunk.x > 31 or chunk.y < 0 or chunk.y > 31:
		return null
	var want: String = _sig_of("scatter")
	if want.is_empty() or want != scatter_sig(world, assets):
		return null
	var packed: Variant = _read("s_%d_%d.bin" % [chunk.x, chunk.y])
	return null if packed == null else unpack(packed, false)

func grass_field(seed_value: int, rect: Rect2, trunks: Array) -> Variant:
	if seed_value != SEED or rect != RECT:
		return null
	var want: String = _sig_of("grass")
	if want.is_empty() or want != grass_sig():
		return null
	var stored: Variant = _read("grass.bin")
	if stored == null or stored["trunks"] != pack_trunks(trunks):
		return null
	return unpack(stored["kinds"], true)
