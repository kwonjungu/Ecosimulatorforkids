extends RefCounted
# 배경 에셋에 지금 동네(섬 모양 3부터)의 나무와 풀을 더한다. 강화도면 받은 사전을 그대로 돌려준다
const GameData := preload("res://core/game_data.gd")

static func add(scenery: Dictionary, world: Object) -> Dictionary:
	if world == null or not world.has_method("get_world_data"):
		return scenery
	var ways: Variant = (world.call("get_world_data") as Dictionary).get("waterways")
	var shape: int = int((ways as Dictionary).get("region", 0)) if ways is Dictionary else 0
	var data: Object = GameData  # call: 그 함수가 없는 대역(시험) 앞에서도 해석 오류가 안 나게
	return data.call("with_region", scenery, shape) if shape >= 3 and data.has_method("with_region") else scenery
