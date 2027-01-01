extends RefCounted
# 야영지 모닥불과 집 난로의 타닥거리는 소리. 불 자리에 3D 소리를 하나씩 둔다.

const Synth := preload("res://audio/synth.gd")
const PLACES: Array = [["SettlementRoot/LM_camp", Vector3(0.0, 0.3, 2.6), "CampFireSound"], ["SettlementRoot/LM_settlement", Vector3(1.7, 0.75, -0.8), "HearthSound"]]
const REACH_M := 16.0


## 소리 쪽의 새 함수는 여기서 있는지 보고 부른다(시험의 가짜 소리에는 update 만 있다)
static func tick(host: Node, sound: Object) -> void:
	if sound == null or not sound.has_method("get_master_volume") or not sound.has_method("get_effects_volume"):
		return
	var gain: float = float(sound.get_master_volume()) * float(sound.get_effects_volume())
	for place: Array in PLACES:
		var root: Node3D = host.get_node_or_null(place[0]) as Node3D
		if root == null:
			continue
		var player := root.get_node_or_null(String(place[2])) as AudioStreamPlayer3D
		if player == null:
			player = AudioStreamPlayer3D.new()
			player.name = String(place[2])
			player.stream = Synth.make_fire(int(String(place[2]).length()), 4.0)
			player.position = place[1]
			player.max_distance = REACH_M
			player.unit_size = 2.0
			root.add_child(player)
		var v: float = clampf(gain * 0.8, 0.0, 1.0)
		player.volume_db = -60.0 if v <= 0.0005 else linear_to_db(v)
		player.max_db = player.volume_db
		if not player.playing and player.is_inside_tree():
			player.play()
