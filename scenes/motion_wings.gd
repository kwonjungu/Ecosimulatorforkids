# file: scenes/motion_wings.gd
extends RefCounted

# Heron flight: feathered wings in the body's own grey, and a flying posture for the standing skeleton
# (body level, neck folded into an S, legs trailing behind). Colors are sRGB.
const WingMesh := preload("res://scenes/heron_wing_mesh.gd")   # built in Blender
const BODY_PITCH := -0.56          # rad about the sideways axis: the standing body leans about 38 degrees
# bone -> where it points in flight (model space, -Z is forward). Parents come before children.
const AIM := {
	"neck0": Vector3(0.0, -0.35, -1.0), "neck1": Vector3(0.0, 1.0, 0.9), "neck2": Vector3(0.0, 0.7, 0.6), "neck3": Vector3(0.0, 0.0, -1.0),
	"H_thigh_L": Vector3(0.0, -0.45, 1.0), "H_up_L": Vector3(0.0, -0.2, 1.0), "H_lo_L": Vector3(0.0, -0.06, 1.0), "H_foot_L": Vector3(0.0, -0.1, 1.0),
	"H_thigh_R": Vector3(0.0, -0.45, 1.0), "H_up_R": Vector3(0.0, -0.2, 1.0), "H_lo_R": Vector3(0.0, -0.06, 1.0), "H_foot_R": Vector3(0.0, -0.1, 1.0),
}
const NEXT := {
	"neck0": "neck1", "neck1": "neck2", "neck2": "neck3", "neck3": "head",
	"H_thigh_L": "H_up_L", "H_up_L": "H_lo_L", "H_lo_L": "H_foot_L", "H_foot_L": "H_toe_L",
	"H_thigh_R": "H_up_R", "H_up_R": "H_lo_R", "H_lo_R": "H_foot_R", "H_foot_R": "H_toe_R",
}
const POSED := ["pelvis", "spine", "chest", "wing_L", "wing_R", "neck0", "neck1", "neck2", "neck3", "head",
	"H_thigh_L", "H_up_L", "H_lo_L", "H_foot_L", "H_thigh_R", "H_up_R", "H_lo_R", "H_foot_R"]

# Fishing on the ground: the neck as it watches the water and as it strikes (model space, -Z is forward)
const STARE := {"neck0": Vector3(0.0, 0.05, -1.0), "neck1": Vector3(0.0, 0.8, -0.5), "neck2": Vector3(0.0, 0.2, -1.0), "neck3": Vector3(0.0, -0.3, -1.0)}
const STRIKE := {"neck0": Vector3(0.0, -0.75, -1.0), "neck1": Vector3(0.0, -1.0, -0.8), "neck2": Vector3(0.0, -1.0, -0.6), "neck3": Vector3(0.0, -1.0, -0.45)}
const STRIKE_S := 0.1
const HOLD_S := 0.25
const LIFT_S := 0.8

var _rng := RandomNumberGenerator.new()
var _material: StandardMaterial3D = null
var _pose: Dictionary = {}   # skeleton instance id -> {bone index: flying local rotation}

