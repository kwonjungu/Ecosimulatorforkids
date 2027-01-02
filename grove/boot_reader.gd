extends RefCounted
## 켤 때 쓰는 읽기 도구. 실행판의 grove/boot_reader.gd 로 복사된다. 섬 코드는 core/game_data.gd 의 _packed() 로만 부른다.
## 묶음(res://assets/boot/)은 show/boot_bake.py 가 만든다. 메시와 재질은 원본 그대로이고, 내용이 똑같은 그림만 한 장으로 모은다.
## 묶음이 없거나 원본이 하나라도 달라졌으면 null. 부르는 쪽은 그때 지금처럼 원본에서 읽는다.

const DIR := "res://assets/boot/"
static var _index: Variant = null
static var _guard: Mutex = Mutex.new()

## 묶음을 만드는 섬 함수의 글. 이 함수들이 바뀌면 묶음도 다시 만들어야 한다
static func _build_text() -> String:
	var text: String = FileAccess.get_file_as_string("res://core/game_data.gd").replace("\r", "")
	var out: String = ""
	for name: String in ["_scenery_build", "_grove_build", "_windy"]:
		var at: int = text.find("static func %s(" % name)
		if at < 0:
			return ""
		var end: int = text.find("\n\n", at)
		out += text.substr(at, (end if end > 0 else text.length()) - at)
	return out

static func _size(path: String) -> int:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else -1

static func signature() -> String:
	var rows: Array = [_build_text()]
	for p: String in ["res://assets/scenery/list.json", "res://grove/grove_assets.gd", "res://grove/assets/meshes.json", "res://world/solids.gd", "res://render/bug_spots.gd"]:
		rows.append(FileAccess.get_md5(p) if FileAccess.file_exists(p) else "")
	var list: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/scenery/list.json"))
	if list is Dictionary:
		for kind: String in list:
			for row: Variant in list[kind]:
				for file: Variant in row["lods"]:
					rows.append(_size("res://assets/scenery/%s" % str(file)))
	for dir: String in ["res://grove/assets/", "res://grove/assets/mesh/"]:
		var names: PackedStringArray = DirAccess.get_files_at(dir)
		names.sort()
		for n: String in names:
			rows.append([n, _size(dir + n)])
	return var_to_str(rows).md5_text()

static func index() -> Dictionary:
	_guard.lock()
	if _index == null:
		_index = {}
		var f: FileAccess = FileAccess.open(DIR + "index.bin", FileAccess.READ) if FileAccess.file_exists(DIR + "index.bin") else null
		var found: Variant = f.get_var() if f != null else null
		if found is Dictionary and str(found.get("sig", "")) == signature():
			_index = found
	var out: Dictionary = _index
	_guard.unlock()
	return out

## 묶음 파일 이름들. 부르는 쪽이 뒤에서 미리 읽을 때 쓴다
static func files() -> Array:
	return index().get("files", [])

## name: "scenery" 나 "grove". 섬의 scenery_assets()/grove_assets() 와 같은 모양
static func pack(name: String) -> Variant:
	var idx: Dictionary = index()
	if not idx.has(name):
		return null
	# 묶음 파일은 이 함수가 도는 동안만 붙든다. 정적 변수로 붙들면 게임이 끝날 때 그래픽 서버보다 늦게 풀린다
	var held: Dictionary = {}
	var out: Dictionary = {}
	for kind: Variant in idx[name]:
		var rows: Array = []
		for info: Dictionary in idx[name][kind]:
			var made: Dictionary = info.duplicate()
			var lods: Array = []
			for at: Array in info["lods"]:
				var mesh: Mesh = _mesh(held, str(at[0]), int(at[1]))
				if mesh == null:
					return null
				lods.append(mesh)
			made["lods"] = lods
			rows.append(made)
		out[kind] = rows
	return out

static func _mesh(packs: Dictionary, file: String, n: int) -> Mesh:
	var held: Resource = packs.get(file)
	if held == null:
		held = ResourceLoader.load(DIR + file)
		if held == null:
			return null
		packs[file] = held
	return (held.get_meta("meshes") as Array)[n]

## 시작 자리 흩뿌림을 정하는 것 전부: 배치 코드와 땅과 에셋(bake_reader 의 서명), 묶는 코드, 청크, 씨앗, 비울 곳
static func plants_sig(world: Object, chunks: Array, assets: Dictionary, seed_value: int, keep_out: Array) -> String:
	var bake: Object = load("res://grove/bake_reader.gd").new()
	return var_to_str([bake.scatter_sig(world, assets), FileAccess.get_md5("res://render/scatter_view.gd"), chunks, seed_value, keep_out]).md5_text()

static func plants(world: Object, chunks: Array, assets: Dictionary, seed_value: int, keep_out: Array) -> Variant:
	if not FileAccess.file_exists(DIR + "plants.bin"):
		return null
	var f: FileAccess = FileAccess.open_compressed(DIR + "plants.bin", FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_pascal_string() != plants_sig(world, chunks, assets, seed_value, keep_out):
		return null
	var rows: Variant = f.get_var()
	if not (rows is Array) or (rows as Array).size() != chunks.size():
		return null
	var out: Dictionary = {}
	for n: int in range(chunks.size()):
		var groups: Dictionary = {}
		for r: Array in rows[n]:
			# items 는 개수만 쓰인다. 그릴 값은 buffer 에 다 들어 있다
			var items: Array = []
			items.resize(int(r[7]))
			groups[r[0]] = {"unit_kind": r[1], "unit": r[2], "center": r[3], "kind": r[4], "variant": r[5], "range_m": r[6], "items": items, "node": null, "built": false, "lod_index": -1, "stamp": n + 1, "buffer": r[8]}
		out[chunks[n]] = groups
	return out

## 굽는 쪽(show/boot_plants.gd)이 부른다
static func save_plants(sig: String, chunks: Array, buckets: Dictionary) -> bool:
	var rows: Array = []
	for c: Vector2i in chunks:
		var list: Array = []
		var groups: Dictionary = buckets[c]["groups"]
		for key: String in groups:
			var g: Dictionary = groups[key]
			list.append([key, g["unit_kind"], g["unit"], g["center"], g["kind"], g["variant"], g["range_m"], (g["items"] as Array).size(), g["buffer"]])
		rows.append(list)
	var f: FileAccess = FileAccess.open_compressed(DIR + "plants.bin", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_pascal_string(sig)
	f.store_var(rows)
	f.close()
	return true
