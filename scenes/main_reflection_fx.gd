# file: scenes/main_reflection_fx.gd
extends RefCounted

const PlanarReflection := preload("res://render/planar_reflection.gd")
const Water := preload("res://world/water.gd")
const WaterView := preload("res://render/water_view.gd")

func update(host: Variant) -> Dictionary:
	if host == null or not (host is Node):
		return {"ok": false}
	if not host.has_method("get_player") or not host.has_method("get_world_builder") or not host.has_method("get_simulation"):
		return {"ok": false}
	var player: Variant = host.get_player()
	if player == null or not (player is Node):
		return {"ok": false}
	var world: Variant = host.get_world_builder()
	if world == null or not is_instance_valid(world):
		return {"ok": false}
	var sim: Variant = host.get_simulation()
	if sim == null or not is_instance_valid(sim):
		return {"ok": false}
	var camera: Camera3D = (host._player_part("Camera3D") if host.has_method("_player_part") else player.find_child("Camera3D", true, false)) as Camera3D
	if camera == null:
		return {"ok": false}

	var pr: Variant = host.get_meta("planar_reflection") if host.has_meta("planar_reflection") else null
	if pr == null or not is_instance_valid(pr) or not pr.has_method("update") or not pr.has_method("is_active"):
		pr = PlanarReflection.new()
		pr.setup(host)
		host.set_meta("planar_reflection", pr)

	var quality: String = "HIGH"
	if host.has_method("get_settings"):
		var settings: Variant = host.get_settings()
		if settings != null and is_instance_valid(settings) and settings.has_method("get_state"):
			var state: Variant = settings.get_state()
			if state is Dictionary:
				var tier: Variant = state.get("graphics_tier", "HIGH")
				if tier == "LOW" or tier == "MEDIUM" or tier == "HIGH":
					quality = str(tier)

	WaterView.ssr_steps = WaterView.ssr_steps_low if quality == "LOW" else (14 if quality == "MEDIUM" else 20)

	var minute: int = 0
	var minute_found: bool = false
	if sim.has_method("get_total_minutes"):
		minute = int(sim.get_total_minutes()) % 1440
		minute_found = true
	if not minute_found and sim.has_method("get_state_view"):
		var state_view: Variant = sim.get_state_view()
		if state_view is Dictionary and state_view.has("minute_of_day"):
			minute = int(state_view["minute_of_day"])
			minute_found = true

	var weather: Dictionary = {}
	if sim.has_method("get_weather"):
		var weather_result: Variant = sim.get_weather()
		if weather_result is Dictionary:
			weather = weather_result

	var waterways: Dictionary = {}
	if world.has_method("get_world_data"):
		var world_data: Variant = world.get_world_data()
		if world_data is Dictionary:
			var waterways_result: Variant = world_data.get("waterways", {})
			if waterways_result is Dictionary:
				waterways = waterways_result

	var cam_pos: Vector3 = camera.global_position if camera.is_inside_tree() else camera.transform.origin
	# 가장 가까운 물의 높이는 0.5m 넘게 움직였거나 분이나 날씨가 바뀐 때만 다시 찾는다.
	var look_at: Vector2 = Vector2(cam_pos.x, cam_pos.z)
	var look_key: Array = [minute, weather.hash(), waterways.size()]
	var found_level: Dictionary = host.get_meta("still_level") if host.has_meta("still_level") else {}
	if found_level.is_empty() or found_level["key"] != look_key or look_at.distance_to(found_level["at"]) > 0.5:
		found_level = {"key": look_key, "at": look_at, "y": Water.nearest_still_level(look_at, minute, weather, waterways, 120.0)}
		host.set_meta("still_level", found_level)
	var water_y: float = found_level["y"]

	var win_size: Vector2i = Vector2i(1280, 720)
	if host.is_inside_tree():
		var viewport: Viewport = host.get_viewport()
		if viewport != null:
			var vr: Vector2 = viewport.get_visible_rect().size
			if is_finite(vr.x) and is_finite(vr.y) and vr.x >= 2.0 and vr.y >= 2.0:
				win_size = Vector2i(int(vr.x), int(vr.y))

	var upd: Dictionary = {}
	# 한 번도 안 그렸으면 시야와 상관없이 그린다(물 재질에 그림이 있어야 한다)
	# 그릴 조건(화질, 거리, 물 밖)이 깨졌으면 쉬게 두지 않고 update 로 보내 끈다
	if pr.is_active() and PlanarReflection.should_update(cam_pos, water_y, quality) and not PlanarReflection.water_in_view(world, camera, float(win_size.x) / float(win_size.y)):
		pr.rest()
	else:
		upd = pr.update(camera, water_y, win_size, quality)
	var updated: bool = bool(upd.get("updated", false))
	var render_count: int = int(pr.get_render_count()) if pr.has_method("get_render_count") else 0

	var active: bool = false
	var texture: Texture2D = null
	if pr.has_method("is_active") and pr.is_active() and pr.has_method("get_texture"):
		texture = pr.get_texture() as Texture2D
		active = texture != null

	if active:
		if world.has_method("update_water_params"):
			var clock: Variant = host.get("_time_sec")
			world.update_water_params(minute, weather, Vector2(1.0, 0.3), texture, 0.7, float(clock) if clock is float else -1.0)
		return {"ok": true, "active": true, "updated": updated, "quality": quality, "water_y": water_y, "strength": 0.7, "render_count": render_count}

	if world.has_method("get_water_view"):
		var water_view: Variant = world.get_water_view()
		if water_view != null and is_instance_valid(water_view) and water_view.has_method("clear_planar_reflection"):
			water_view.clear_planar_reflection()

	return {"ok": true, "active": false, "updated": updated, "quality": quality, "water_y": water_y, "strength": 0.0, "render_count": render_count}
