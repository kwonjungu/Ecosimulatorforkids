extends RefCounted
# 자료와 그림을 읽는 유일한 곳. 다른 코드는 파일을 직접 열지 않는다.
const GROUND := ["ground_grass", "ground_soil", "ground_leaflitter", "ground_sand", "ground_mud", "ground_gravel", "rock_cliff"]

static func load_data() -> Dictionary:
	var out: Dictionary = {}
	for k: String in ["plants", "animals", "items", "recipes"]:
		var resource: Resource = PLANTS_JSON
		match k:
			"animals":
				resource = ANIMALS_JSON
			"items":
				resource = ITEMS_JSON
			"recipes":
				resource = RECIPES_JSON
		var data_value: Variant = resource.get("data")
		if data_value is Array:
			out[k] = data_value
		else:
			var v: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/%s.json" % k))
			out[k] = v if v is Array else []
	return out

static func names(data: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k: String in ["plants", "animals", "items"]:
		for row: Dictionary in data.get(k, []):
			out[str(row["id"])] = str(row.get("name", row["id"]))
	return out

# 땅 사진 21장. 하나라도 없으면 빈 사전
static func ground_textures() -> Dictionary:
	var out: Dictionary = {}
	for g: String in GROUND:
		for kind: String in ["albedo", "normal", "hra"]:
			var key: String = "%s_%s" % [g, kind]
			var path: String = "res://assets/textures/%s.png" % key
			if not ResourceLoader.exists(path):
				return {}
			out[key] = load(path)
	for kind: String in ["albedo", "normal", "hra"]:  # 완만한 바위 바닥(없으면 terrain_mesh 가 rock_cliff 를 쓴다)
		var flat: Resource = _asset("res://assets/textures/rock_flat_%s.png" % kind)
		if flat is Texture2D:
			out["rock_flat_" + kind] = flat
	return out

# 있으면 읽고 없으면 null
static func _asset(path: String) -> Resource:
	return load(path) if ResourceLoader.exists(path) else null

# 미리 묶어 둔 에셋(실행판의 res://boot/). 읽는 도구나 묶음이 없거나 원본과 다르면 null이고, 그때는 원본에서 읽는다
static func _packed(name: String) -> Variant:
	var reader: Resource = _asset("res://grove/boot_reader.gd")
	return reader.call("pack", name) if reader != null else null

# 종 id -> 뼈대가 든 동물 모델. 없는 종은 빠진다
static func animal_scenes() -> Dictionary:
	var out: Dictionary = {}
	for i: int in range(1, 11):
		var id: String = "A%02d" % i
		var scene: Resource = _asset("res://assets/models/%s_lod0.glb" % id)
		if scene is PackedScene:
			out[id] = scene
	return out

# 주인공 모델 {"lod0", "lod1"}. 없으면 빈 사전
static func player_scenes() -> Dictionary:
	var out: Dictionary = {}
	for k: String in ["lod0", "lod1"]:
		var scene: Resource = _asset("res://assets/models/player_%s.glb" % k)
		if scene is PackedScene:
			out[k] = scene
	return out

# 공책 그림 {"paper": Texture2D, "sketches": {종 id: Texture2D}}. 종이가 없으면 빈 사전
static func notebook_art() -> Dictionary:
	var paper: Resource = _asset("res://assets/ui/paper_page.png")
	if not (paper is Texture2D):
		return {}
	var sketches: Dictionary = {}
	for i: int in range(1, 11):
		var id: String = "A%02d" % i
		var picture: Resource = _asset("res://assets/ui/sketch_%s.png" % id)
		if picture is Texture2D:
			sketches[id] = picture
	return {"paper": paper, "sketches": sketches}

# 숲 자원. 읽는 도구가 없으면 빈 사전
static func grove_assets() -> Dictionary:
	var packed: Variant = _packed("grove")
	return packed if packed is Dictionary else _grove_build()

static func _grove_build() -> Dictionary:
	var reader: Resource = _asset("res://grove/grove_assets.gd")
	if not (reader is GDScript):
		return {}
	var out: Variant = (reader as GDScript).new().read_assets()
	return out if out is Dictionary else {}

# 노을매 덤불 {"meshes": {"body", "fruit", "stem", "torn"}, "materials": {같은 네 이름}}. 하나라도 없으면 빈 사전
static func bush_assets() -> Dictionary:
	var meshes: Dictionary = {}
	var materials: Dictionary = {}
	for k: String in ["body", "fruit", "stem", "torn"]:
		var scene: Resource = _asset("res://assets/models/bush_%s.glb" % k)
		if not (scene is PackedScene):
			return {}
		var root: Node = (scene as PackedScene).instantiate()
		var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
		if root is MeshInstance3D:
			found.push_front(root)
		var mesh: Mesh = (found[0] as MeshInstance3D).mesh if not found.is_empty() else null
		root.free()
		if mesh == null or mesh.get_surface_count() < 1 or not (mesh.surface_get_material(0) is BaseMaterial3D):
			return {}
		meshes[k] = mesh
		materials[k] = mesh.surface_get_material(0)
	return {"meshes": meshes, "materials": materials}

# 새 배경 자원(harness/forge/scenery). 숲 자원과 같은 모양: 종류 -> [{"lods": [Mesh, ...], "height", "radius"}]. 목록이 없으면 빈 사전
static func scenery_assets() -> Dictionary:
	var packed: Variant = _packed("scenery")
	return packed if packed is Dictionary else _scenery_build()

static func _scenery_build() -> Dictionary:
	var out: Dictionary = {}
	var reader: Resource = _asset("res://grove/grove_assets.gd")
	if reader is GDScript:
		var made: Object = (reader as GDScript).new()
		if made.has_method("read_more"):
			out = made.call("read_more")
	var path: String = "res://assets/scenery/list.json"
	if not FileAccess.file_exists(path):
		return out
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (rows is Dictionary):
		return out
	for kind: String in rows:
		var variants: Array = []
		for row: Variant in rows[kind]:
			var lods: Array = []
			for file: Variant in row["lods"]:
				var scene: Resource = _asset("res://assets/scenery/%s" % str(file))
				if not (scene is PackedScene):
					break
				if not _append_scenery_lod(scene as PackedScene, lods):
					break
			if lods.size() == (row["lods"] as Array).size() and not lods.is_empty():
				variants.append({"lods": lods, "height": float(row["height"]), "radius": float(row["radius"])})
		if not variants.is_empty():
			out[kind] = variants
	return out


static func _append_scenery_lod(scene: PackedScene, lods: Array) -> bool:
	var root: Node = scene.instantiate()
	var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		found.push_front(root)
	var mesh: Mesh = null
	for candidate: Node in found:
		mesh = (candidate as MeshInstance3D).mesh
		if mesh != null:
			break
	root.free()
	if mesh == null:
		return false
	lods.append(_windy(mesh))
	return true


# 오려 붙인 잎 면은 숲과 같은 바람 셰이더로 바꾼다. 꼭짓점 색 = (휨, 떨림, 위상, 그늘)
static func _windy(mesh: Mesh) -> Mesh:
	if mesh == null:
		return null
	var shader: Resource = _asset("res://shaders/foliage.gdshader")
	for i: int in mesh.get_surface_count():
		var old: BaseMaterial3D = mesh.surface_get_material(i) as BaseMaterial3D
		if old == null or not (shader is Shader) or old.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED or old.albedo_texture == null:
			continue
		var made: ShaderMaterial = ShaderMaterial.new()
		made.shader = shader
		made.set_shader_parameter("albedo_tex", old.albedo_texture)
		made.set_shader_parameter("translucency", 0.2)
		mesh.surface_set_material(i, made)
	return mesh

static var _bake: Object = null
static var _bake_lock: Mutex = Mutex.new()

# 숲과 흩뿌리기 작업 스레드가 동시에 처음 부를 수 있다: 확인부터 게시까지 잠근다. 못 만들면 다음에 다시 시도한다
static func bake_reader() -> Object:
	_bake_lock.lock()
	if _bake == null:
		var script: Resource = _asset("res://grove/bake_reader.gd")
		if script != null:
			_bake = script.call("new")
	var out: Object = _bake
	_bake_lock.unlock()
	return out

static func structure_textures() -> Dictionary:
	var out: Dictionary = {}
	for name: String in ["wood_planks", "roof_shingles", "bark_oak"]:
		for kind: String in ["albedo", "normal", "hra"]:
			var key: String = "%s_%s" % [name, kind]
			var path: String = "res://assets/textures/%s.png" % key
			var texture: Resource = _asset(path)
			if not texture is Texture2D:
				return {}
			out[key] = texture
	return out

const PLANTS_JSON := preload("res://data/plants.json")

const ANIMALS_JSON := preload("res://data/animals.json")

const ITEMS_JSON := preload("res://data/items.json")

const RECIPES_JSON := preload("res://data/recipes.json")
