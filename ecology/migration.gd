# file: ecology/migration.gd
extends RefCounted
const Grid := preload("res://core/grid.gd")
const Biomes := preload("res://world/biomes.gd")
const DX := [0, -1, 1, 0]
const DY := [-1, 0, 0, 1]

static func can_enter(locomotion: String, biome_id: int) -> bool:
	if biome_id != Biomes.OCEAN_ID and (biome_id < 0 or biome_id > 6):
		return false
	match locomotion:
		"water":
			return biome_id == 2 or biome_id == 6 or biome_id == Biomes.OCEAN_ID
		"amphibious", "air":
			return true
		_:
			return biome_id != Biomes.OCEAN_ID

static func _plan_order(counts: PackedInt32Array, biome_ids: PackedByteArray, species: Dictionary, cell_capacity: int, width: int, max_share: float) -> Dictionary:
	var total: int = counts.size()
	if width < 1 or total == 0 or biome_ids.size() != total or total % width != 0:
		return {}
	var h: int = total / width
	var eff_cap: int = maxi(1, cell_capacity)
	var share: float = clampf(max_share, 0.0, 1.0) if is_finite(max_share) else 0.25
	var loco: String = str(species.get("locomotion", "land"))
	var habitats: Array = species.get("habitats", [])
	var suits := PackedFloat32Array()
	suits.resize(7)
	for bi in 7:
		suits[bi] = Biomes.suitability(Biomes.biome_name_of(bi), habitats, 0.5, 0.1)
	var can_tab := PackedByteArray()
	can_tab.resize(256)
	can_tab.fill(0)
	for bi in 7:
		if can_enter(loco, bi):
			can_tab[bi] = 1
	if can_enter(loco, Biomes.OCEAN_ID):
		can_tab[Biomes.OCEAN_ID] = 1
	var from_arr := PackedInt32Array()
	var to_arr := PackedInt32Array()
	var amt_arr := PackedInt32Array()
	var outflow := PackedInt32Array()
	outflow.resize(total)
	outflow.fill(0)
	var total_moved: int = 0
	var nb_id := PackedInt32Array(); nb_id.resize(4)
	var nb_wt := PackedFloat32Array(); nb_wt.resize(4)
	var nb_al := PackedInt32Array(); nb_al.resize(4)
	var nb_rm := PackedFloat32Array(); nb_rm.resize(4)
	for i in total:
		var cur: int = maxi(0, counts[i])
		if cur == 0:
			continue
		var bid_i: int = biome_ids[i]
		var suit_i: float = suits[bid_i] if bid_i < 7 else 0.0
		var x: int = i % width
		var y: int = i / width
		var n_cnt: int = 0
		var has_ge_suit: bool = false
		var w_sum: float = 0.0
		# 이웃 번호 오름차순: (y-1,x), (y,x-1), (y,x+1), (y+1,x)
		for d in 4:
			var nx: int = x + DX[d]
			var ny: int = y + DY[d]
			if nx < 0 or ny < 0 or nx >= width or ny >= h:
				continue
			var nid: int = ny * width + nx
			var bid_n: int = biome_ids[nid]
			if can_tab[bid_n] == 0:
				continue
			var nc: int = maxi(0, counts[nid])
			if nc >= cur:
				continue
			var suit_n: float = suits[bid_n] if bid_n < 7 else 0.0
			if suit_n >= suit_i:
				has_ge_suit = true
			var wt: float = float(cur - nc) * (0.2 + suit_n)
			if wt <= 0.0:
				continue
			nb_id[n_cnt] = nid
			nb_wt[n_cnt] = wt
			w_sum += wt
			n_cnt += 1
		if n_cnt == 0 or w_sum <= 0.0:
			continue
		var want: int = 0
		if cur > eff_cap:
			want = mini(cur, int(ceil(float(cur - eff_cap) * share)))
		elif cur >= 2 and has_ge_suit:
			want = mini(cur, int(floor(float(cur) * share * 0.5)))
		if want <= 0:
			continue
		var base_sum: int = 0
		for j in n_cnt:
			var q: float = float(want) * (nb_wt[j] / w_sum)
			var b: int = int(floor(q))
			nb_al[j] = b
			nb_rm[j] = q - float(b)
			base_sum += b
		var left: int = want - base_sum
		for _step in left:
			var best: int = -1
			var best_r: float = -1.0
			for j in n_cnt:
				if nb_rm[j] > best_r + 1.0e-12:
					best_r = nb_rm[j]
					best = j
			if best < 0:
				break
			nb_al[best] += 1
			nb_rm[best] = -2.0
		var cell_out: int = 0
		for j in n_cnt:
			var a: int = nb_al[j]
			if a > 0:
				from_arr.append(i)
				to_arr.append(nb_id[j])
				amt_arr.append(a)
				cell_out += a
		outflow[i] = cell_out
		total_moved += cell_out
	return {
		"species_id": str(species.get("id", "")),
		"from": from_arr, "to": to_arr, "amount": amt_arr,
		"outflow": outflow, "total_moved": total_moved,
	}

