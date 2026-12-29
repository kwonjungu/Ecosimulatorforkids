extends RefCounted

const MAGIC := "RNSV"
const SCHEMA_VERSION := 2 # 2: 본문을 zstd로 압축, 예약 칸에 원본 길이
const ZSTD := 2 # PackedByteArray.compress의 방식 번호
const MAX_RAW_BYTES := 67108864
const HEADER_SIZE := 20
const REQUIRED_KEYS := ["clock", "ecosystem", "activation", "inventory", "journal", "rng"]

const CODE_OK := "OK"
const CODE_INVALID_STATE := "INVALID_STATE"
const CODE_BAD_MAGIC := "BAD_MAGIC"
const CODE_BAD_VERSION := "BAD_VERSION"
const CODE_TRUNCATED := "TRUNCATED"
const CODE_CHECKSUM_MISMATCH := "CHECKSUM_MISMATCH"
const CODE_CORRUPT_PAYLOAD := "CORRUPT_PAYLOAD"
const CODE_MISSING_FIELD := "MISSING_FIELD"

static func compute_checksum(payload: PackedByteArray) -> int:
	var h: int = 2166136261
	for i: int in payload.size():
		h = ((h ^ payload[i]) & 0xFFFFFFFF)
		h = (h * 16777619) & 0xFFFFFFFF
	return h

