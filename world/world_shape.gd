extends RefCounted
# 섬 모양 판. 1 = 지금까지의 섬, 2 = 새 강(300 m 시험 구역). 저장에 값이 없으면 1
static var wanted := 1  # 새 놀이·불러오기가 땅을 만들기 전에 정한다

static func of(save: Dictionary) -> int:
	var v: Variant = save.get("shape", 1)
	return 2 if (v is int or v is float) and int(v) == 2 else 1

## 저장 묶음에 판을 적는다. 1이면 아무것도 더하지 않아 지금 저장과 같다
static func stamp(save: Dictionary, waterways: Dictionary) -> Dictionary:
	if int(waterways.get("shape", 1)) == 2:
		save["shape"] = 2
	return save