static func plan(counts: PackedInt32Array, biome_ids: PackedByteArray, species: Dictionary, cell_capacity: int, width: int = Grid.SIZE, max_share: float = 0.25) -> Dictionary:
	return _plan_order(counts, biome_ids, species, cell_capacity, width, max_share)

static func apply(counts: PackedInt32Array, moves: Dictionary) -> Dictionary:
	var total: int = counts.size()
	var base := PackedInt32Array()
	base.resize(total)
	var inflow := PackedInt32Array()
	inflow.resize(total)
	inflow.fill(0)
	var outflow := PackedInt32Array()
	outflow.resize(total)
	outflow.fill(0)
	for i in total:
		base[i] = maxi(0, counts[i])
	if not moves.has("from") or not moves.has("to") or not moves.has("amount"):
		return {"counts": base, "inflow": inflow, "outflow": outflow, "total_moved": 0, "rejected": 0}
	var from_arr: PackedInt32Array = moves["from"]
	var to_arr: PackedInt32Array = moves["to"]
	var amt_arr: PackedInt32Array = moves["amount"]
	var m_cnt: int = from_arr.size()
	if to_arr.size() != m_cnt or amt_arr.size() != m_cnt:
		return {"counts": base, "inflow": inflow, "outflow": outflow, "total_moved": 0, "rejected": 0}
	var avail: PackedInt32Array = base.duplicate()
	var total_moved: int = 0
	var rejected: int = 0
	for k in m_cnt:
		var f: int = from_arr[k]
		var t: int = to_arr[k]
		var a: int = amt_arr[k]
		if f < 0 or f >= total or t < 0 or t >= total or f == t or a <= 0:
			rejected += 1
			continue
		var take: int = mini(a, avail[f])
		if take < a:
			rejected += 1
		if take > 0:
			avail[f] -= take
			outflow[f] += take
			inflow[t] += take
			total_moved += take
	var next_counts := PackedInt32Array()
	next_counts.resize(total)
	for i in total:
		next_counts[i] = base[i] - outflow[i] + inflow[i]
	return {
		"counts": next_counts, "inflow": inflow, "outflow": outflow,
		"total_moved": total_moved, "rejected": rejected,
	}

# counts[offset + 칸], weight[offset + 칸](0이면 들어갈 수 없음), cell_cap[offset + 칸]을 읽어
# cells[begin..end) 에서 나가는 이동만 계획한다. 입력은 고치지 않는다.
static func plan_cells(counts: PackedInt32Array, weight: PackedFloat32Array, cell_cap: PackedFloat32Array, offset: int, total: int, cells: PackedInt32Array, begin: int, end: int, width: int, rate: float, key: int) -> Dictionary:
	var from_arr := PackedInt32Array()
	var to_arr := PackedInt32Array()
	var amount_arr := PackedInt32Array()
	if width < 1:
		return {"from": from_arr, "to": to_arr, "amount": amount_arr}
	for c_i in range(maxi(0, begin), mini(end, cells.size())):
		var c: int = cells[c_i]
		var n: int = counts[offset + c]
		if n <= 0:
			continue
		var x: int = (key * 1598334677 + c * 1821285621) & 0xffffffff
		x = ((x ^ (x >> 16)) * 73244475) & 0xffffffff
		x = ((x ^ (x >> 16)) * 73244475) & 0xffffffff
		x = x ^ (x >> 16)
		var r: float = rate
		if float(n) > 2.0 * cell_cap[offset + c] + 1.0:
			r = minf(1.0, rate * 2.5)
		var movers: int = mini(n, int(float(n) * r + float(x & 0xffffff) / 16777216.0))
		if movers <= 0:
			continue
		var ids: Array[int] = [c - width, c - 1 if c % width > 0 else -1, c + 1 if c % width < width - 1 else -1, c + width]
		var w: Array[float] = [0.0, 0.0, 0.0, 0.0]
		var sum := 0.0
		for k in 4:
			var d: int = ids[k]
			if d >= 0 and d < total and weight[offset + d] > 0.0:
				w[k] = weight[offset + d] / (1.0 + float(counts[offset + d]) / maxf(0.05, cell_cap[offset + d]) * 0.25)
				sum += w[k]
		if sum <= 0.0:
			continue
		var group: int = (movers + 7) / 8
		var left: int = movers
		while left > 0:
			x = ((x ^ (x >> 13)) * 73244475 + 2654435761) & 0xffffffff
			var pick: float = float((x >> 8) & 0xffffff) / 16777216.0 * sum
			var chosen := -1
			for k in 4:
				if w[k] > 0.0:
					chosen = k
					pick -= w[k]
					if pick <= 0.0:
						break
			var amount: int = mini(group, left)
			left -= amount
			from_arr.append(c)
			to_arr.append(ids[chosen])
			amount_arr.append(amount)
	return {"from": from_arr, "to": to_arr, "amount": amount_arr}