func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	if not host.has_meta("animal_views") or not host.has_meta("animal_renderer"):
		return {"ok": false}
	var world: Variant = host.get("_world")
	if world == null or not world.has_method("height_at"):
		return {"ok": false}
	var views: Variant = host.get_meta("animal_views")
	var renderer: Variant = host.get_meta("animal_renderer")
	if not (views is Dictionary) or renderer == null:
		return {"ok": false}
	var species: Variant = renderer.get("_species")
	if not (species is Dictionary):
		return {"ok": false}
	var dt: float = clampf(delta, 0.0, 0.1) if is_finite(delta) else 0.0
	var count: int = 0
	for key: Variant in views:
		if str(species.get(key, "")) != "A08":
			continue
		var node: Variant = views[key]
		if not is_instance_valid(node) or not (node is Node3D):
			continue
		var view: Node3D = node
		var height: float = view.position.y - float(world.height_at(Vector2(view.position.x, view.position.z)))
		if height < 1.0:
			_stalk(view, dt)
		preload("res://render/heron_wade.gd").tick(view, world, dt)
		var wings: Node3D = view.get_node_or_null("Wings") as Node3D
		if height > 3.0:
			if wings == null:
				wings = _build(view)
			wings.visible = true
		elif height < 1.0 and wings != null:
			wings.visible = false
		if wings == null:
			continue
		var state: Dictionary = wings.get_meta("state")
		var was: float = state.get("fly", 0.0)
		# take-off: the legs hang for the first beats and fold back over about a second
		var fly: float = move_toward(was, 1.0 if wings.visible else 0.0, (0.9 if wings.visible else 4.0) * dt)
		state["fly"] = fly
		if wings.visible or was > 0.0:
			var sk: Skeleton3D = _skeleton(view)
			if sk != null:
				_shape(sk, fly)
				if wings.visible:
					_fold_own_wings(sk)
				_attach(view, sk, wings)
		if wings.visible:
			count += 1
			_flap(wings, dt)
	return {"ok": true, "count": count}

func _skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child: Node in node.get_children():
		var found: Skeleton3D = _skeleton(child)
		if found != null:
			return found
	return null

# Flying rotations are worked out once from the rest pose, so writing them again never adds up.
func _targets(sk: Skeleton3D) -> Dictionary:
	var id: int = sk.get_instance_id()
	if _pose.has(id):
		return _pose[id]
	var turned: Dictionary = {}   # bone index -> global rotation in flight
	var out: Dictionary = {}
	for bone: String in POSED:
		var b: int = sk.find_bone(bone)
		if b < 0:
			continue
		var parent: int = sk.get_bone_parent(b)
		var above: Quaternion = Quaternion.IDENTITY
		if parent >= 0:
			above = turned.get(parent, sk.get_bone_global_rest(parent).basis.get_rotation_quaternion())
		var rest: Quaternion = sk.get_bone_global_rest(b).basis.get_rotation_quaternion()
		var want: Quaternion = above * sk.get_bone_rest(b).basis.get_rotation_quaternion()
		if bone == "pelvis":
			want = Quaternion(Vector3.RIGHT, BODY_PITCH) * rest
		elif bone == "head":
			want = rest   # the bill stays level
		elif AIM.has(bone):
			var next: int = sk.find_bone(NEXT[bone])
			if next >= 0:
				var from: Vector3 = sk.get_bone_global_rest(next).origin - sk.get_bone_global_rest(b).origin
				if from.length_squared() > 1e-8:
					want = Quaternion(from.normalized(), (AIM[bone] as Vector3).normalized()) * rest
		turned[b] = want
		out[b] = (above.inverse() * want).normalized()
	_pose[id] = out
	return out

func _shape(sk: Skeleton3D, fly: float) -> void:
	var targets: Dictionary = _targets(sk)
	for b: int in targets:
		var rest: Quaternion = sk.get_bone_rest(b).basis.get_rotation_quaternion()
		sk.set_bone_pose_rotation(b, rest.slerp(targets[b], fly))

