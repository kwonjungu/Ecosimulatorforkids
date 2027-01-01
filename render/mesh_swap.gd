# file: render/mesh_swap.gd
# 묶음(MultiMesh)의 모양을 바꾼다. 자료가 들어 있는 묶음에 mesh를 그냥 넣으면 엔진이 크기를 다시 재려고 GPU에서
# 자료를 도로 읽어 온다. 한 포기짜리 묶음도 그리기 스레드가 5~8ms 멈춘다(12-31에 잰 값: 60초 달리기에 240번쯤).
# 비운 뒤 바꾸고, 갖고 있는 자료를 다시 넣으면 읽지 않는다. 묶음과 메타는 그대로라 손댄 풀을 쥔 코드(touch_react)도 이어 쓴다
extends RefCounted

static var swapped: int = 0  # 되읽지 않고 바꾼 횟수(시험이 본다)

static func to(mm: MultiMesh, mesh: Mesh) -> void:
	if mm == null or mm.mesh == mesh:
		return
	var n: int = mm.instance_count
	var kept: PackedFloat32Array = _kept(mm)
	if n <= 0 or kept.size() != n * (12 + (4 if mm.use_colors else 0) + (4 if mm.use_custom_data else 0)):
		mm.mesh = mesh
		return
	mm.instance_count = 0
	mm.mesh = mesh
	mm.instance_count = n
	mm.buffer = kept
	swapped += 1

static func _kept(mm: MultiMesh) -> PackedFloat32Array:
	if mm.has_meta("cpu_buffer"):
		return mm.get_meta("cpu_buffer")
	if mm.has_meta("trace_buffer") and not mm.has_meta("touched"):
		return mm.get_meta("trace_buffer")
	return PackedFloat32Array()
