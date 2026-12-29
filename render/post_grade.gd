# file: render/post_grade.gd
extends RefCounted

const MINUTES_PER_DAY := 1440.0
const MAX_BLUR_FRACTION := 0.015
const MIN_NIGHT_EXPOSURE := 0.65
const RUN_SPEED_THRESHOLD_MPS := 4.0
const TURN_RATE_THRESHOLD_RPS := 2.2
const WING_FLAP_THRESHOLD := 0.6

var _quality: String = "HIGH"
var _motion_blur_enabled: bool = true


static func get_compositor_shader_path() -> String:
	return "res://render/shaders/motion_blur.glsl"


static func compute_grade(minute: float, weather: Dictionary = {}) -> Dictionary:
	var wrapped: float = fposmod(minute, MINUTES_PER_DAY)
	var daylight: float = 0.5 + 0.5 * cos(TAU * (wrapped - 720.0) / MINUTES_PER_DAY)
	daylight = clampf(daylight, 0.0, 1.0)

	var kind: String = "CLEAR"
	if weather.has("kind"):
		var kind_value: Variant = weather["kind"]
		if kind_value is String:
			kind = String(kind_value)
	var rain_mm_h: float = 0.0
	if weather.has("rain_mm_h"):
		var rain_value: Variant = weather["rain_mm_h"]
		if rain_value is float or rain_value is int:
			rain_mm_h = clampf(float(rain_value), 0.0, 200.0)
	var is_rain: bool = kind == "RAIN" or rain_mm_h > 0.0
	var is_fog: bool = kind == "FOG"
	var is_cloudy: bool = kind == "CLOUDY"
	var is_gust: bool = kind == "GUST"

	var rain_factor: float = clampf(rain_mm_h / 20.0, 0.0, 1.0) if is_rain else 0.0
	var weather_dark: float = 0.0
	if is_rain:
		weather_dark += 0.08 + 0.12 * rain_factor
	if is_fog:
		weather_dark += 0.04
	if is_cloudy:
		weather_dark += 0.02
	if is_gust:
		weather_dark += 0.01
	weather_dark = clampf(weather_dark, 0.0, 0.22)

	var exposure: float = clampf(1.075 + 0.06 * (1.0 - daylight) - weather_dark, MIN_NIGHT_EXPOSURE, 1.25)

	var brightness: float = clampf(0.95 + 0.05 * daylight - 0.04 * rain_factor - (0.02 if is_fog else 0.0), 0.78, 1.00)
	if daylight < 0.05:
		brightness = maxf(brightness, 0.95)

	var contrast: float = 0.90 + 0.12 * daylight - 0.06 * rain_factor - (0.02 if is_fog else 0.0)
	contrast = clampf(contrast, 0.72, 1.15)

	var saturation: float = 0.95 + 0.08 * daylight - 0.12 * rain_factor - (0.03 if is_fog else 0.0)
	saturation = clampf(saturation, 0.55, 1.15)

	var dawn_dusk: float = 4.0 * daylight * (1.0 - daylight)
	var color_temp: float = lerpf(-0.55, -0.12, daylight) + 0.935 * dawn_dusk
	if is_rain:
		color_temp -= 0.70
	if is_fog:
		color_temp -= 0.25
	if is_cloudy:
		color_temp -= 0.10
	color_temp = clampf(color_temp, -1.0, 1.0)

	var warm_amount: float = clampf((color_temp + 1.0) * 0.5, 0.0, 1.0)
	var cool_color: Color = Color(0.85, 0.90, 1.0, 1.0)
	var warm_color: Color = Color(1.0, 0.90, 0.75, 1.0)
	var tint_color: Color = cool_color.lerp(warm_color, warm_amount)

	return {
		"minute_of_day": wrapped,
		"exposure": exposure,
		"brightness": brightness,
		"contrast": contrast,
		"saturation": saturation,
		"color_temp": color_temp,
		"tint_color": tint_color,
	}

