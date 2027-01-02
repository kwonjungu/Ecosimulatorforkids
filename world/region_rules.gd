# 우포 식물 표 (U5). 숫자만 둔다. 계산은 native/animals/src/region.rs (BionRegion)
extends RefCounted

const ANY := 255  # 길이 아닌 어느 덮개나
const LAND := 0   # 마른 땅
const STAND := 1  # 물속 바닥에 뿌리내리고 선 것(깊이 범위)
const FLOAT := 2  # 물낯
const EDGE := 4  # 같은 격자에서 덮개 경계에 걸친 칸만
const GRID := 3  # 세계 격자에 줄 맞춰. 간격은 dmin(x), dmax(z) 칸(BionRegion)
const LOW_M := 0.15  # 길섶 풀의 키
const BANK_M := 0.30  # 제방 비탈 풀의 키(한 해 두 번 벤다)

# [덮개, 이름, 대신, 100m2 당, 놓는 법, 깊이 아래, 깊이 위, 크기 아래, 크기 위, 무리 크기 m, 무리 넓이 몫,
#  가까움 m(땅: 물에서, 뜬 것: 둑에서), 서로 m, 길에서 안 m, 보이는 거리 m, 묻음, 기움, 길에서 밖 m, 키 한도 m]
const ROWS: Array = [
	[0, "water_chestnut", "duckweed", 28, FLOAT, 0, 0, 0.8, 1.2, 9, 0.35, 60, 0, 0, 70, 0.1, 0, 0, 0],
	[1, "water_chestnut", "duckweed", 55, FLOAT, 0, 0, 0.9, 1.4, 12, 0.75, 0, 0, 0, 70, 0.1, 0, 0, 0],
	[1, "salvinia", "duckweed", 14, FLOAT, 0, 0, 0.5, 0.8, 0, 1, 0, 0, 0, 55, 0.1, 0, 0, 0],
	[1, "euryale", "", 0.15, FLOAT, 0, 0, 0.8, 1.3, 30, 0.04, 0, 2, 0, 140, 0.1, 0, 0, 0],
	[1, "euryale_flower", "", 0.0038, FLOAT, 0, 0, 0.8, 1.2, 30, 0.04, 0, 2, 0, 140, 0.1, 0, 0, 0],  # 꽃 핀 잎은 40장에 하나(10월)
	[1, "frogbit", "", 1.0, FLOAT, 0, 0, 0.8, 1.2, 0, 1, 20, 0, 0, 55, 0.1, 0, 0, 0],
	[1, "nymphoides", "", 0.5, FLOAT, 0, 0, 0.8, 1.2, 0, 1, 20, 0, 0, 55, 0.1, 0, 0, 0],
	[2, "zizania", "reed_bed", 34, STAND, 0.05, 0.6, 0.9, 1.3, 0, 1, 0, 0, 0, 140, 0.03, 0.2, 0, 0],
	[2, "reed_bed", "", 26, LAND, 0, 0, 0.85, 1.25, 0, 1, 12, 0, 0, 140, 0.03, 0.2, 0, 0],
	[2, "cattail", "", 24, STAND, 0, 0.5, 0.85, 1.2, 8, 0.05, 0, 0, 0, 60, 0.03, 0.1, 0, 0],
	# 왕버들: 늙은 것은 갓 지름 15 m 라 9 m 넘게 띈다(서로 m 는 줄끼리 함께 센다)
	# 둑과 물 사이 띠: 덮개가 갈대가 아니어도 얕은 물에는 줄, 물가 2 m 안 마른 쪽에는 갈대가 무리 지어 선다
	[ANY, "zizania", "reed_bed", 7, STAND, 0.05, 0.45, 0.8, 1.2, 14, 0.55, 0, 0, 0, 140, 0.03, 0.2, 2.0, 0],
	[ANY, "reed_bed", "", 5, LAND, 0, 0, 0.75, 1.1, 14, 0.5, 3, 0, 0, 140, 0.03, 0.2, 2.0, 0],
	[3, "willow_old", "tree_broad", 0.5, STAND, 0, 0.5, 0.8, 1.1, 0, 1, 0, 9.5, 0, 420, 0.02, 0, 0, 0],
	[3, "willow_young", "tree_broad", 0.9, STAND, 0, 0.5, 0.75, 1.1, 0, 1, 0, 6, 0, 420, 0.02, 0, 0, 0],
	[ANY, "willow_young", "tree_broad", 0.08, STAND, 0.05, 0.5, 0.75, 1.1, 0, 1, 0, 7, 0, 420, 0.02, 0, 0, 0],
	[ANY, "willow_bush", "shrub", 0.12, STAND, 0.05, 0.5, 0.8, 1.3, 9, 0.4, 0, 0, 0, 140, 0.05, 0.3, 0, 0],
	[3, "willow_bush", "shrub", 1.6, STAND, 0, 0.5, 0.9, 1.6, 9, 0.6, 0, 0, 0, 140, 0.05, 0.3, 0, 0],
	[3, "sward_tall", "", 9, LAND, 0, 0, 0.8, 1.2, 0, 1, 0, 0, 0, 80, 0.05, 0.8, 0, 0],
	[3, "sward_low", "", 7, LAND, 0, 0, 0.8, 1.2, 0, 1, 0, 0, 0, 60, 0.05, 0.8, 0, 0],
	[3, "driftwood_small", "", 1.5, LAND, 0, 0, 0.6, 1.1, 0, 1, 6, 0, 0, 90, 0.2, 0.8, 0, 0],
	[4, "miscanthus_water", "sward_dry", 16, LAND, 0, 0, 0.9, 1.4, 10, 0.6, 0, 0, 0, 120, 0.05, 0.4, 0, 0],
	[4, "sward_tall", "", 14, LAND, 0, 0, 0.8, 1.2, 0, 1, 0, 0, 0, 80, 0.05, 0.8, 0, 0],
	[4, "sward_low", "", 6, LAND, 0, 0, 0.8, 1.2, 0, 1, 0, 0, 0, 60, 0.05, 0.8, 0, 0],
	[4, "willow_bush", "shrub", 0.12, LAND, 0, 0, 0.9, 1.5, 0, 1, 0, 3, 0, 140, 0.05, 0.3, 0, 0],
	[5, "rice", "", 1, GRID, 2.0, 2.1, 1.0, 1.0, 0, 1, 0, 0, 0, 110, 0.0, 0.6, 1.5, 0],  # 벼 조각 2.0 x 2.1 m, 0 도나 180 도
	[5, "sward_low", "sward_dry", 1, EDGE, 2.0, 2.1, 0.85, 1.05, 0, 1, 0, 0, 0, 110, 0.0, 1.0, 1.5, 0],  # 벼 줄이 비운 경계 칸의 낮은 풀
	[7, "sward_low", "", 46, LAND, 0, 0, 0.8, 1.3, 0, 1, 0, 0, 0, 70, 0.03, 0.9, 1.5, BANK_M],
	[7, "sward_tall", "", 9, LAND, 0, 0, 0.45, 0.8, 7, 0.4, 0, 0, 0, 80, 0.05, 0.8, 2.5, 0.55],
	[7, "sward_dry", "", 5, LAND, 0, 0, 0.5, 0.85, 9, 0.3, 0, 0, 0, 80, 0.05, 0.8, 2.5, 0.5],
	[7, "grass_short", "", 20, LAND, 0, 0, 0.8, 1.1, 0, 1, 0, 0, 0, 45, 0.03, 0.9, 1.0, LOW_M],
	[7, "herb", "", 0.8, LAND, 0, 0, 0.6, 0.9, 0, 1, 0, 0, 4, 50, 0.08, 0.6, 1.0, 0],
	[7, "grass_seed", "", 0.25, LAND, 0, 0, 0.7, 1.0, 0, 1, 0, 0, 4, 45, 0.08, 0.6, 1.0, 0],
	[8, "sward_low", "", 8, LAND, 0, 0, 0.8, 1.1, 0, 1, 0, 0, 0, 60, 0.03, 0.9, 1.5, 0],
	[8, "herb", "", 2, LAND, 0, 0, 0.7, 1.1, 0, 1, 0, 0, 0, 50, 0.08, 0.6, 1.0, 0],
	[9, "grass_short", "", 5, LAND, 0, 0, 0.6, 1.0, 5, 0.5, 0, 0, 0, 45, 0.03, 0.9, 0, LOW_M],  # 덜 밟힌 자리의 풀
	[10, "sward_low", "", 6, LAND, 0, 0, 0.8, 1.1, 0, 1, 0, 0, 0, 60, 0.03, 0.9, 1.5, 0],
	[ANY, "grass_short", "", 6, LAND, 0, 0, 0.6, 0.9, 0, 1, 0, 0, 4, 45, 0.03, 0.9, 1.0, LOW_M],
]

