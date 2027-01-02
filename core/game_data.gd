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
		var grus: Resource = _asset("res://assets/textures/ground_grus_%s.png" % kind)  # 산의 마사토 길(없으면 냇돌 자갈)
		if grus is Texture2D:
			out["ground_grus_" + kind] = grus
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

# 보리수나무 덤불 {"meshes": {"body", "fruit", "stem", "torn"}, "materials": {같은 네 이름}}. 하나라도 없으면 빈 사전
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
	var variants: Array = _bush_variants()
	if not variants.is_empty():
		meshes["variants"] = variants
		for k: String in materials:
			_leafy(materials[k] as BaseMaterial3D, k == "fruit")
	return {"meshes": meshes, "materials": materials}

## 보리수나무 모양 여러 벌(forge/bush/silver.py): [{"body": Mesh, "far": Mesh, "slots": [잎겨드랑이 6]}]. 없으면 빈 배열(옛 덤불)

static func scenery_assets() -> Dictionary:
	var packed: Variant = _packed("scenery")
	return packed if packed is Dictionary else _scenery_build()

# 섬 모양 3부터의 동네(우포…)에만 사는 나무와 풀. 강화도에서는 빈 사전이라 읽는 시간도 그래픽 메모리도 쓰지 않는다
static func region_assets(shape: int) -> Dictionary:
	if shape < 3:
		return {}
	var packed: Variant = _packed("region_%d" % shape)
	if packed is Dictionary:
		return packed
	var reader: Resource = _asset("res://grove/grove_assets.gd")
	var made: Object = reader.call("new") if reader != null else null
	var out: Variant = made.call("read_region", str(shape)) if made != null and made.has_method("read_region") else null
	return out if out is Dictionary else {}

# 배경 에셋에 지금 동네의 것을 더한 새 사전. 받은 사전은 바꾸지 않는다
static func with_region(scenery: Dictionary, shape: int) -> Dictionary:
	var own: Dictionary = region_assets(shape)
	return scenery if own.is_empty() else scenery.merged(own, true)

static func _scenery_build() -> Dictionary:
	var out: Dictionary = {}
	var rock: Material = null
	var reader: Resource = _asset("res://grove/grove_assets.gd")
	if reader is GDScript:
		var made: Object = (reader as GDScript).new()
		if made.has_method("read_more"):
			out = made.call("read_more")
		if made.has_method("material_for"):
			rock = made.call("material_for", "rock_model") as Material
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
				if not _append_scenery_lod(scene as PackedScene, lods, _own_rock(rock, str(file))):
					break
			if lods.size() == (row["lods"] as Array).size() and not lods.is_empty():
				variants.append({"lods": lods, "height": float(row["height"]), "radius": float(row["radius"])})
		if not variants.is_empty():
			out[kind] = variants
	return out


# 바위마다 구운 그림(면 방향 _n, 그늘·닳은 모서리·홈 _m)이 있으면 함께 쓰는 재질을 베껴 그 그림을 끼운다
static func _own_rock(rock: Material, file: String) -> Material:
	var stem: String = "res://assets/scenery/bake/" + file.get_basename()
	return _dress_rock(rock, _asset(stem + "_n.png") as Texture2D, _asset(stem + "_m.png") as Texture2D)


static func _dress_rock(rock: Material, form: Texture2D, wear: Texture2D) -> Material:
	if not (rock is ShaderMaterial) or form == null or wear == null:
		return rock
	var own: ShaderMaterial = rock.duplicate() as ShaderMaterial
	own.set_shader_parameter("form_tex", form)
	own.set_shader_parameter("wear_tex", wear)
	own.set_shader_parameter("baked", 1.0)
	return own


static func _append_scenery_lod(scene: PackedScene, lods: Array, rock: Material = null) -> bool:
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
	lods.append(_windy(mesh, rock))
	return true


# 오려 붙인 잎 면은 숲과 같은 바람 셰이더로 바꾼다. 꼭짓점 색 = (휨, 떨림, 위상, 그늘)
# 바위 면은 모두 한 바위 재질을 쓴다. 모델마다 펼친 그림은 결의 방향이 제각각이라 나무껍질처럼 보이고, 이끼 낀 돌과 맨 돌의 경계가 뚝 끊겼다
static func _windy(mesh: Mesh, rock: Material = null) -> Mesh:
	if mesh == null:
		return null
	var shader: Resource = _asset("res://shaders/foliage.gdshader")
	for i: int in mesh.get_surface_count():
		var old: BaseMaterial3D = mesh.surface_get_material(i) as BaseMaterial3D
		if old != null and rock != null and old.resource_name in ["solid_tile_rock", "solid_tile_moss_rock"]:
			mesh.surface_set_material(i, rock)
			continue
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

static func _bush_variants() -> Array:
	var out: Array = []
	for i: int in 4:
		var near: Resource = _asset("res://assets/models/bush_body%s.glb" % ("" if i == 0 else "_v%d" % i))
		var far: Resource = _asset("res://assets/models/bush_far_v%d.glb" % i)
		if not (near is PackedScene) or not (far is PackedScene):
			break
		var row: Dictionary = {"slots": []}
		for pair: Array in [["body", near], ["far", far]]:
			var root: Node = (pair[1] as PackedScene).instantiate()
			var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
			if not found.is_empty():
				row[pair[0]] = (found[0] as MeshInstance3D).mesh
			if pair[0] == "body":
				for slot: int in 6:
					var at: Node3D = root.find_child("slot%d" % slot, true, false) as Node3D
					if at != null:
						(row["slots"] as Array).append(at.transform)
			root.free()
		if row.get("body") == null or row.get("far") == null or (row["slots"] as Array).size() != 6:
			break
		out.append(row)
	return out

## 잎은 그림의 투명한 곳을 자르고 빛이 비친다. 열매는 반짝인다

static func _leafy(material: BaseMaterial3D, glossy: bool) -> void:
	if material == null:
		return
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.vertex_color_use_as_albedo = true
	if glossy:
		material.roughness = 0.28
		return
	# 기본 반사(0.5)면 파란 하늘빛이 잎 빛깔만큼 얹혀 나무 전체가 청회색이 된다. 은빛은 잎 뒷면 그림에만 있다. 10월의 잎은 조금 누렇다
	material.roughness = 0.85
	material.metallic_specular = 0.08
	material.albedo_color = Color(1.0, 0.97, 0.80)
	material.backlight_enabled = true
	material.backlight = Color(0.22, 0.28, 0.10)

# 새 배경 자원(harness/forge/scenery). 숲 자원과 같은 모양: 종류 -> [{"lods": [Mesh, ...], "height", "radius"}]. 목록이 없으면 빈 사전