# While the "eat" clip plays the heron stands still with its eyes on the water, then the neck shoots out
# once and comes back slowly. The clip keeps the legs; this only turns the body and neck on top of it
func _stalk(view: Node3D, dt: float) -> void:
	var sk: Skeleton3D = _skeleton(view)
	if sk == null:
		return
	var state: Dictionary = view.get_meta("stalk", {})
	_give_back(sk, state)
	var player: AnimationPlayer = view.get("_player") as AnimationPlayer
	var eating: bool = (player.current_animation == "eat") if player != null else str(view.get_meta("clip", "")) == "eat"
	if not eating:
		if not state.is_empty():
			view.remove_meta("stalk")
		return
	if state.is_empty():
		_rng.seed = hash(view.get_instance_id())
		state = {"t": 0.0, "wait": _rng.randf_range(2.5, 5.5), "kept": {}}
		view.set_meta("stalk", state)
	var now: float = float(state["t"]) + dt
	var wait: float = state["wait"]
	if now >= wait + STRIKE_S + HOLD_S + LIFT_S:
		now = 0.0
		state["wait"] = _rng.randf_range(2.5, 5.5)
		wait = state["wait"]
	state["t"] = now
	var out: float = clampf((now - wait) / STRIKE_S, 0.0, 1.0) * (1.0 - smoothstep(0.0, 1.0, (now - wait - STRIKE_S - HOLD_S) / LIFT_S))
	_tip_body(sk, state, -0.45 * out)
	for bone: String in STARE:
		var b: int = sk.find_bone(bone)
		var next: int = sk.find_bone(NEXT[bone])
		if b < 0 or next < 0:
			continue
		var from: Vector3 = (sk.get_bone_global_rest(next).origin - sk.get_bone_global_rest(b).origin).normalized()
		var aim: Vector3 = (STARE[bone] as Vector3).normalized().slerp((STRIKE[bone] as Vector3).normalized(), out)
		_turn(sk, state, b, Quaternion(from, aim) * sk.get_bone_global_rest(b).basis.get_rotation_quaternion())
	var head: int = sk.find_bone("head")
	if head >= 0:
		_turn(sk, state, head, Quaternion(Vector3.RIGHT, lerpf(-0.55, -1.15, out)) * sk.get_bone_global_rest(head).basis.get_rotation_quaternion())

# the whole body tips forward over the hips, so the feet stay where the clip put them
func _tip_body(sk: Skeleton3D, state: Dictionary, angle: float) -> void:
	var b: int = sk.find_bone("pelvis")
	var hips: Array[int] = [sk.find_bone("H_thigh_L"), sk.find_bone("H_thigh_R")]
	if b < 0 or hips[0] < 0:
		return
	var before: Transform3D = sk.get_bone_global_pose(b)
	var hip: Vector3 = sk.get_bone_global_pose(hips[0]).origin
	var legs: Array[Quaternion] = []
	for h: int in hips:
		legs.append(sk.get_bone_global_pose(h).basis.get_rotation_quaternion() if h >= 0 else Quaternion.IDENTITY)
	var turn := Quaternion(Vector3.RIGHT, angle)
	_keep(sk, state, b)
	var above: Transform3D = sk.get_bone_global_pose(sk.get_bone_parent(b)) if sk.get_bone_parent(b) >= 0 else Transform3D.IDENTITY
	sk.set_bone_pose_position(b, above.affine_inverse() * (hip - Basis(turn) * (hip - before.origin)))
	sk.set_bone_pose_rotation(b, (above.basis.get_rotation_quaternion().inverse() * turn * before.basis.get_rotation_quaternion()).normalized())
	_wrote(sk, state, b)
	for i: int in 2:
		if hips[i] >= 0:
			_turn(sk, state, hips[i], legs[i])

