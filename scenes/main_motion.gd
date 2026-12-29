# file: scenes/main_motion.gd
extends Node

const GameData = preload("res://core/game_data.gd")

const MODULES: Array = [
	"res://scenes/motion_held.gd", "res://scenes/motion_head.gd", "res://scenes/motion_look.gd",
	"res://scenes/motion_book.gd", "res://scenes/motion_landing.gd", "res://scenes/motion_weather.gd",
	"res://scenes/motion_breath.gd", "res://scenes/motion_ripple.gd", "res://scenes/motion_swim.gd",
	"res://scenes/motion_frog.gd", "res://scenes/motion_notice.gd",
	"res://scenes/motion_dust.gd", "res://scenes/motion_fish.gd", "res://scenes/motion_camp.gd",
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
	for path: String in MODULES:
		var res: Resource = GameData._asset(path)
		if res == null:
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
	for module: Variant in _modules:
		if module is Object:
			var obj: Object = module as Object
			if not _fits.has(obj):
				_fits[obj] = obj.has_method("tick") and _can_call_tick_with_two(obj)
			if _fits[obj]:
				obj.call("tick", host, delta)
