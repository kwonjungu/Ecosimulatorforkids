# file: scenes/main_motion.gd
extends Node

const GameData = preload("res://core/game_data.gd")

const MODULES: Array = [
	"res://scenes/motion_held.gd", "res://scenes/motion_look.gd",
	"res://scenes/motion_book.gd", "res://scenes/motion_landing.gd", "res://scenes/motion_weather.gd",
	"res://scenes/motion_breath.gd", "res://scenes/motion_ripple.gd", "res://scenes/motion_swim.gd",
	"res://scenes/motion_frog.gd", "res://scenes/motion_notice.gd", "res://scenes/motion_gaze.gd",
	"res://scenes/motion_dust.gd", "res://scenes/motion_fish.gd", "res://scenes/motion_camp.gd",
	"res://scenes/motion_wade.gd", "res://scenes/motion_rest.gd",
	"res://scenes/motion_head.gd",  # 늦게 도는 것 가운데 맨 마지막: 시선이 돌린 목을 아무도 덮지 않게
]

var _modules: Array = []
var _fits: Dictionary = {}  # 모듈 -> tick(host, delta)로 부를 수 있는가. get_method_list는 비싸서 한 번만 본다

static func ensure(host: Variant) -> Node:
	if host == null:
		return null
	if not is_instance_valid(host):
		return null
	if not (host is Node):
		return null
	var host_node: Node = host as Node
	var existing: Node = host_node.get_node_or_null("MainMotion") as Node
	if existing != null:
		return existing
	var script_res: Resource = GameData._asset("res://scenes/main_motion.gd")
	if script_res == null:
		return null
	if not (script_res is Script):
		return null
	var script: Script = script_res as Script
	if not script.can_instantiate():
		return null
	var bundle: Variant = script.new()
	if bundle == null:
		return null
	if not (bundle is Node):
		return null
	var bundle_node: Node = bundle as Node
	bundle_node.name = "MainMotion"
	bundle_node.process_priority = 100
	host_node.add_child(bundle_node)
	bundle_node.call("_load_modules")
	return bundle_node

func _load_modules() -> void:
	_modules.clear()
	_fits.clear()
	for path: String in MODULES:
		var res: Resource = GameData._asset(path)
		if res == null:
			push_warning("MainMotion: 모듈 파일이 없음 " + path)  # PATCH_one_pose_order가 모두 있는지 본다
			continue
		if not (res is Script):
			continue
		var script: Script = res as Script
		if not script.can_instantiate():
			continue
		var instance: Variant = script.new()
		if instance == null:
			continue
		_modules.append(instance)

## 불러온 뒤: 모듈이 앞 플레이에서 쥔 것을 비운다
func reset_state() -> void:
	for module: Variant in _modules:
		if module is Object and (module as Object).has_method("reset"):
			(module as Object).call("reset", get_parent())

func _can_call_tick_with_two(module: Object) -> bool:
	var methods: Array = module.get_method_list()
	for method: Dictionary in methods:
		if String(method.get("name", "")) == "tick":
			var args: Array = method.get("args", [])
			if args.size() < 2:
				return false
			var defaults: Array = method.get("default_args", [])
			var required: int = args.size() - defaults.size()
			return required <= 2
	return false

func _process(delta: float) -> void:
	var host: Node = get_parent()
	if host == null:
		return
	if host.has_method("_set_title_pause") and not host.is_processing():
		return  # 시작 화면에서는 몸짓도 멈춘다
	var late: Array = []  # 목과 머리는 몸통, 팔 다음에
	for module: Variant in _modules:
		if module is Object:
			var obj: Object = module as Object
			if not _fits.has(obj):
				_fits[obj] = _kind_of(obj)
			match int(_fits[obj]):
				1: obj.call("tick", host, delta)
				2: late.append(obj)
				3: _call_frog(obj, host, delta)
	for obj: Object in late:
		obj.call("tick", host, delta)

## 0 부를 수 없음, 1 tick(host, delta), 2 늦게 부름, 3 개구리(인자 여섯)
func _kind_of(obj: Object) -> int:
	if not obj.has_method("tick"):
		return 0
	if _can_call_tick_with_two(obj):
		return 2 if obj.get_script() != null and (obj.get_script() as Script).get_script_constant_map().get("LATE", false) else 1
	for method: Dictionary in obj.get_method_list():
		if String(method.get("name", "")) == "tick" and (method.get("args", []) as Array).size() == 6:
			return 3
	return 0  # motion_fish는 main_extras가 따로 부른다

func _call_frog(obj: Object, host: Node, delta: float) -> void:
	var views: Variant = (host.get_meta("animal_views") if host.has_meta("animal_views") else null)
	var renderer: Variant = (host.get_meta("animal_renderer") if host.has_meta("animal_renderer") else null)
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (views is Dictionary) or not (renderer is Object) or not (world is Object) or not (sim is Object):
		return
	var species: Variant = (renderer as Object).get("_species")
	if species is Dictionary:
		obj.call("tick", views, species, world, int((sim as Object).call("get_total_minutes")), (sim as Object).call("get_weather"), delta)