func _turn(sk: Skeleton3D, state: Dictionary, b: int, want: Quaternion) -> void:
	_keep(sk, state, b)
	var parent: int = sk.get_bone_parent(b)
	var above: Quaternion = sk.get_bone_global_pose(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY
	sk.set_bone_pose_rotation(b, (above.inverse() * want).normalized())
	_wrote(sk, state, b)

# a far animal's clip is not redrawn every frame, so what was turned last time is put back first
func _keep(sk: Skeleton3D, state: Dictionary, b: int) -> void:
	(state["kept"] as Dictionary)[b] = [sk.get_bone_pose_position(b), sk.get_bone_pose_rotation(b), Vector3.ZERO, Quaternion.IDENTITY]

func _wrote(sk: Skeleton3D, state: Dictionary, b: int) -> void:
	var row: Array = (state["kept"] as Dictionary)[b]
	row[2] = sk.get_bone_pose_position(b)
	row[3] = sk.get_bone_pose_rotation(b)

func _give_back(sk: Skeleton3D, state: Dictionary) -> void:
	if state.is_empty():
		return
	var kept: Dictionary = state["kept"]
	for b: int in kept:
		var row: Array = kept[b]
		if sk.get_bone_pose_position(b).is_equal_approx(row[2]):
			sk.set_bone_pose_position(b, row[0])
		if sk.get_bone_pose_rotation(b).is_equal_approx(row[3]):
			sk.set_bone_pose_rotation(b, row[1])
	kept.clear()

# the model carries two flat blades of its own that the flight clip opens. These wings replace them,
# so they stay as small as on the ground (the clips write the scale again after landing)
func _fold_own_wings(sk: Skeleton3D) -> void:
	for side: String in ["wing_L", "wing_R"]:
		var b: int = sk.find_bone(side)
		if b >= 0:
			sk.set_bone_pose_scale(b, Vector3.ONE * 0.02)

# the wing roots follow the shoulders, which drop and move forward when the body levels out
func _attach(view: Node3D, sk: Skeleton3D, wings: Node3D) -> void:
	var into := Transform3D.IDENTITY
	var walk: Node = sk
	while walk != null and walk != view:
		if walk is Node3D:
			into = (walk as Node3D).transform * into
		walk = walk.get_parent()
	for side: String in ["L", "R"]:
		var b: int = sk.find_bone("wing_" + side)
		if b < 0:
			continue
		var at: Vector3 = into * sk.get_bone_global_pose(b).origin
		var wing: Node3D = wings.get_node("WingL" if at.x < 0.0 else "WingR")
		wing.position = at + Vector3(0.0, 0.03, 0.0)

func _flap(wings: Node3D, dt: float) -> void:
	var state: Dictionary = wings.get_meta("state")
	state["left"] = float(state["left"]) - dt
	if float(state["left"]) <= 0.0:
		state["glide"] = not bool(state["glide"])
		state["left"] = _rng.randf_range(1.2, 2.0) if state["glide"] else _rng.randf_range(3.0, 6.0)
	var shoulder: float = state["shoulder"]
	var elbow: float = state["elbow"]
	if state["glide"]:
		shoulder = move_toward(shoulder, 0.12, 2.5 * dt)
		elbow = move_toward(elbow, 0.0, 2.5 * dt)
	else:
		state["phase"] = fmod(float(state["phase"]) + TAU * 2.0 * dt, TAU)
		shoulder = move_toward(shoulder, 0.8 * sin(float(state["phase"])), 9.0 * dt)
		elbow = move_toward(elbow, 0.42 * sin(float(state["phase"]) - 0.9), 9.0 * dt)
	state["shoulder"] = shoulder
	state["elbow"] = elbow
	for side: float in [-1.0, 1.0]:
		var wing: Node3D = wings.get_node("WingL" if side < 0.0 else "WingR")
		wing.rotation.z = shoulder * side
		(wing.get_node("Tip") as Node3D).rotation.z = elbow * side

func _build(view: Node3D) -> Node3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.roughness = 0.9
		_material.metallic_specular = 0.2
		# light through the feathers: without it the underside goes black against the sky
		_material.backlight_enabled = true
		_material.backlight = Color(0.45, 0.44, 0.45)
	var wings := Node3D.new()
	wings.name = "Wings"
	view.add_child(wings)
	for side: float in [-1.0, 1.0]:
		var wing := Node3D.new()
		wing.name = "WingL" if side < 0.0 else "WingR"
		wing.position = Vector3(0.05 * side, 0.6, -0.1)
		wings.add_child(wing)
		wing.add_child(_mesh("Inner", side))
		var tip := Node3D.new()
		tip.name = "Tip"
		tip.position = Vector3(0.38 * side, 0.012, 0.0)
		wing.add_child(tip)
		tip.add_child(_mesh("Outer", side))
	_rng.seed = hash(view.get_instance_id())
	wings.set_meta("state", {"phase": _rng.randf_range(0.0, TAU), "glide": false, "left": _rng.randf_range(3.0, 6.0), "shoulder": 0.0, "elbow": 0.0, "fly": 0.0})
	return wings

func _mesh(part: String, side: float) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = WingMesh.mesh(part, side)
	instance.material_override = _material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance
