# 사냥 자리 읽기: 한 번에 답을 주지 않는다. 본 것 -> 잡힌 종 -> 잡은 종. 읽은 것은 공책 meta "kill_reads"
extends RefCounted

const Trail := preload("res://play/trail.gd")
const MAX_DIST := 2.5
const KEEP := 12
const REMAINS := {"A01": "날개 조각이", "A02": "끊긴 실 같은 것이", "A03": "껍데기 조각이", "A04": "비늘 몇 조각이", "A05": "다리와 날개 조각이",
	"A06": "털 뭉치가", "A07": "얇은 살갗 조각이", "A08": "깃 몇 장이", "A09": "털 뭉치가", "A10": "깃 몇 장이"}
const LOOKS := {"A01": "작은 날벌레", "A02": "기어 다니는 벌레", "A03": "집게 달린 작은 것", "A04": "작은 물고기", "A05": "뛰는 풀벌레",
	"A06": "작은 털짐승", "A07": "작은 개구리", "A08": "물가의 새", "A09": "몸집 있는 털짐승", "A10": "큰 새"}


static func key(e: Dictionary) -> String:
	return "%d:%d:%s" % [int(e.get("minute", 0)), int(e.get("cell", 0)), str(e.get("species_id", ""))]


static func rows(sim: Variant) -> Array:
	var log: Variant = sim.get_trace_log() if sim != null else null
	if not (log is RefCounted):
		return []
	return ((log.events_of("kill") if log.has_method("events_of") else log.events()) as Array).filter(func(e: Dictionary) -> bool: return e.get("kind") == "kill" and float(e.get("freshness", 0.0)) > 0.0)


## 눈앞(2.5m, 정면 45도, 발밑)의 사냥 자리 가운데 정면에 가장 가까운 것. "angle" 을 덧붙여 돌려준다
static func pick(events: Array, origin: Vector3, facing: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_angle: float = INF
	var ahead := Vector2(facing.x, facing.z)
	for e: Dictionary in events:
		var at: Vector3 = e.get("position", Vector3.INF)
		var to := Vector2(at.x - origin.x, at.z - origin.z)
		if to.length() > MAX_DIST or absf(at.y - origin.y) > 1.5:
			continue
		var angle: float = absf(to.angle_to(ahead)) if to.length() > 0.5 else 0.0
		if angle <= PI / 4.0 + 0.001 and angle < best_angle:
			best_angle = angle
			best = e.merged({"angle": angle})
	return best


static func copula(word: String) -> String:
	var code: int = word.unicode_at(word.length() - 1) - 0xAC00
	return "이다" if code >= 0 and code < 11172 and code % 28 != 0 else "다"


static func call_name(host: Variant, id: String) -> String:
	var journal: Variant = host._sim.get_journal()
	var known: bool = journal != null and journal.has_method("has_discovered") and bool(journal.has_discovered(id))
	if id == "A06":  # 흔적으로 찾는 동물. 사건을 풀어야 이름을 안다
		var case_obj: Variant = host.get_meta("case") if host.has_meta("case") else null
		known = case_obj != null and bool(case_obj.get_state().get("solved", false))
	if known:
		for row: Variant in (host._data.get("animals", []) if host._data is Dictionary else []):
			if row is Dictionary and str(row.get("id", "")) == id:
				return str(row.get("name", LOOKS.get(id, "")))
	return str(LOOKS.get(id, "이름 모를 것"))


## 한 번 읽는다. 같은 자리를 다시 읽으면 둘레의 발자국까지 본다. 같은 종의 자리를 전에 읽었으면 첫눈에 종을 안다
static func read(host: Variant, e: Dictionary) -> Dictionary:
	var notebook: RefCounted = host.get_meta("notebook")
	var reads: Array = (notebook.get_meta("kill_reads", []) as Array).duplicate(true)
	var id: String = key(e)
	var species: String = str(e.get("species_id", ""))
	var entry: Dictionary = {}
	var seen_kind: bool = false
	for row: Dictionary in reads:
		if str(row.get("key", "")) == id:
			entry = row
		elif str(row.get("species", "")) == species and int(row.get("level", 0)) >= 1:
			seen_kind = true
	if not entry.is_empty():
		reads.erase(entry)
	var level: int = int(entry.get("level", 0))
	var lines: Array = entry.get("lines", [])
	var next: int = mini(level + 1, 3)
	if level == 0:
		var age: String = {"방금": "방금", "몇 시간 전": "몇 시간 전", "오래됨": "오래전"}[Trail.age_word(e)]
		lines.append("%s 흩어져 있다. %s 일이다." % [REMAINS.get(species, "자잘한 흔적이"), age])
		if seen_kind:
			next = 2
	if level < 2 and next == 2:
		var victim: String = call_name(host, species)
		lines.append("전에 본 것과 견주니, 잡힌 것은 %s%s." % [victim, copula(victim)] if level == 0 else "둘레의 발자국을 보니, 잡힌 것은 %s%s." % [victim, copula(victim)])
	elif level == 2:
		var by: String = str(e.get("by", ""))
		if by.is_empty() or int(e.get("actor", -1)) < 0 or (int(e.get("wash", 0)) > 0 and float(e.get("freshness", 1.0)) < 0.35):
			lines.append("누가 잡았는지는 알 수 없다.")
		else:
			lines.append("뒤엉킨 발자국으로 보아, 잡은 것은 %s인 듯하다." % call_name(host, by))
	var line: String = " ".join(lines) if level >= 3 else str(lines[lines.size() - 1])
	if level == 0:
		line = " ".join(lines)
	reads.append({"key": id, "species": species, "level": next, "lines": lines})
	while reads.size() > KEEP:
		reads.pop_front()
	notebook.set_meta("kill_reads", reads)
	return {"ok": true, "code": line, "amount": next}


## 공책 한 쪽: 읽은 사냥 자리 가운데 최근 셋
static func pages(notebook: RefCounted) -> Array:
	var reads: Array = notebook.get_meta("kill_reads", [])
	if reads.is_empty():
		return []
	var text: PackedStringArray = ["사냥 자리"]
	for i: int in range(maxi(0, reads.size() - 3), reads.size()):
		text.append("· " + " ".join(reads[i].get("lines", [])))
	return [{"page": 5, "sketch": "", "unknown": ["스케치"], "sentence": "\n".join(text)}]


## 저장에서 읽은 값을 골라 넣는다. 옛 저장에는 없다
static func restore(notebook: RefCounted, saved: Variant) -> void:
	var out: Array = []
	for row: Variant in (saved if saved is Array else []):
		if row is Dictionary and row.get("key") is String and row.get("species") is String and row.get("lines") is Array:
			out.append({"key": row["key"], "species": row["species"], "level": clampi(int(row.get("level", 1)), 1, 3), "lines": (row["lines"] as Array).map(func(v: Variant) -> String: return str(v))})
	notebook.set_meta("kill_reads", out.slice(maxi(0, out.size() - KEEP)))