static func compute_motion_blur(cam_speed_mps: float, cam_turn_rps: float, entity_speed_mps: float = 0.0, wing_activity: float = 0.0, quality: String = "HIGH", user_enabled: bool = true) -> Dictionary:
	var disabled: Dictionary = {
		"enabled": false,
		"strength": 0.0,
		"max_length_frac": 0.0,
		"camera_factor": 0.0,
		"entity_factor": 0.0,
	}
	if not user_enabled or quality == "LOW":
		return disabled

	var speed_factor: float = 0.0
	if cam_speed_mps > RUN_SPEED_THRESHOLD_MPS:
		speed_factor = clampf((cam_speed_mps - RUN_SPEED_THRESHOLD_MPS) / 12.0, 0.0, 1.0)
	var turn_factor: float = 0.0
	if cam_turn_rps > TURN_RATE_THRESHOLD_RPS:
		turn_factor = clampf((cam_turn_rps - TURN_RATE_THRESHOLD_RPS) / 6.0, 0.0, 1.0)
	var camera_factor: float = maxf(speed_factor, turn_factor)

	var entity_factor: float = 0.0
	if entity_speed_mps > 3.5:
		entity_factor = maxf(entity_factor, clampf((entity_speed_mps - 3.5) / 8.5, 0.0, 1.0))
	if wing_activity > WING_FLAP_THRESHOLD:
		entity_factor = maxf(entity_factor, clampf((wing_activity - WING_FLAP_THRESHOLD) / (1.0 - WING_FLAP_THRESHOLD), 0.0, 1.0))
	entity_factor = clampf(entity_factor, 0.0, 1.0)

	if camera_factor <= 0.0 and entity_factor <= 0.0:
		return disabled

	var quality_scale: float = 1.0
	if quality == "MEDIUM":
		quality_scale = 0.7
	elif quality == "ULTRA":
		quality_scale = 1.0

	var combined: float = maxf(camera_factor, entity_factor) * quality_scale
	var strength: float = clampf(0.5 * combined, 0.0, 0.5)
	var max_length_frac: float = clampf(MAX_BLUR_FRACTION * combined, 0.0, MAX_BLUR_FRACTION)
	if strength <= 0.0:
		return disabled

	return {
		"enabled": true,
		"strength": strength,
		"max_length_frac": max_length_frac,
		"camera_factor": clampf(camera_factor, 0.0, 1.0),
		"entity_factor": entity_factor,
	}


static func apply_grade_to_environment(grade: Dictionary, env: Environment, exposure_boost: float = 0.0) -> void:
	if env == null:
		return
	var exposure: float = 1.0
	if grade.has("exposure"):
		exposure = float(grade["exposure"])
	var brightness: float = 1.0
	if grade.has("brightness"):
		brightness = float(grade["brightness"])
	var contrast: float = 1.0
	if grade.has("contrast"):
		contrast = float(grade["contrast"])
	var saturation: float = 1.0
	if grade.has("saturation"):
		saturation = float(grade["saturation"])
	var boost: float = clampf(exposure_boost, 0.0, 0.6) if is_finite(exposure_boost) else 0.0
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = exposure + boost
	env.adjustment_enabled = true
	env.adjustment_brightness = brightness
	env.adjustment_contrast = contrast
	env.adjustment_saturation = saturation
	var tint: Color = Color(1.0, 1.0, 1.0, 1.0)
	var tint_value: Variant = grade.get("tint_color", null)
	if tint_value is Color:
		tint = tint.lerp(tint_value, 0.5)
	var peak: float = maxf(tint.r, maxf(tint.g, tint.b))
	if peak > 0.0:
		tint = Color(tint.r / peak, tint.g / peak, tint.b / peak, 1.0)
	var ramp: GradientTexture1D = env.adjustment_color_correction as GradientTexture1D
	if ramp == null:
		ramp = GradientTexture1D.new()
		ramp.gradient = Gradient.new()
		env.adjustment_color_correction = ramp
	ramp.gradient.set_color(1, tint)

func setup_settings(quality: String = "HIGH", motion_blur_enabled: bool = true) -> void:
	_quality = quality
	_motion_blur_enabled = motion_blur_enabled


func set_motion_blur_enabled(enabled: bool) -> void:
	_motion_blur_enabled = enabled


func set_quality(quality: String) -> void:
	_quality = quality


func evaluate(minute: float, weather: Dictionary, cam_speed_mps: float, cam_turn_rps: float, entity_speed_mps: float = 0.0, wing_activity: float = 0.0) -> Dictionary:
	var grade: Dictionary = compute_grade(minute, weather)
	var motion_blur: Dictionary = compute_motion_blur(cam_speed_mps, cam_turn_rps, entity_speed_mps, wing_activity, _quality, _motion_blur_enabled)
	return {
		"grade": grade,
		"motion_blur": motion_blur,
	}

static func step_shade_exposure(current_boost: float, shade_amount: float, delta: float, max_boost: float = 0.36, adapt_sec: float = 1.5) -> float:
	var cap: float = clampf(max_boost, 0.0, 0.6) if is_finite(max_boost) else 0.36
	var cur: float = clampf(current_boost, 0.0, cap) if is_finite(current_boost) else 0.0
	if not is_finite(delta) or delta <= 0.0:
		return cur
	var shade: float = clampf(shade_amount, 0.0, 1.0) if is_finite(shade_amount) else 0.0
	var dur: float = clampf(adapt_sec, 0.2, 5.0) if is_finite(adapt_sec) else 1.5
	var target: float = cap * shade
	var alpha: float = 1.0 - exp(-2.5 * delta / dur)
	return clampf(lerpf(cur, target, alpha), 0.0, cap)
