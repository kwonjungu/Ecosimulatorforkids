# file: render/track_shapes.gd
extends RefCounted

static func get_shape(species_id: String) -> Dictionary:
	match species_id:
		"A02":
			return {
				"ok": true,
				"species_id": "A02",
				"toes": 3,
				"size_cm": 2.4,
				"spacing_m": 0.04,
				"stride_m": 0.12,
				"run_stride_m": 0.20,
				"reason": "작고 가벼운 몸으로 낙엽과 갯벌을 기어 다녀, 가는 발가락 셋이 좁고 짧은 자국을 남긴다.",
			}
		"A03":
			return {
				"ok": true,
				"species_id": "A03",
				"toes": 6,
				"size_cm": 5.5,
				"spacing_m": 0.11,
				"stride_m": 0.16,
				"run_stride_m": 0.25,
				"reason": "모래와 바위틈을 옆으로 기는 게라 여섯 발끝이 넓게 벌어진 자국을 남기고, 놀라면 짧게 빨리 뛴다.",
			}
		"A06":
			return {
				"ok": true,
				"species_id": "A06",
				"toes": 5,
				"size_cm": 4.2,
				"spacing_m": 0.075,
				"stride_m": 0.30,
				"run_stride_m": 0.45,
				"reason": "열매를 쥐고 나무를 오르는 앞발처럼 다섯 발가락이 찍히며, 나무 사이를 뛸 때 보폭이 크게 벌어진다.",
			}
		"A09":
			return {
				"ok": true,
				"species_id": "A09",
				"toes": 4,
				"size_cm": 8.5,
				"spacing_m": 0.13,
				"stride_m": 0.32,
				"run_stride_m": 0.62,
				"reason": "큰 몸집의 포식자라 네 개의 굵은 발가락이 깊고 넓게 찍히며, 사냥할 때 긴 보폭으로 달린다.",
			}
	return {"ok": false}