## 숲(6)은 강화도 LOWLAND_FOREST 줄 그대로. 낮추는 것: 전문가 확정값(FINAL.md)
# 벼 모델이 아직 없는 꾸러미: 격자 줄 대신 옛 누런 풀
const OLD_PADDY: Array = [5, "sward_dry", "", 40, LAND, 0, 0, 0.6, 0.75, 0, 1, 0, 0, 0, 80, 0.05, 0.2, 0, 0]

# t85 오리나무: 버들 뒤쪽 물가의 마른 땅(물에서 14 m 안)에 작은 무리로. 모델이 없으면 안 선다
const ALDER: Array = [3, "alder", "", 1.0, LAND, 0, 0, 0.55, 0.8, 16, 0.12, 14, 3.0, 0, 420, 0.02, 0, 2.0, 0]

const FOREST := 6
const LOWER := {"fern": 0.6, "mossy_stump": 0.05, "mushrooms": 0.25}


static func rows() -> Array:
	var out: Array = ROWS.duplicate(true)
	for row: Dictionary in preload("res://world/scatter_rules.gd").rules("LOWLAND_FOREST"):
		if String(row.get("place", "ground")) != "ground" or not (row.get("near_water_m", []) as Array).is_empty():
			continue
		var kind: String = String(row["kind"])
		var per: float = float(row["per_100m2"])
		if LOWER.has(kind):
			per = minf(per, float(LOWER[kind]))
		var size: Array = row["scale"]
		# 우포 언덕은 강화도의 전나무 꼴이 아니라 소나무(붉은 소나무 wind_pine)와 참나무다(메인 판정 22:00)
		var old: String = ""
		if kind == "tree_conifer":
			kind = "wind_pine"
			old = "tree_conifer"
		elif kind == "sapling_conifer":
			kind = "sapling_broad"
		out.append([FOREST, kind, old, per, LAND, 0, 0, size[0], size[1], 0, 1, 0, 2 if kind.begins_with("tree_") or kind == "wind_pine" else 0, 0, row["range_m"], row["sink"], row["tilt"], 1.0, 0])
	out.append(ALDER)  # 맨 끝에 붙여야 앞 줄들의 난수(줄 번호)가 그대로다
	return out
