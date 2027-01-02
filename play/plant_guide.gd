# t77 식물 살피기: 손 닿는 앞의 식물을 고르고, 작은 카드를 띄우고, 본 것을 공책(meta "plant_seen")에 남긴다.
# 그린 모양과 이름이 맞는 것만 둔다
extends RefCounted

const REACH_M := 2.2
const FRONT_DOT := 0.3
const CARD_SEC := 6.0
const PLANTS := {
	"pine": ["소나무", "바늘 같은 잎이 두 개씩 묶여 나요.", "줄기 위쪽 껍질이 붉어요."],
	"clover": ["토끼풀", "작은 잎 세 장이 한 자루에 붙어요.", "흰 꽃이 공처럼 모여 피어요."],
	"moss": ["이끼", "꽃이 피지 않고 홀씨로 퍼져요.", "바위와 땅에 낮게 붙어 자라요."],
	"reed": ["갈대", "물가에서 자라는 키 큰 풀이에요.", "줄기 속이 비어 있고 마디가 있어요."],
	"fern": ["고사리", "꽃 없이 홀씨로 퍼지는 풀이에요.", "새잎은 돌돌 말려 올라와요."],
	# m63: 나무
	"sawtooth": ["상수리나무", "길쭉한 잎 가장자리에 바늘 같은 톱니가 있어요.", "둥근 도토리는 두 해에 걸쳐 익어요."],
	"mongolica": ["신갈나무", "잎자루가 아주 짧고 잎 가장자리가 물결 모양이에요.", "산 위쪽에서 흔히 만나는 참나무예요."],
	"corkoak": ["굴참나무", "껍질에 폭신한 코르크가 두껍게 발달해요.", "잎 뒷면이 희끗희끗해요."],
	"hornbeam": ["소사나무", "잎이 작고 줄기가 구불구불 자라요.", "강화도 참성단에는 천연기념물인 소사나무가 있어요."],
	"zelkova": ["느티나무", "가지가 둥근 우산처럼 넓게 퍼져요.", "마을 어귀에서 그늘을 만들어 주던 나무예요."],
	"azalea": ["진달래", "이른 봄, 잎보다 꽃이 먼저 피어요.", "볕이 드는 산비탈의 소나무 숲에 많아요."],
	"sorbus": ["팥배나무", "가을에 팥알 같은 붉은 열매가 달려요.", "꽃이 배꽃을 닮아 이런 이름이 붙었어요."],
	"sumac": ["붉나무", "가을이면 잎이 유난히 붉게 물들어요.", "잎줄기에 좁은 날개가 달려 있어요."],
	"styrax": ["때죽나무", "초여름에 흰 꽃이 아래를 보고 매달려요.", "둥근 열매도 조롱조롱 아래로 달려요."],
	"alder": ["오리나무", "물기가 많은 땅을 좋아해요.", "작은 솔방울처럼 생긴 열매가 달려요."],
	"brier": ["찔레나무", "줄기에 날카로운 가시가 있어요.", "가을에 작고 붉은 열매가 달려요."],
	"oleaster": ["보리수나무", "잎 뒷면에 은빛 비늘털이 있어요.", "가을에 붉은 열매가 익어요."],
	# 들풀
	"silvergrass": ["억새", "은빛 이삭이 한쪽으로 휘어 바람에 흔들려요.", "볕 드는 산등성이와 묵은 땅에 무리 지어 자라요."],
	"foxtail": ["강아지풀", "이삭이 강아지 꼬리를 닮았어요.", "길가와 밭둑에서 흔히 자라요."],
	"gujeolcho": ["구절초", "가을에 희고 큰 꽃이 줄기 끝에 피어요.", "잎이 잘게 갈라지고 향이 나요."],
	"ssukbu": ["쑥부쟁이", "연보랏빛 꽃이 갈라진 가지 끝마다 피어요.", "들국화라고 부르는 꽃 가운데 하나예요."],
	"sanguk": ["산국", "작고 노란 꽃이 다닥다닥 모여 피어요.", "향기가 진해서 벌이 많이 찾아와요."],
	"fleabane": ["개망초", "가운데가 노랗고 둘레가 희어 달걀꽃이라고도 해요.", "북아메리카에서 들어와 널리 퍼졌어요."],
	"dayflower": ["닭의장풀", "파란 꽃잎 두 장이 귀처럼 서 있어요.", "꽃 한 송이는 하루 만에 져요."],
	"smartweed": ["개여뀌", "분홍빛 작은 꽃이 이삭처럼 모여 달려요.", "볕이 드는 길가와 밭둑에 흔해요."],
	# 물가와 논
	"willow_old": ["왕버들", "물가에서 굵고 크게 자라는 버드나무예요.", "봄에 새로 나는 잎은 붉은빛이 돌아요."],
	"willow": ["버드나무", "잎이 좁고 길어요.", "물을 좋아해 물가에 뿌리를 내려요."],
	"zizania": ["줄", "얕은 물속에 뿌리를 내리고 빽빽하게 서요.", "물새가 숨고 둥지를 트는 곳이에요."],
	"cattail": ["애기부들", "소시지처럼 생긴 갈색 이삭이 달려요.", "이삭이 터지면 솜털 달린 씨앗이 날아가요."],
	"water_chestnut": ["마름", "마름모꼴 잎이 물 위에 둥글게 모여 떠요.", "잎자루가 통통해서 물에 잘 떠요."],
	"salvinia": ["생이가래", "물에 떠서 사는 고사리 무리예요.", "물속에 늘어진 것은 뿌리처럼 바뀐 잎이에요."],
	"euryale": ["가시연", "쟁반처럼 큰 잎에 가시가 돋아 있어요.", "자주색 꽃이 제 잎을 뚫고 올라오기도 해요."],
	"frogbit": ["자라풀", "잎 뒷면에 공기주머니가 있어 물에 떠요.", "잎이 자라를 닮아 붙은 이름이에요."],
	"nymphoides": ["어리연꽃", "물 위에 둥근 잎을 띄우고 살아요.", "이름은 연꽃과 비슷하지만 다른 무리예요."],
	"lily": ["수련", "물에 뜬 잎의 한쪽이 깊게 갈라져 있어요.", "꽃이 낮에 피고 밤에는 오므라들어요."],
	"duckweed": ["개구리밥", "아주 작은 잎이 물 위에 떠서 살아요.", "잎 아래로 가는 뿌리가 늘어져 있어요."],
	"rice": ["벼", "이삭이 여물면 고개를 숙여요.", "겉껍질을 벗긴 알갱이가 쌀이에요."],
}
## 그리는 모델의 종류 -> 식물. 모양마다 종이 다르면 배열(tree_broad 의 모양 번호 차례)
const DRAWN := {
	"clover_patch": "clover", "moss_cushion": "moss", "moss": "moss", "reed": "reed", "reed_bed": "reed", "fern": "fern",
	"tree_conifer": "pine", "wind_pine": "pine", "tree_broad": ["sawtooth", "mongolica", "sawtooth", "corkoak", "mongolica"],
	"hornbeam": "hornbeam", "zelkova": "zelkova", "azalea": "azalea", "sorbus": "sorbus", "sumac": "sumac", "styrax": "styrax", "alder": "alder",
	"flower_white": "gujeolcho", "flower_blue": "ssukbu", "flower_buttercup": "sanguk", "flower_bell": "fleabane", "flower_daisy": "dayflower", "flower_mixed": "smartweed",
	"willow_old": "willow_old", "willow_young": "willow", "willow_bush": "willow", "zizania": "zizania", "cattail": "cattail",
	"water_chestnut": "water_chestnut", "salvinia": "salvinia", "euryale": "euryale", "euryale_flower": "euryale", "frogbit": "frogbit",
	"nymphoides": "nymphoides", "silvergrass": "silvergrass", "lily_pads": "lily", "lily_flower": "lily", "duckweed": "duckweed", "rice": "rice",
}
## 생태 계산의 들풀(render/flora_view.gd) -> 식물
const GROWN := {"P02": "brier", "P03": "oleaster", "P04": "foxtail", "P05": "fleabane", "P06": "dayflower"}
const PAGE_ROWS := 5  # 공책 한 쪽에 적는 식물 수
const Fall := preload("res://render/tree_fall.gd")


