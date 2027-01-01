# file: render/player_tracks.gd
extends RefCounted

const PrintArt := preload("res://render/print_art.gd")
const StepGround := preload("res://render/step_ground.gd")

const MAX_PRINTS: int = 64
const STEP_DISTANCE: float = 0.75
const JUMP_DISTANCE: float = 2.0
const LIFT: float = 0.015
const PRINT_SIZE: Vector2 = Vector2(0.13, 0.29)
const FOOT_APART: float = 0.085  # 걷는 선에서 한 발까지


func update(host: Variant, delta: float) -> Dictionary:
	if host == null or not is_instance_valid(host) or not (host is Node):
		return {"ok": false}
	var host_node: Node = host as Node
	var host_obj: Object = host as Object
	var player_value: Variant = host_obj.get("_player")
	if player_value == null or not (player_value is Node3D) or not is_instance_valid(player_value as Node3D):
		return {"ok": false}
	var world_value: Variant = host_obj.get("_world")
	if world_value == null or not (world_value is Object) or not (world_value as Object).has_method("biome_at") or not (world_value as Object).has_method("height_at"):
		return {"ok": false}
	var player: Node3D = player_value as Node3D
	var world: Object = world_value as Object
	var root: Node3D = _ensure_root(host_node, host_obj)
	var pos: Vector3 = player.position
	var xz: Vector2 = Vector2(pos.x, pos.z)
	var placed: int = 0
	var has_last: bool = false
	var last: Vector2 = xz
	if host_obj.has_meta("player_tracks_last"):
		var last_value: Variant = host_obj.get_meta("player_tracks_last")
		if last_value is Vector2:
			last = last_value as Vector2
			has_last = true
	if not has_last:
		last = xz
	else:
		var diff: Vector2 = xz - last
		var dist: float = diff.length()
		if not is_finite(dist) or dist > JUMP_DISTANCE:
			last = xz
		elif dist >= STEP_DISTANCE:
			var dir: Vector2 = diff / dist
			var remaining: float = dist
			var anchor: Vector2 = last
			while remaining >= STEP_DISTANCE:
				anchor += dir * STEP_DISTANCE
				remaining -= STEP_DISTANCE
				if _is_sand(host_obj, world, anchor):
					_add_print(root, host_obj, world, anchor, dir, pos.y)
					placed += 1
			last = anchor
	host_obj.set_meta("player_tracks_last", last)
	return {"ok": true, "placed": placed, "count": root.get_child_count()}


func _ensure_root(host_node: Node, host_obj: Object) -> Node3D:
	if host_obj.has_meta("player_tracks_root"):
		var value: Variant = host_obj.get_meta("player_tracks_root")
		if value is Node3D and is_instance_valid(value as Node3D):
			var existing: Node3D = value as Node3D
			if existing.get_parent() == host_node:
				return existing
	var root: Node3D = Node3D.new()
	root.name = "PlayerTracks"
	host_node.add_child(root)
	host_obj.set_meta("player_tracks_root", root)
	return root


func _is_sand(host_obj: Object, world: Object, xz: Vector2) -> bool:
	# 군계 이름이 아니라 보이는 땅으로 가른다. 눈앞의 모래밭 칸이 "숲"이라 발자국이 하나도 안 남던 것(12-31)
	var ground_kind: String = StepGround.at(world, xz)
	if not ground_kind in ["sand", "mud"]:
		return false
	if ground_kind == "mud" and StepGround.rocky >= 0.07:  # 자갈 깔린 펄: 자국이 검은 구멍이나 뜬 원반처럼 보였다(m9)
		return false
	if not world.has_method("water_at"):
		return true
	var sim: Variant = host_obj.get("_sim")
	if not (sim is Object) or not is_instance_valid(sim) or not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return true
	var minute: int = sim.call("get_total_minutes")
	var weather: Dictionary = sim.call("get_weather")
	var water: Dictionary = world.call("water_at", xz, minute, weather)
	var ground: float = float(world.height_at(xz))
	return is_finite(ground) and (String(water.get("kind", "")) == "DRY" or float(water["surface_y"]) <= ground)

func _add_print(root: Node3D, host_obj: Object, world: Object, xz: Vector2, dir: Vector2, fallback_y: float) -> void:
	var mesh: PlaneMesh = PlaneMesh.new()
	mesh.size = PRINT_SIZE
	mesh.material = _print_material(host_obj)
	var mi: MeshInstance3D = MeshInstance3D.new()
	var next_number: int = 1
	if host_obj.has_meta("player_tracks_next"):
		var next_value: Variant = host_obj.get_meta("player_tracks_next")
		if next_value is int or next_value is float:
			next_number = int(next_value)
	mi.name = "Footprint%d" % next_number
	host_obj.set_meta("player_tracks_next", next_number + 1)
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var foot: Vector2 = xz + Vector2(-dir.y, dir.x) * (FOOT_APART if next_number % 2 == 1 else -FOOT_APART)  # 왼발 오른발
	var ground_y: float = fallback_y
	var height_value: Variant = world.call("height_at", foot)
	if height_value is float or height_value is int:
		var h: float = float(height_value)
		if is_finite(h):
			ground_y = h
	mi.position = Vector3(foot.x, ground_y + LIFT, foot.y)
	mi.rotation = Vector3(0.0, atan2(-dir.x, -dir.y), 0.0)
	root.add_child(mi)
	while root.get_child_count() > MAX_PRINTS:
		var oldest: Node = root.get_child(0)
		root.remove_child(oldest)
		oldest.free()


func _print_material(_host_obj: Object) -> ShaderMaterial:
	var material: ShaderMaterial = PrintArt.material("boot")
	material.set_shader_parameter("shallow", 1.0)  # 흙과 모래에 얕게 눌린 자국
	return material
