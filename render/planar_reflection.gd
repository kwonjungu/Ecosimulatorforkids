# file: render/planar_reflection.gd
extends RefCounted

const MAX_DISTANCE_M := 120.0
const WATER_LAYER_BIT := 1 << 19
const UNDERWATER_LAYER_BIT := 1 << 18
const VIEW_MARGIN_DEG := 10.0

var _parent: Node = null
var _viewport: SubViewport = null
var _mirror_camera: Camera3D = null
var _water_layer_mask: int = WATER_LAYER_BIT
var _underwater_layer_mask: int = UNDERWATER_LAYER_BIT
var _active: bool = false
var _render_count: int = 0
var _cache_valid: bool = false
var _last_cam_pos: Vector3 = Vector3.ZERO
var _last_forward: Vector3 = Vector3.ZERO
var _last_water_y: float = 0.0
var _last_fov: float = 0.0
var _last_viewport_size: Vector2i = Vector2i.ZERO
var _last_quality: String = ""
var _last_cull_mask: int = 0
var _mirror_environment: Environment = null

static func compute_mirror_transform(cam_transform: Transform3D, water_y: float) -> Transform3D:
	var origin: Vector3 = cam_transform.origin
	var mirror_pos: Vector3 = Vector3(origin.x, 2.0 * water_y - origin.y, origin.z)
	var fwd: Vector3 = -cam_transform.basis.z.normalized()
	var right: Vector3 = cam_transform.basis.x.normalized()
	var m_fwd: Vector3 = Vector3(fwd.x, -fwd.y, fwd.z).normalized()
	var m_right: Vector3 = Vector3(right.x, -right.y, right.z).normalized()
	var m_up: Vector3 = m_right.cross(m_fwd).normalized()
	return Transform3D(Basis(m_right, m_up, -m_fwd), mirror_pos)

static func should_update(cam_pos: Vector3, water_y: float, quality: String = "HIGH", max_dist_m: float = MAX_DISTANCE_M) -> bool:
	if quality != "MEDIUM" and quality != "HIGH":
		return false
	if not is_finite(cam_pos.x) or not is_finite(cam_pos.y) or not is_finite(cam_pos.z):
		return false
	if not is_finite(water_y):
		return false
	if not is_finite(max_dist_m):
		return false
	if cam_pos.y <= water_y:
		return false
	if cam_pos.y - water_y > max_dist_m:
		return false
	return true

static func compute_viewport_size(window_size: Vector2i) -> Vector2i:
	return Vector2i(maxi(1, window_size.x / 2), maxi(1, window_size.y / 2))

static func compute_reflection_cull_mask(base_mask: int, water_layer_mask: int = WATER_LAYER_BIT, underwater_layer_mask: int = UNDERWATER_LAYER_BIT) -> int:
	return base_mask & (~(water_layer_mask | underwater_layer_mask))

## 10도 넓힌 시야의 네 옆면. [바깥쪽 법선, 법선·카메라 자리]
static func view_planes(cam: Transform3D, fov_deg: float, aspect: float) -> Array:
	var half_v: float = deg_to_rad(fov_deg * 0.5)
	var half_h: float = atan(tan(half_v) * aspect) + deg_to_rad(VIEW_MARGIN_DEG)
	half_v += deg_to_rad(VIEW_MARGIN_DEG)
	var planes: Array = []
	for local: Vector3 in [Vector3(cos(half_h), 0.0, sin(half_h)), Vector3(-cos(half_h), 0.0, sin(half_h)), Vector3(0.0, cos(half_v), sin(half_v)), Vector3(0.0, -cos(half_v), sin(half_v))]:
		var normal: Vector3 = cam.basis.orthonormalized() * local
		planes.append([normal, normal.dot(cam.origin)])
	return planes

static func box_in_view(box: AABB, planes: Array) -> bool:
	var half: Vector3 = box.size * 0.5
	var center: Vector3 = box.position + half
	for plane: Array in planes:
		var normal: Vector3 = plane[0]
		if normal.dot(center) - normal.abs().dot(half) > float(plane[1]):
			return false
	return true

## 물 조각이나 갯바위 웅덩이가 하나라도 시야에 걸리는가. 알 수 없으면 참(그린다)
static func water_in_view(world: Object, camera: Camera3D, aspect: float) -> bool:
	if world == null or camera == null or not camera.is_inside_tree() or not world.has_method("get_water_view"):
		return true
	var view: Variant = world.call("get_water_view")
	var chunks: Variant = view.get("_attached") if view is Object else null
	var terrain: Variant = world.get("_terrain_nodes")
	if not (chunks is Dictionary) or not (terrain is Dictionary):
		return true
	var planes: Array = view_planes(camera.global_transform, camera.fov, aspect)
	for root: Variant in (chunks as Dictionary).values():
		if root is Node and is_instance_valid(root) and _any_mesh_in_view(root as Node, planes):
			return true
	for coord: Variant in (terrain as Dictionary):
		var mi: Variant = (terrain as Dictionary)[coord]
		if mi is Node and is_instance_valid(mi):
			var pools: Node = (mi as Node).get_node_or_null("TidePools_%d_%d" % [coord.x, coord.y])
			if pools != null and _any_mesh_in_view(pools, planes):
				return true
	return false