## 발 앞 2.2 m 의 식물. {id, pos} 또는 {}. 0.5초가 지나거나 1.5 m 움직였을 때만 다시 찾는다
static func pick(host: Variant) -> Dictionary:
	if not (host is Node) or not (host.get("_player") is Node3D):
		return {}
	var player: Node3D = host.get("_player")
	var yaw: float = float(host.get("_drive_yaw")) if host.get("_drive_active") == true else float(host.get("_yaw"))
	var f: Vector3 = player.compute_move_direction(Vector2.DOWN, yaw)
	var front := Vector2(f.x, f.z).normalized()
	var body := Vector2(player.position.x, player.position.z)
	var now: int = Time.get_ticks_msec()
	var kept: Array = host.get_meta("plant_near", [])
	if not kept.is_empty() and now - int(kept[1]) < 500 and body.distance_to(kept[0]) < 1.5 and front.dot(kept[2]) > 0.9:
		return kept[3]
	var found: Dictionary = nearest(candidates(host, body, front), body, front)
	host.set_meta("plant_near", [body, now, front, found])
	return found


## 앞쪽 2.2 m 안에서 가장 가까운 것. 발밑(0.6 m)은 방향을 묻지 않는다
static func nearest(list: Array, body: Vector2, front: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for item: Dictionary in list:
		var at := Vector2(item["pos"].x, item["pos"].z)
		var d: float = at.distance_to(body)
		if d > REACH_M or d >= best_d or (d > 0.6 and (at - body).normalized().dot(front) < FRONT_DOT):
			continue
		best = item
		best_d = d
	return best


static func candidates(host: Node, body: Vector2, _front: Vector2) -> Array:
	var out: Array = []
	var assets: Dictionary = host.get_meta("scatter_assets", {})
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	var groups: Variant = view.get("_groups") if view is Object else null
	if groups is Dictionary and not (groups as Dictionary).is_empty():
		for size: float in [16.0, 64.0]:  # 흩뿌림 묶음은 16 m 나 64 m 칸이다(render/scatter_view.gd)
			var half: float = 0.0 if size == 16.0 else 1024.0
			var low := Vector2i(((body - Vector2(REACH_M, REACH_M) + Vector2(half, half)) / size).floor())
			var high := Vector2i(((body + Vector2(REACH_M, REACH_M) + Vector2(half, half)) / size).floor())
			for x: int in range(low.x, high.x + 1):
				for y: int in range(low.y, high.y + 1):
					for row: Array in _keys(host, view, assets, 0 if size == 16.0 else 1, Vector2i(x, y)):
						var g: Variant = (groups as Dictionary).get(row[0])
						if g != null:
							var shown: Dictionary = g if g.get("built", false) else g.get("old", {})
							_add(out, shown.get("node", null), row[1], body)
	# 산 위 숲과 무리 나무, 시작 숲, 집 곁 느티나무: 그린 모델로 이름을 안다
	var names: Dictionary = _names(host, assets)
	var ridge: Node = host.get_node_or_null("FarForest/RidgeForest")
	if ridge != null:
		for tile: Node in ridge.get_children():
			if tile.has_meta("mid") and (tile.get_meta("mid") as Vector2).distance_to(body) < 16.0 + REACH_M:
				_named(out, tile, names, body)
	var grove: Node = Fall._grove(host)
	if grove != null:
		_named(out, grove, names, body)
	var home: Variant = host.get_meta("homestead_root") if host.has_meta("homestead_root") else null
	if is_instance_valid(home) and home is Node:
		_add(out, (home as Node).get_node_or_null("Zelkova0"), "zelkova", body)
	# 물가에 따로 놓는 것: reed_bed, cattail_1, lily_pads_2 ...
	var beds: Node = host.get_node_or_null("WatersideView")
	if beds != null:
		for node: Node in beds.get_children():
			var label: String = String(node.name)
			var tail: int = label.rfind("_")
			if tail > 0 and label.substr(tail + 1).is_valid_int():
				label = label.left(tail)
			if DRAWN.has(label):
				_add(out, node, DRAWN[label], body)
	# 생태 계산의 들풀과 떨기
	var state: Variant = host.get_meta("flora_view_state") if host.has_meta("flora_view_state") else null
	var placed: Variant = (state as Dictionary).get("placements", {}) if state is Dictionary else {}
	for sid: String in GROWN:
		for one: Dictionary in (placed as Dictionary).get(sid, []):
			var pos: Vector3 = one["origin"]
			if absf(pos.x - body.x) <= REACH_M and absf(pos.z - body.y) <= REACH_M:
				out.append({"id": GROWN[sid], "pos": pos})
	return out


static func plant_of(kind: String, variant: int) -> String:
	var known: Variant = DRAWN.get(kind, "")
	if known is Array:
		return known[variant] if variant < (known as Array).size() else ""
	return known


## 칸 하나의 묶음 이름과 식물. 글자를 잇는 일이 느려 칸마다 한 번만 만든다
static func _keys(host: Node, view: Object, assets: Dictionary, unit_kind: int, unit: Vector2i) -> Array:
	var all: Dictionary = host.get_meta("plant_keys", {})
	if all.get("kinds", -1) != assets.size() or all.size() > 160:
		all = {"kinds": assets.size()}
		host.set_meta("plant_keys", all)
	var cell := Vector3i(unit_kind, unit.x, unit.y)
	if not all.has(cell):
		var rows: Array = []
		for kind: String in DRAWN:
			for variant: int in (assets.get(kind, []) as Array).size():
				var id: String = plant_of(kind, variant)
				if id != "":
					rows.append([view._key_str(unit_kind, unit, kind, variant), id])
		all[cell] = rows
	return all[cell]


## 모델 -> 식물
static func _names(host: Node, assets: Dictionary) -> Dictionary:
	var grove: Node = Fall._grove(host)
	var mark: Array = [assets.size(), grove.get_instance_id() if grove != null else 0]
	var kept: Array = host.get_meta("plant_names", [])
	if not kept.is_empty() and kept[0] == mark:
		return kept[1]
	var names: Dictionary = {}
	for book: Dictionary in [assets, grove.get_meta("solid_assets", {}) if grove != null else {}]:
		for kind: String in DRAWN:
			var variants: Array = book.get(kind, [])
			for variant: int in variants.size():
				var id: String = plant_of(kind, variant)
				if id != "" and variants[variant] is Dictionary:
					for mesh: Variant in (variants[variant] as Dictionary).get("lods", []):
						if mesh is Mesh:
							names[(mesh as Mesh).get_instance_id()] = id
	host.set_meta("plant_names", [mark, names])
	return names


static func _named(out: Array, parent: Node, names: Dictionary, body: Vector2) -> void:
	for child: Node in parent.get_children():
		var node := child as MultiMeshInstance3D
		if node == null or node.multimesh == null or node.multimesh.mesh == null:
			continue
		var id: String = names.get(node.multimesh.mesh.get_instance_id(), "")
		if id != "":
			_add(out, node, id, body)


static func _add(out: Array, node: Variant, id: String, body: Vector2) -> void:
	if not is_instance_valid(node) or not (node is MultiMeshInstance3D) or (node as MultiMeshInstance3D).multimesh == null:
		return
	var mmi: MultiMeshInstance3D = node
	var mm: MultiMesh = mmi.multimesh
	var buffer: PackedFloat32Array
	if not mm.has_meta("cpu_buffer") and not mm.has_meta("trace_buffer") and mmi.has_meta("trace_buffer"):
		buffer = mmi.get_meta("trace_buffer")
	else:
		buffer = Fall._buffer(mm)  # 벤 나무는 크기가 0 이다
	var stride: int = 16 if mm.use_custom_data else 12
	if mm.use_colors:
		stride += 4
	var base: Vector3 = mmi.position
	for k: int in range(0, buffer.size() - stride + 1, stride):
		if absf(base.x + buffer[k + 3] - body.x) <= REACH_M and absf(base.z + buffer[k + 11] - body.y) <= REACH_M and absf(buffer[k + 1]) + absf(buffer[k + 5]) + absf(buffer[k + 9]) > 0.0001:
			out.append({"id": id, "pos": base + Vector3(buffer[k + 3], buffer[k + 7], buffer[k + 11])})


static func seen(host: Variant) -> Array:
	if host != null and host.has_meta("notebook"):
		return (host.get_meta("notebook") as RefCounted).get_meta("plant_seen", [])
	return []


## 안내 글의 이름: 본 적이 있으면 그 이름, 아니면 "식물"
static func label(host: Variant, id: String) -> String:
	return str(PLANTS[id][0]) if seen(host).has(id) else "식물"


static func read(host: Variant, id: String) -> Dictionary:
	if not PLANTS.has(id):
		return {"ok": false, "code": "", "amount": 0}
	if host.has_meta("notebook"):
		var list: Array = seen(host).duplicate()
		if not list.has(id):
			list.append(id)
		(host.get_meta("notebook") as RefCounted).set_meta("plant_seen", list)
	show_card(host, id)
	return {"ok": true, "code": "", "amount": 0}


## 화면 아래쪽 작은 카드. 6초 뒤에 사라진다
static func show_card(host: Variant, id: String) -> Control:
	var hud: Variant = host.get("_hud")
	var parent: Node = hud if hud is Node else host
	var old: Node = parent.get_node_or_null("PlantCard")
	if old != null:
		parent.remove_child(old)
		old.queue_free()
	var card := PanelContainer.new()
	card.name = "PlantCard"
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.93, 0.89, 0.78, 0.94)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(16)
	card.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	card.add_child(box)
	var row: Array = PLANTS[id]
	for i: int in 3:
		var text := Label.new()
		text.text = str(row[i])
		text.add_theme_color_override("font_color", Color(0.16, 0.12, 0.07))
		text.add_theme_font_size_override("font_size", 28 if i == 0 else 19)
		box.add_child(text)
	parent.add_child(card)
	card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 150)
	card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	if card.is_inside_tree():
		var tween: Tween = card.create_tween()
		tween.tween_interval(CARD_SEC)
		tween.tween_callback(card.queue_free)
	return card


## 도감 한 쪽: 살핀 식물
static func pages(notebook: RefCounted) -> Array:
	var list: Array = notebook.get_meta("plant_seen", [])
	if list.is_empty():
		return []
	var out: Array = []
	var text: PackedStringArray = []
	for id: String in list:
		if not PLANTS.has(id):
			continue
		if text.is_empty():
			text.append("살핀 식물 (%d종)" % list.size())
		text.append("· " + str(PLANTS[id][0]) + ": " + str(PLANTS[id][2]))
		if text.size() > PAGE_ROWS:
			out.append({"page": 6, "sketch": "", "unknown": ["스케치"], "sentence": "\n".join(text)})
			text = []
	if not text.is_empty():
		out.append({"page": 6, "sketch": "", "unknown": ["스케치"], "sentence": "\n".join(text)})
	return out


## 저장에서 읽은 값을 골라 넣는다. 옛 저장에는 없다
static func restore(notebook: RefCounted, saved: Variant) -> void:
	var out: Array = []
	for v: Variant in (saved if saved is Array else []):
		if v is String and PLANTS.has(v) and not out.has(v):
			out.append(v)
	notebook.set_meta("plant_seen", out)
