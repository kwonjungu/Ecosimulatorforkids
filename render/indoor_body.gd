# file: render/indoor_body.gd
# 방 안의 주인공: 둘레빛은 벽이 못 막으니 밤에는 벽(cabin_model 의 AO)만큼 덜고, 문 앞 불 대신 난로와 등잔 빛을 받는다
extends RefCounted

const CabinModel := preload("res://render/cabin_model.gd")
const NIGHT_AO := 0.45  # 벽(AO 0.14)은 난로 빛을 셰이더로 덧칠하지만 몸은 두 등뿐이라, 같게 두면 검은 그림자가 된다(사진)
const EVERY := 20  # 손에 새로 든 것을 다시 살피는 간격(프레임)

static var _image: Image = null
static var _shade: ImageTexture = null  # 모든 주인공 재질이 함께 읽는다. 값만 바꾸면 셰이더를 다시 짓지 않는다
static var _value := 1.0

static func tick(player: Node, inside: bool) -> void:
	var night := 0.0
	var wall: Variant = CabinModel._materials.get("solid")
	if inside and wall != null:
		var now: Variant = (wall as ShaderMaterial).get_shader_parameter("night_factor")
		night = clampf(float(now), 0.0, 1.0) if now != null else 0.0
	if _shade == null:
		_image = Image.create(2, 2, false, Image.FORMAT_L8)
		_image.fill(Color.WHITE)
		_shade = ImageTexture.create_from_image(_image)
		_value = 1.0
	var want: float = lerpf(1.0, NIGHT_AO, night)
	if absf(want - _value) > 0.01 or (want == 1.0 and _value != 1.0):
		_value = want
		_image.fill(Color(want, want, want))
		_shade.update(_image)
	var left: int = int(player.get_meta("indoor_wait", 0)) - 1
	if left > 0 and player.has_meta("indoor_was") and player.get_meta("indoor_was") == inside:
		player.set_meta("indoor_wait", left)
		return
	player.set_meta("indoor_wait", EVERY)
	player.set_meta("indoor_was", inside)
	for found: Node in player.find_children("*", "MeshInstance3D", true, false):
		var mesh := found as MeshInstance3D
		if inside:
			if not mesh.has_meta("outdoor_layers"):
				mesh.set_meta("outdoor_layers", mesh.layers)
			mesh.layers = CabinModel.ROOM_LAYER  # 문 앞 불(벽을 뚫는다)은 빠지고 난로와 등잔 빛이 든다
		elif mesh.has_meta("outdoor_layers"):
			mesh.layers = int(mesh.get_meta("outdoor_layers"))
			mesh.remove_meta("outdoor_layers")
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var mat := mesh.get_active_material(i) as BaseMaterial3D
			if mat != null and not mat.ao_enabled:
				mat.ao_enabled = true
				mat.ao_texture = _shade