static func _any_mesh_in_view(root: Node, planes: Array) -> bool:
	for child: Node in root.get_children():
		var mesh: MeshInstance3D = child as MeshInstance3D
		# 평면 반사는 호수와 습지 물에만 쓴다. 바다나 강만 보이면 그릴 까닭이 없다
		if mesh != null and String(mesh.name).begins_with("Water_") and not String(mesh.name) in ["Water_LAKE", "Water_WETLAND"]:
			continue
		if mesh != null and mesh.is_inside_tree() and box_in_view(mesh.global_transform * mesh.get_aabb(), planes):
			return true
	return false

## 물이 화면에 없는 동안: 그리지 않고, 다시 보이면 그 프레임에 새로 그린다
func rest() -> void:
	_set_update_mode(SubViewport.UPDATE_DISABLED)
	_cache_valid = false

func _set_update_mode(mode: int) -> void:
	if _viewport != null and is_instance_valid(_viewport):
		_viewport.render_target_update_mode = mode

func _create_resources() -> void:
	_viewport = SubViewport.new()
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_viewport.positional_shadow_atlas_size = 0
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _parent != null:
		_parent.add_child(_viewport)
	_mirror_camera = Camera3D.new()
	_mirror_camera.name = "PlanarMirrorCamera"
	_viewport.add_child(_mirror_camera)

func setup(parent: Node, water_layer_mask: int = WATER_LAYER_BIT, underwater_layer_mask: int = UNDERWATER_LAYER_BIT) -> void:
	if _viewport != null or _mirror_camera != null:
		dispose()
	_parent = parent
	_water_layer_mask = water_layer_mask
	_underwater_layer_mask = underwater_layer_mask
	_create_resources()

func update(main_cam: Camera3D, water_y: float, window_size: Vector2i, quality: String = "HIGH", force_update: bool = false) -> Dictionary:
	var base_mask: int = 0xFFFFFFFF
	var cam_pos: Vector3 = Vector3.ZERO
	var cam_transform: Transform3D = Transform3D()
	if main_cam != null:
		base_mask = main_cam.cull_mask
		if main_cam.is_inside_tree():
			cam_pos = main_cam.global_position
			cam_transform = main_cam.global_transform
		else:
			cam_pos = main_cam.transform.origin
			cam_transform = main_cam.transform
	_sync_mirror_environment(main_cam)
	var cull_mask: int = compute_reflection_cull_mask(base_mask, _water_layer_mask, _underwater_layer_mask)
	var vp_size: Vector2i = compute_viewport_size(window_size)
	var mirror_transform: Transform3D = Transform3D()
	if main_cam != null:
		mirror_transform = compute_mirror_transform(cam_transform, water_y)
	if main_cam == null or not should_update(cam_pos, water_y, quality, MAX_DISTANCE_M):
		_set_update_mode(SubViewport.UPDATE_DISABLED)
		_active = false
		_cache_valid = false
		return {
			"updated": false,
			"skipped_unchanged": false,
			"mirror_transform": mirror_transform,
			"viewport_size": vp_size,
			"cull_mask": cull_mask,
		}
	var forward: Vector3 = -cam_transform.basis.z.normalized()
	var fov: float = main_cam.fov
	if _cache_valid and not force_update:
		var pos_changed: bool = _last_cam_pos.distance_to(cam_pos) > 0.01
		var fwd_changed: bool = _last_forward.distance_to(forward) > 0.002
		var water_changed: bool = absf(water_y - _last_water_y) > 0.005
		var fov_changed: bool = absf(fov - _last_fov) > 0.05
		var size_changed: bool = vp_size != _last_viewport_size
		var quality_changed: bool = quality != _last_quality
		var mask_changed: bool = cull_mask != _last_cull_mask
		if not pos_changed and not fwd_changed and not water_changed and not fov_changed and not size_changed and not quality_changed and not mask_changed:
			_set_update_mode(SubViewport.UPDATE_DISABLED)
			_active = true
			return {
				"updated": false,
				"skipped_unchanged": true,
				"mirror_transform": mirror_transform,
				"viewport_size": vp_size,
				"cull_mask": cull_mask,
			}
	if _viewport == null or _mirror_camera == null:
		_create_resources()
	if _mirror_camera != null and _mirror_environment != null:
		_mirror_camera.environment = _mirror_environment
	if _viewport == null or _mirror_camera == null:
		_active = false
		_cache_valid = false
		return {
			"updated": false,
			"skipped_unchanged": false,
			"mirror_transform": mirror_transform,
			"viewport_size": vp_size,
			"cull_mask": cull_mask,
		}
	if _viewport.size != vp_size:
		_viewport.size = vp_size
	_mirror_camera.fov = main_cam.fov
	_mirror_camera.near = main_cam.near
	_mirror_camera.far = main_cam.far
	_mirror_camera.projection = main_cam.projection
	_mirror_camera.cull_mask = cull_mask
	if _mirror_camera.is_inside_tree():
		_mirror_camera.global_transform = mirror_transform
	else:
		_mirror_camera.transform = mirror_transform
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_render_count += 1
	_active = true
	_cache_valid = true
	_last_cam_pos = cam_pos
	_last_forward = forward
	_last_water_y = water_y
	_last_fov = fov
	_last_viewport_size = vp_size
	_last_quality = quality
	_last_cull_mask = cull_mask
	return {
		"updated": true,
		"skipped_unchanged": false,
		"mirror_transform": mirror_transform,
		"viewport_size": vp_size,
		"cull_mask": cull_mask,
	}

