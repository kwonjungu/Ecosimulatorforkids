extends RefCounted
# 섬 모양 판. 1 = 지금까지의 섬, 2 = 새 강, 3 부터는 다른 동네(world/region.gd). 저장에 값이 없으면 1
const NEWEST_REGION := 3
const PLACES := {2: "강화도", 3: "우포늪"}
static var open: Array[int] = [2]  # 시작 화면에서 고를 수 있는 곳. 사진 판정과 놀이 시험을 통과한 동네만 더한다
static var pick := 2  # 새 놀이를 시작할 곳
static var wanted := 1  # 새 놀이·불러오기가 땅을 만들기 전에 정한다

static func of(save: Dictionary) -> int:
	var v: Variant = save.get("shape", 1)
	return int(v) if (v is int or v is float) and int(v) >= 2 and int(v) <= NEWEST_REGION else 1

## 저장 묶음에 판을 적는다. 1이면 아무것도 더하지 않아 지금 저장과 같다
static func stamp(save: Dictionary, waterways: Dictionary) -> Dictionary:
	if int(waterways.get("shape", 1)) >= 2:
		save["shape"] = int(waterways["shape"])
	return save
