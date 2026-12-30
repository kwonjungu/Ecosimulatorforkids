# file: scenes/main_extras.gd
# 만들어 두고 부르는 곳이 없던 것: 덧동작 묶음, 바닷가 게, 먼 섬 윤곽. scenes/main_effects.gd가 매 프레임 부른다.
extends RefCounted

const MainMotion := preload("res://scenes/main_motion.gd")
const ShoreCrabs := preload("res://render/shore_crabs.gd")
const Silhouette := preload("res://render/island_silhouette.gd")
const MotionFish := preload("res://scenes/motion_fish.gd")

const FlatLitter := preload("res://render/flat_litter.gd")

static func update(host: Node3D, player_pos: Vector3, delta: float) -> void:
	var world: Variant = host.get("_world")
	if not (world is Object) or not world.has_method("height_at") or not world.has_method("biome_at"):
		return
	MainMotion.ensure(host)
	_update_fish(host, world, Vector2(player_pos.x, player_pos.z), delta)
	if host.has_meta("scatter_assets"):
		FlatLitter.update(host, world, host.get_meta("scatter_assets"), Vector2(player_pos.x, player_pos.z))
	# 바닷가가 아니면 게 자리를 매 프레임 40번 찾게 되므로, 게가 없을 때는 30프레임에 한 번만 본다
	var crabs: Node = host.get_node_or_null("ShoreCrabs")
	if crabs == null or crabs.get_child_count() > 0 or Engine.get_process_frames() % 30 == 0:
		ShoreCrabs.update(host, world, Vector2(player_pos.x, player_pos.z), delta)
	if not host.has_meta("island_silhouette"):
		var made: RefCounted = Silhouette.new()
		host.set_meta("island_silhouette", made if bool(made.build(host, world).get("ok", false)) else null)
	var far: Variant = host.get_meta("island_silhouette") if host.has_meta("island_silhouette") else null
	if far is RefCounted:
		var camera: Camera3D = host.get_viewport().get_camera_3d() if host.is_inside_tree() else null
		far.update_camera(camera.global_position if camera != null else player_pos)

# 물고기 도약: setup과 네 인자 tick이 필요해 MainMotion이 돌리지 못한다. 월드가 바뀌면 다시 만든다
static func _update_fish(host: Node3D, world: Object, player_xz: Vector2, delta: float) -> void:
	var fish: Variant = host.get_meta("motion_fish") if host.has_meta("motion_fish") else null
	if fish != null and fish._world != world:
		fish.clear()
		host.remove_meta("motion_fish")
		fish = null
	var sim: Variant = host.get("_sim")
	if sim == null:
		return
	if fish == null:
		if not world.has_method("water_at"):
			return
		fish = MotionFish.new()
		if not bool(fish.setup(host, world).get("ok", false)):
			return
		host.set_meta("motion_fish", fish)
	fish.tick(delta, player_xz, int(sim.get_total_minutes()), sim.get_weather())
