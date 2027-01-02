extends RefCounted
## 설정에서 바꾼 키와 게임패드를 조작에 잇는다. 게임 코드는 기본 키로 묻고, 여기서 바꾼 키로 옮겨 준다.

const State := preload("res://ui/settings_state.gd")
## 화살표는 걷기의 둘째 키다(그 키에 다른 동작을 묶지 않았을 때)
const ARROWS := {KEY_UP: "forward", KEY_DOWN: "back", KEY_LEFT: "left", KEY_RIGHT: "right"}
## 따로 묶지 않아도 되는 패드 단추. 값은 (동작 이름 | 키)
const PAD := {JOY_BUTTON_A: "gather", JOY_BUTTON_B: "inspect", JOY_BUTTON_X: "crafting", JOY_BUTTON_Y: "inventory", JOY_BUTTON_BACK: "journal", JOY_BUTTON_LEFT_STICK: "sprint", JOY_BUTTON_LEFT_SHOULDER: "sprint", JOY_BUTTON_START: KEY_ESCAPE, JOY_BUTTON_RIGHT_SHOULDER: KEY_G, JOY_BUTTON_RIGHT_STICK: "map"}
## 게임 코드(main.gd)가 그 동작으로 알아듣는 키. 소지품은 기본 키가 I로 옮겨졌지만 main 은 Tab 으로 묻는다. 지도는 여기서 끝낸다
const GAME := {"inventory": KEY_TAB, "map": KEY_NONE}
const LOOK_PIXELS_PER_SEC := 900.0
static var _guide_for: Dictionary = {}
static var _guide_text: String = ""

## 연결된 패드 목록. 시험이 가짜 패드를 꽂는 자리
static var pads: Callable = Input.get_connected_joypads

static func _state(host: Object) -> Dictionary:
	var settings: Variant = host.call("get_settings") if host.has_method("get_settings") else null
	return settings.get_state() if settings is RefCounted else State.sanitize(null)

static func _game_key(action: String) -> int:
	return int(GAME.get(action, State.DEFAULT_BINDINGS[action]))

static func _action_of(key: int) -> String:
	for action: String in State.ACTIONS:
		if _game_key(action) == key:
			return action
	return ""

static func _held(code: int) -> bool:
	if code >= 1000 and code < 2000:
		return pads.call().any(func(id: int) -> bool: return Input.is_joy_button_pressed(id, code - 1000))
	return Input.is_physical_key_pressed(code as Key) or Input.is_key_pressed(code as Key)

## 살금살금 키를 누르고 있는가. 시험과 주행은 host 의 메타 drive_sneak 로 누른다
static func sneaking(host: Object) -> bool:
	if host.has_meta("drive_sneak"):
		return bool(host.get_meta("drive_sneak"))
	return _sneak_free(host) and _held(KEY_CTRL)  # 설정의 키 바꾸기에는 없는 고정 키

## Ctrl을 달리기 같은 다른 동작에 묶었으면 살금살금으로 치지 않는다
static func _sneak_free(host: Object) -> bool:
	return not (_state(host).get("bindings", State.DEFAULT_BINDINGS) as Dictionary).values().has(KEY_CTRL)

## 스페이스바를 다른 동작에 묶었으면 점프로 치지 않는다
static func _jump_free(host: Object) -> bool:
	return not (_state(host).get("bindings", State.DEFAULT_BINDINGS) as Dictionary).values().has(KEY_SPACE)

## 왼쪽 막대(dead zone 밖). x는 오른쪽, y는 앞이 +
static func stick(host: Object, right: bool = false) -> Vector2:
	var state: Dictionary = _state(host)
	if not bool(state.get("gamepad_enabled", true)):
		return Vector2.ZERO
	var dead: float = float(state.get("gamepad_deadzone", 0.25))
	for id: int in pads.call():
		var v := Vector2(Input.get_joy_axis(id, JOY_AXIS_RIGHT_X if right else JOY_AXIS_LEFT_X), -Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y if right else JOY_AXIS_LEFT_Y))
		if v.length() > dead:
			return v.normalized() * clampf((v.length() - dead) / (1.0 - dead), 0.0, 1.0)
	return Vector2.ZERO

## 기본 키 key가 뜻하는 동작이 지금 눌려 있는가(main._p)
static func down(host: Object, key: int) -> bool:
	var bindings: Dictionary = _state(host).get("bindings", State.DEFAULT_BINDINGS)
	var action: String = _action_of(key)
	if action == "":
		if not ARROWS.has(key):
			return _held(key)
		action = ARROWS[key]
		return not bindings.values().has(key) and _held(key)
	var code: int = int(bindings.get(action, key))
	var pad_off: bool = code >= 1000 and code < 2000 and not bool(_state(host).get("gamepad_enabled", true))
	if not pad_off and _held(code):
		return true
	var pad: Vector2 = stick(host)
	if (action == "forward" and pad.y > 0.0) or (action == "back" and pad.y < 0.0) or (action == "left" and pad.x < 0.0) or (action == "right" and pad.x > 0.0):
		return true
	if action == "sprint" and bool(_state(host).get("gamepad_enabled", true)):
		# 다른 동작에 묶은 단추는 달리기로 치지 않는다
		return [1000 + JOY_BUTTON_LEFT_STICK, 1000 + JOY_BUTTON_LEFT_SHOULDER].any(func(button: int) -> bool: return not bindings.values().has(button) and _held(button))
	return false

## 막대를 쓰면 기운 만큼, 아니면 키 방향 그대로. 오른쪽 막대는 시선을 돌린다
static func move(host: Object, keys: Vector2, delta: float) -> Vector2:
	var walker: Variant = host.get("_player")
	if walker is Object and (walker as Object).has_method("press_jump"):
		var busy: Variant = host.get_meta("action_view") if host.has_meta("action_view") else null
		var free: bool = not preload("res://scenes/main_panels.gd").window_open(host) and not (busy is Dictionary and bool((busy as Dictionary).get("active", false)))  # 줍거나 베는 중에는 뛰지 않는다
		(walker as Object).call("press_jump", _jump_free(host) and _held(KEY_SPACE), free)
	var look: Vector2 = stick(host, true)
	if look != Vector2.ZERO and not preload("res://scenes/main_panels.gd").window_open(host) and host.has_method("apply_mouse_look"):
		host.call("apply_mouse_look", Vector2(look.x, -look.y) * LOOK_PIXELS_PER_SEC * delta)
	var pad: Vector2 = stick(host)
	return pad if pad != Vector2.ZERO else keys

## 저절로 걸어가는 동안에는 뛰지 않고, 쥐고 있는지만 기억한다. 도착하자마자 쥐고 있던 키로 뛰지 않게
static func hold_jump(host: Object) -> void:
	var walker: Variant = host.get("_player")
	if walker is Object and (walker as Object).has_method("press_jump"):
		(walker as Object).call("press_jump", _jump_free(host) and _held(KEY_SPACE), false)

## 누른 키나 패드 단추를 게임이 아는 기본 키 사건으로 바꾼다. 쓰지 않는 입력은 null
static func canon(host: Object, event: InputEvent) -> InputEventKey:
	var state: Dictionary = _state(host)
	var bindings: Dictionary = state.get("bindings", State.DEFAULT_BINDINGS)
	var code: int = 0
	var out := InputEventKey.new()
	if event is InputEventKey:
		code = (event as InputEventKey).keycode
		out.echo = (event as InputEventKey).echo
	elif event is InputEventJoypadButton and bool(state.get("gamepad_enabled", true)):
		code = 1000 + (event as InputEventJoypadButton).button_index
	if code <= 0:
		return null
	out.pressed = event.is_pressed()
	var key: int = 0
	var asked: String = ""
	for action: String in State.ACTIONS:
		if int(bindings.get(action, 0)) == code:
			asked = action
			key = _game_key(action)
	if asked == "" and event is InputEventJoypadButton and PAD.get(code - 1000, 0) is String:
		asked = String(PAD[code - 1000])
	if host is Node and out.pressed and not out.echo:
		var MainMap := preload("res://scenes/main_map.gd")
		if asked == "map":
			MainMap.toggle(host)
			return null
		# Alt+Tab 이나 Shift, Ctrl 만 누른 것으로는 지도를 닫지 않는다
		if MainMap.is_open(host) and not code in [KEY_ALT, KEY_CTRL, KEY_SHIFT, KEY_META, KEY_CAPSLOCK]:
			MainMap.close(host)
			var walker: Variant = host.get("_player")
			if code == KEY_SPACE and walker is Object and (walker as Object).has_method("press_jump"):
				(walker as Object).call("press_jump", true, false)  # 지도를 덮은 그 누름으로 뛰지 않는다
			# 첫 누름은 지도만 닫는다(F9 가 바로 불러와 진행이 사라졌다). 다른 창으로 가는 키만 이어 간다
			if not (asked in ["inventory", "crafting", "journal"]):
				return null
	if asked == "map":
		return null
	if key == 0 and event is InputEventKey:
		# 다른 곳으로 옮긴 동작의 옛 키는 아무 일도 하지 않는다
		key = 0 if _action_of(code) != "" else code
	elif key == 0:
		var pad: Variant = PAD.get(code - 1000, 0)
		key = _game_key(pad) if pad is String else int(pad)
	if key == 0:
		return null
	out.keycode = key as Key
	return out

static func label(host: Object, action: String) -> String:
	var code: int = int((_state(host).get("bindings", State.DEFAULT_BINDINGS) as Dictionary).get(action, 0))
	if code >= 1000 and code < 2000:
		return "Pad%d" % (code - 1000)
	var named := InputEventKey.new()
	named.keycode = code as Key
	return named.as_text_keycode()

## 화면 아래 조작 안내. 걷기 키가 기본이면 "WASD"
static func guide(host: Object) -> String:
	var bound: Dictionary = _state(host).get("bindings", State.DEFAULT_BINDINGS)
	if _guide_text != "" and bound == _guide_for:  # 매 프레임 불린다. 키를 바꾼 때만 다시 만든다
		return _guide_text
	_guide_for = bound.duplicate()
	var walk: PackedStringArray = []
	for action: String in ["forward", "left", "back", "right"]:
		walk.append(label(host, action))
	var joined: String = "".join(walk) if "".join(walk).length() == 4 else "/".join(walk)
	var sneak: String = (" · Ctrl 살금살금" if _sneak_free(host) else "") + (" · Space 점프" if _jump_free(host) else "")
	_guide_text = "%s 걷기 · %s 달리기%s · %s 살피기 · %s 지도 · %s 가방 · %s 공책 · %s 저장" % [joined, label(host, "sprint"), sneak, label(host, "inspect"), label(host, "map"), label(host, "inventory"), label(host, "journal"), label(host, "save")]
	return _guide_text

## 가방, 만들기, 공책이 열리면 마우스를 푼다. 되돌리는 곳은 sync_mouse 하나다
static func free_mouse(host: Object, result: Dictionary) -> Dictionary:
	if bool(result.get("ok", false)) and bool(result.get("open", false)) and DisplayServer.get_name() != "headless" and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		host.set_meta("mouse_want", true)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return result

## 시점용으로 마우스를 다시 잡아야 하는가: 한 번 잡은(또는 시작한) 뒤이고, 타이틀도 창도 없고, 게임 창이 앞에 있다
static func wants_capture(host: Object, focused: bool) -> bool:
	return focused and bool(host.get_meta("mouse_want", false)) and not host.has_meta("title_layer") and not preload("res://scenes/main_panels.gd").window_open(host)

## main._process가 매 프레임 부른다. 일시정지 중에는 멈춰 있다가 메뉴가 닫힌 다음 프레임에 되돌린다
static func sync_mouse(host: Object) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		host.set_meta("mouse_want", true)
	elif wants_capture(host, DisplayServer.window_is_focused() and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_MINIMIZED):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