func invalidate() -> void:
	_cache_valid = false

func get_render_count() -> int:
	return _render_count

func get_texture() -> Texture2D:
	if _viewport != null and is_instance_valid(_viewport):
		return _viewport.get_texture()
	return null

func get_viewport() -> SubViewport:
	if _viewport != null and is_instance_valid(_viewport):
		return _viewport
	return null

func get_mirror_camera() -> Camera3D:
	if _mirror_camera != null and is_instance_valid(_mirror_camera):
		return _mirror_camera
	return null

func is_active() -> bool:
	return _active and _viewport != null and is_instance_valid(_viewport)

func dispose() -> void:
	if _mirror_camera != null and is_instance_valid(_mirror_camera):
		if _mirror_camera.get_parent() != null:
			_mirror_camera.get_parent().remove_child(_mirror_camera)
		_mirror_camera.free()
	_mirror_camera = null
	if _viewport != null and is_instance_valid(_viewport):
		if _viewport.get_parent() != null:
			_viewport.get_parent().remove_child(_viewport)
		_viewport.free()
	_viewport = null
	_parent = null
	_active = false
	_render_count = 0
	_cache_valid = false
	_last_cam_pos = Vector3.ZERO
	_last_forward = Vector3.ZERO
	_last_water_y = 0.0
	_last_fov = 0.0
	_last_viewport_size = Vector2i.ZERO
	_last_quality = ""
	_last_cull_mask = 0
	_mirror_environment = null


func _resolve_main_environment(main_cam: Camera3D) -> Environment:
	if main_cam == null:
		return null
	if main_cam.environment != null:
		return main_cam.environment
	if main_cam.is_inside_tree():
		var world: World3D = main_cam.get_world_3d()
		if world != null and world.environment != null:
			return world.environment
	return null


func _sync_mirror_environment(main_cam: Camera3D) -> void:
	var source: Environment = _resolve_main_environment(main_cam)
	if source == null:
		return
	if _mirror_environment == null:
		var duplicated: Environment = source.duplicate() as Environment
		if duplicated == null:
			return
		_mirror_environment = duplicated
	var target: Environment = _mirror_environment
	target.ssao_enabled = false
	target.ssil_enabled = false
	target.ssr_enabled = false
	target.sdfgi_enabled = false
	target.glow_enabled = false
	target.volumetric_fog_enabled = false
	target.adjustment_enabled = false
	target.background_mode = source.background_mode
	target.background_color = source.background_color
	target.background_energy_multiplier = source.background_energy_multiplier
	target.background_intensity = source.background_intensity
	target.background_canvas_max_layer = source.background_canvas_max_layer
	target.sky = source.sky
	target.sky_custom_fov = source.sky_custom_fov
	target.sky_rotation = source.sky_rotation
	target.reflected_light_source = source.reflected_light_source
	target.ambient_light_source = source.ambient_light_source
	target.ambient_light_color = source.ambient_light_color
	target.ambient_light_energy = source.ambient_light_energy
	target.ambient_light_sky_contribution = source.ambient_light_sky_contribution
	target.fog_enabled = source.fog_enabled
	target.fog_mode = source.fog_mode
	target.fog_light_color = source.fog_light_color
	target.fog_light_energy = source.fog_light_energy
	target.fog_sun_scatter = source.fog_sun_scatter
	target.fog_density = source.fog_density
	target.fog_aerial_perspective = source.fog_aerial_perspective
	target.fog_sky_affect = source.fog_sky_affect
	target.fog_height = source.fog_height
	target.fog_height_density = source.fog_height_density
	target.fog_depth_curve = source.fog_depth_curve
	target.fog_depth_begin = source.fog_depth_begin
	target.fog_depth_end = source.fog_depth_end
	target.tonemap_mode = source.tonemap_mode
	target.tonemap_exposure = source.tonemap_exposure
	target.tonemap_white = source.tonemap_white
	if _mirror_camera != null and is_instance_valid(_mirror_camera):
		_mirror_camera.environment = _mirror_environment
