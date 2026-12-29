# file: core/save_file.gd
extends RefCounted
## 저장 파일을 읽고 쓰는 유일한 곳. user://saves/<slot>.sav 하나와 바로 앞 저장 <slot>.bak을 둔다.
## 사전만 다루고 객체는 넣지도 풀지도 않는다. 실패하면 조용히 {"ok": false, "code": ...}를 돌려준다.

const DIR := "user://saves"
const MAGIC := "BION1"
const MAX_BYTES := 64 * 1024 * 1024


static func _path(slot: String, ext: String) -> String:
	return "" if slot.is_empty() or slot.length() > 32 or not slot.is_valid_identifier() else "%s/%s.%s" % [DIR, slot, ext]


static func write(slot: String, state: Dictionary) -> Dictionary:
	var path := _path(slot, "sav")
	if path.is_empty() or state.is_empty(): return {"ok": false, "code": "BAD_INPUT"}
	if DirAccess.make_dir_recursive_absolute(DIR) != OK: return {"ok": false, "code": "NO_DIR"}
	var body := var_to_bytes(state)
	if body.size() > MAX_BYTES: return {"ok": false, "code": "TOO_BIG"}
	var tmp := _path(slot, "tmp")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null: return {"ok": false, "code": "NO_WRITE"}
	f.store_pascal_string(MAGIC); f.store_pascal_string(_digest(body)); f.store_32(body.size()); f.store_buffer(body); f.flush()
	var bad := f.get_error() != OK
	f.close()
	if bad or not bool(_load(tmp)["ok"]): return {"ok": false, "code": "NO_WRITE"}
	# 새 파일이 온전한 것을 확인한 뒤에만 옛 파일을 밀어낸다
	if FileAccess.file_exists(path) and bool(_load(path)["ok"]):
		if DirAccess.rename_absolute(path, _path(slot, "bak")) != OK: return {"ok": false, "code": "NO_RENAME"}
	return {"ok": true} if DirAccess.rename_absolute(tmp, path) == OK else {"ok": false, "code": "NO_RENAME"}


static func read(slot: String) -> Dictionary:
	var path := _path(slot, "sav")
	if path.is_empty(): return {"ok": false, "code": "BAD_INPUT"}
	var r := _load(path)
	if bool(r["ok"]): return r
	var b := _load(_path(slot, "bak"))
	if bool(b["ok"]): b["from_backup"] = true; return b
	return r


static func exists(slot: String) -> bool:
	return bool(read(slot)["ok"])


static func _digest(body: PackedByteArray) -> String:
	var h := HashingContext.new(); h.start(HashingContext.HASH_SHA256); h.update(body)
	return h.finish().hex_encode()


static func _load(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return {"ok": false, "code": "NO_FILE"}
	# 머리글 길이가 정해져 있으므로 깨진 길이값을 믿고 읽지 않는다
	if f.get_length() < 82 or f.get_32() != MAGIC.length() or f.get_buffer(5).get_string_from_ascii() != MAGIC or f.get_32() != 64: return {"ok": false, "code": "BROKEN"}
	var want := f.get_buffer(64).get_string_from_ascii(); var n := f.get_32()
	if n <= 0 or n > MAX_BYTES or f.get_length() - f.get_position() != n: return {"ok": false, "code": "BROKEN"}
	var body := f.get_buffer(n)
	if _digest(body) != want: return {"ok": false, "code": "BROKEN"}
	var state: Variant = bytes_to_var(body)
	return {"ok": true, "state": state} if state is Dictionary and not (state as Dictionary).is_empty() else {"ok": false, "code": "BROKEN"}

static func read_text(path: String) -> Dictionary:
	if path.is_empty() or not path.begins_with("user://") or path.contains(".."):
		return {"ok": false, "code": "BAD_INPUT"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return {"ok": false, "code": "NO_FILE"}
	if f.get_length() > MAX_BYTES:
		f.close()
		return {"ok": false, "code": "TOO_BIG"}
	var text := f.get_as_text()
	f.close()
	return {"ok": true, "text": text}

static func write_text(path: String, text: String) -> Dictionary:
	if path.is_empty() or not path.begins_with("user://") or path.contains(".."):
		return {"ok": false, "code": "BAD_INPUT"}
	if text.length() > MAX_BYTES:
		return {"ok": false, "code": "TOO_BIG"}
	var tmp: String = path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null: return {"ok": false, "code": "NO_WRITE"}
	f.store_string(text)
	f.flush()
	var bad := f.get_error() != OK
	f.close()
	if bad:
		return {"ok": false, "code": "NO_WRITE"}
	return {"ok": true} if DirAccess.rename_absolute(tmp, path) == OK else {"ok": false, "code": "NO_RENAME"}