static func validate_state(state: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	if not (state is Dictionary):
		errors.append("state is not a Dictionary")
		return errors
	for key: String in REQUIRED_KEYS:
		if not state.has(key):
			errors.append("missing required key: " + key)
	if errors.size() > 0:
		return errors
	var clock: Variant = state["clock"]
	if not (clock is Dictionary):
		errors.append("clock must be a Dictionary")
	else:
		_validate_clock(clock, errors)
	var eco: Variant = state["ecosystem"]
	if not (eco is Dictionary) or (eco as Dictionary).is_empty():
		errors.append("ecosystem must be a non-empty Dictionary")
	var act: Variant = state["activation"]
	if not (act is Dictionary):
		errors.append("activation must be a Dictionary")
	else:
		_validate_activation(act, errors)
	if not (state["inventory"] is Array):
		errors.append("inventory must be an Array")
	var journal: Variant = state["journal"]
	if not (journal is Dictionary):
		errors.append("journal must be a Dictionary")
	else:
		var j: Dictionary = journal
		if not j.has("entries") or not (j["entries"] is Dictionary):
			errors.append("journal.entries must be a Dictionary")
	var rng: Variant = state["rng"]
	if not (rng is Dictionary):
		errors.append("rng must be a Dictionary")
	else:
		var r: Dictionary = rng
		if not r.has("seed"):
			errors.append("rng.seed is missing")
		if not r.has("state") and not r.has("rng_state") and not r.has("current_state") and not r.has("value"):
			errors.append("rng.state is missing")
	return errors

static func _validate_activation(a: Dictionary, errors: Array[String]) -> void:
	var next_found: bool = false
	for key: String in ["next_id", "next_agent_id", "next"]:
		if a.has(key):
			next_found = true
			if not _is_int_like(a[key]) or int(a[key]) < 1:
				errors.append("activation.next_id must be an int >= 1")
			break
	if not next_found:
		errors.append("activation.next_id must be an int >= 1")
	if not a.has("active") or not (a["active"] is Array):
		errors.append("activation.active must be an Array")
	if not a.has("captured_ids") and not a.has("captured"):
		errors.append("activation.captured_ids must be an Array")
	elif a.has("captured_ids") and not (a["captured_ids"] is Array):
		errors.append("activation.captured_ids must be an Array")
	elif a.has("captured") and not (a["captured"] is Array):
		errors.append("activation.captured_ids must be an Array")

static func _validate_clock(c: Dictionary, errors: Array[String]) -> void:
	if not c.has("paused") or typeof(c["paused"]) != TYPE_BOOL:
		errors.append("clock.paused must be a bool")
	if not c.has("speed") or not _is_finite_number(c["speed"]):
		errors.append("clock.speed must be a finite number")
	var has_day_shape: bool = c.has("day") and c.has("minute_of_day")
	var minute_found: bool = false
	if has_day_shape:
		if not _is_int_like(c["day"]) or int(c["day"]) < 0:
			errors.append("clock.day must be an int >= 0")
		if not _is_int_like(c["minute_of_day"]) or int(c["minute_of_day"]) < 0 or int(c["minute_of_day"]) > 1439:
			errors.append("clock.minute_of_day must be an int in 0..1439")
		minute_found = true
	else:
		for key: String in c.keys():
			if _is_minute_key(key):
				minute_found = true
				if not _is_int_like(c[key]) or int(c[key]) < 0:
					errors.append("clock minutes must be an int >= 0")
				break
	if not minute_found:
		errors.append("clock.m must be an int >= 0")
	var rest_found: bool = false
	for key: String in c.keys():
		if _is_rest_key(key):
			rest_found = true
			if not _is_finite_number(c[key]) or float(c[key]) < 0.0:
				errors.append("clock.rest must be a finite number >= 0.0")
			break
	if not rest_found:
		errors.append("clock.rest must be a finite number >= 0.0")

static func _is_minute_key(key: String) -> bool:
	if key == "m" or key == "elapsed" or key == "total" or key == "minutes":
		return true
	var lower: String = key.to_lower()
	return lower.contains("minute") or lower.contains("elapsed") or lower == "t"

static func _is_rest_key(key: String) -> bool:
	var lower: String = key.to_lower()
	return lower.contains("rest") or lower.contains("carry") or lower.contains("remainder") or lower.contains("fraction") or lower.contains("frac") or lower.contains("partial") or lower.contains("remaining") or lower.contains("leftover") or lower.contains("second") or lower.contains("accum") or lower.contains("sub_minute") or lower == "carryover"

static func encode(state: Dictionary, schema_version: int = SCHEMA_VERSION) -> PackedByteArray:
	if schema_version < 1:
		return PackedByteArray()
	if not (state is Dictionary):
		return PackedByteArray()
	if validate_state(state).size() > 0:
		return PackedByteArray()
	var raw: PackedByteArray = var_to_bytes(state)
	if raw.is_empty() or raw.size() > MAX_RAW_BYTES:
		return PackedByteArray()
	var payload: PackedByteArray = raw.compress(ZSTD)
	var header: PackedByteArray = PackedByteArray()
	header.resize(HEADER_SIZE)
	header[0] = 0x52
	header[1] = 0x4E
	header[2] = 0x53
	header[3] = 0x56
	_write_u32(header, 4, schema_version & 0xFFFFFFFF)
	_write_u32(header, 8, payload.size() & 0xFFFFFFFF)
	_write_u32(header, 12, compute_checksum(payload) & 0xFFFFFFFF)
	_write_u32(header, 16, raw.size())
	var out: PackedByteArray = PackedByteArray()
	out.append_array(header)
	out.append_array(payload)
	return out

static func decode(data: PackedByteArray, expected_version: int = SCHEMA_VERSION) -> Dictionary:
	if data.size() < HEADER_SIZE:
		return _fail(CODE_TRUNCATED, 0, [])
	var version: int = _read_u32(data, 4)
	if data[0] != 0x52 or data[1] != 0x4E or data[2] != 0x53 or data[3] != 0x56:
		return _fail(CODE_BAD_MAGIC, version, [])
	if version < 1 or version != expected_version:
		return _fail(CODE_BAD_VERSION, version, ["저장 버전 %d은(는) 읽을 수 없다(필요한 버전 %d). 새 게임을 시작해야 한다" % [version, expected_version]])
	var payload_len: int = _read_u32(data, 8)
	if data.size() != HEADER_SIZE + payload_len:
		return _fail(CODE_TRUNCATED, version, [])
	var stored_checksum: int = _read_u32(data, 12)
	var payload: PackedByteArray = PackedByteArray()
	payload.append_array(data.slice(HEADER_SIZE, HEADER_SIZE + payload_len))
	if compute_checksum(payload) != stored_checksum:
		return _fail(CODE_CHECKSUM_MISMATCH, version, [])
	var raw_len: int = _read_u32(data, 16)
	if raw_len < 4 or raw_len > MAX_RAW_BYTES:
		return _fail(CODE_CORRUPT_PAYLOAD, version, [])
	var raw: PackedByteArray = payload.decompress(raw_len, ZSTD)
	if raw.size() != raw_len:
		return _fail(CODE_CORRUPT_PAYLOAD, version, [])
	var decoded: Variant = bytes_to_var(raw)
	if not (decoded is Dictionary):
		return _fail(CODE_CORRUPT_PAYLOAD, version, [])
	var errors: Array[String] = validate_state(decoded)
	if errors.size() > 0:
		return _fail(CODE_MISSING_FIELD, version, errors)
	return {"ok": true, "code": CODE_OK, "version": version, "state": (decoded as Dictionary).duplicate(true), "errors": []}

static func _fail(code: String, version: int, errors: Array[String]) -> Dictionary:
	return {"ok": false, "code": code, "version": version, "state": {}, "errors": errors}

static func _write_u32(buf: PackedByteArray, offset: int, value: int) -> void:
	buf[offset] = value & 0xFF
	buf[offset + 1] = (value >> 8) & 0xFF
	buf[offset + 2] = (value >> 16) & 0xFF
	buf[offset + 3] = (value >> 24) & 0xFF

static func _read_u32(buf: PackedByteArray, offset: int) -> int:
	return buf[offset] | (buf[offset + 1] << 8) | (buf[offset + 2] << 16) | (buf[offset + 3] << 24)

static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		return is_finite(float(value))
	return false

static func _is_int_like(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		var f: float = float(value)
		return is_finite(f) and f == floorf(f)
	return false
