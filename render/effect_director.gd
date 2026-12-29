# file: render/effect_director.gd
extends RefCounted

const EFFECTS_QUALITIES := ["LOW", "MEDIUM", "HIGH"]
const MAX_PLANAR_REFLECTION_DIST_M := 120.0
const CLEAR_MIDDAY_GLOBAL_FOG_MAX := 0.002
const HYSTERESIS_SEC := 1.25
const SMOOTH_SPEED := 3.0

var _max_planar_dist_m: float = MAX_PLANAR_REFLECTION_DIST_M
var _planar_enabled: bool = false
var _lock_remaining: float = 0.0
var _initialized: bool = false

var _prev_planar_strength: float = 0.0
var _prev_global_fog_density: float = 0.0
var _prev_fog_height_density: float = 0.06
var _prev_volumetric_fog_strength: float = 0.0
var _prev_particles: Dictionary = {}
var _prev_procedural_noise: float = 0.0
var _prev_hdri_sky: float = 0.0


func setup(effects_data: Dictionary = {}) -> void:
	_max_planar_dist_m = MAX_PLANAR_REFLECTION_DIST_M
	var effects: Array = []
	if effects_data.has("effects"):
		var raw: Variant = effects_data["effects"]
		if raw is Array:
			effects = raw
	for entry in effects:
		if entry is Dictionary:
			var e: Dictionary = entry
			if String(e.get("kind", "")) == "planar_reflection":
				var raw_d: Variant = e.get("max_distance_m", 0.0)
				if raw_d is float or raw_d is int:
					_max_planar_dist_m = clampf(float(raw_d), 1.0, 120.0)
				break
	reset()


func reset() -> void:
	_planar_enabled = false
	_lock_remaining = 0.0
	_initialized = false
	_prev_planar_strength = 0.0
	_prev_global_fog_density = 0.0
	_prev_fog_height_density = 0.06
	_prev_volumetric_fog_strength = 0.0
	_prev_particles = {}
	_prev_procedural_noise = 0.0
	_prev_hdri_sky = 0.0


func decide(cam_pos: Vector3, biome: String, minute: float, weather: Dictionary, quality: String = "HIGH", dt: float = 0.016, places: Array = [], dist_to_water_m: float = 0.0) -> Dictionary:
	var q: String = quality
	if not EFFECTS_QUALITIES.has(q):
		q = "HIGH"
	var minute_of_day: float = fposmod(minute, 1440.0)
	var hour: float = minute_of_day / 60.0
	var wkind: String = String(weather.get("kind", "CLEAR"))
	if not ["CLEAR", "CLOUDY", "RAIN", "FOG", "GUST"].has(wkind):
		wkind = "CLEAR"
	var is_midday: bool = minute_of_day >= 600.0 and minute_of_day <= 900.0

	# Planar reflection target with hysteresis.
	var desired: bool = false
	var target_name: String = ""
	if biome == "FRESHWATER":
		target_name = "lake"
		desired = dist_to_water_m <= _max_planar_dist_m
	elif biome == "ESTUARY":
		target_name = "estuary"
		desired = dist_to_water_m <= _max_planar_dist_m
	if q == "LOW":
		_planar_enabled = false
		_lock_remaining = 0.0
	elif _lock_remaining > 0.0:
		_lock_remaining = maxf(0.0, _lock_remaining - dt)
	elif desired != _planar_enabled:
		_planar_enabled = desired
		_lock_remaining = HYSTERESIS_SEC
	var planar_target: String = target_name if _planar_enabled else ""
	var planar_count: int = 1 if _planar_enabled else 0
	var base: float = 0.0
	if q == "HIGH":
		base = 0.90
	elif q == "MEDIUM":
		base = 0.65
	var wmult: float = 1.0
	if wkind == "CLOUDY":
		wmult = 0.85
	elif wkind == "FOG":
		wmult = 0.55
	elif wkind == "RAIN":
		wmult = 0.20
	elif wkind == "GUST":
		wmult = 0.15
	var planar_strength_target: float = base * wmult if _planar_enabled else 0.0

	# Global fog density.
	var global_fog_target: float = 0.0014
	if wkind == "CLEAR":
		global_fog_target = 0.0005 if is_midday else 0.0014
	elif wkind == "CLOUDY":
		global_fog_target = 0.0025
	elif wkind == "RAIN":
		global_fog_target = 0.0045
	elif wkind == "GUST":
		global_fog_target = 0.0020
	elif wkind == "FOG":
		global_fog_target = 0.0115

	var fog_height_target: float = 0.12 if wkind == "FOG" else 0.06

	# Volumetric fog strength.
	var volumetric_target: float = 0.10
	if wkind == "FOG":
		volumetric_target = 0.75
	elif biome == "LOWLAND_FOREST" and hour < 10.0:
		volumetric_target = 0.60
	elif (biome == "FRESHWATER" or biome == "ESTUARY") and hour < 10.0:
		volumetric_target = 0.55
	elif wkind == "CLEAR" and is_midday:
		volumetric_target = 0.03
	elif wkind == "RAIN":
		volumetric_target = 0.35
	elif wkind == "CLOUDY":
		volumetric_target = 0.25
	elif wkind == "GUST":
		volumetric_target = 0.20
	elif wkind == "CLEAR":
		volumetric_target = 0.10

	# Particles.
	var p_rain: float = 0.9 if wkind == "RAIN" else 0.0
	var p_spray: float = 0.65 if biome == "ROCKY_SHORE" else 0.0
	var p_mist: float = 0.55 if (biome == "FRESHWATER" or biome == "ESTUARY") else 0.0
	var p_pollen: float = 0.0
	if biome == "MEADOW" and hour >= 7.0 and hour < 17.0 and (wkind == "CLEAR" or wkind == "CLOUDY"):
		p_pollen = 0.45
	var p_leaves: float = 0.70 if (biome == "LOWLAND_FOREST" and wkind == "GUST") else 0.0
	var p_firefly: float = 0.0
	if biome == "ESTUARY" and (hour >= 19.0 or hour < 5.0):
		p_firefly = 0.80
	var particle_targets: Dictionary = {
		"rain": p_rain,
		"spray": p_spray,
		"mist": p_mist,
		"pollen": p_pollen,
		"falling_leaves": p_leaves,
		"firefly": p_firefly,
	}
	var procedural_target: float = 0.65
	var hdri_target: float = 0.85

	var factor: float = 1.0 - exp(-SMOOTH_SPEED * clampf(dt, 0.0, 10.0))
	var planar_strength: float
	if q == "LOW":
		planar_strength = 0.0
		_prev_planar_strength = 0.0
	elif not _initialized:
		planar_strength = planar_strength_target
		_prev_planar_strength = planar_strength
	else:
		planar_strength = lerpf(_prev_planar_strength, planar_strength_target, factor)
		_prev_planar_strength = planar_strength

	var global_fog: float
	var fog_height: float
	var volumetric: float
	var procedural: float
	var hdri: float
	if not _initialized:
		global_fog = global_fog_target
		fog_height = fog_height_target
		volumetric = volumetric_target
		procedural = procedural_target
		hdri = hdri_target
		_prev_global_fog_density = global_fog
		_prev_fog_height_density = fog_height
		_prev_volumetric_fog_strength = volumetric
		_prev_procedural_noise = procedural
		_prev_hdri_sky = hdri
		_prev_particles = particle_targets.duplicate()
	else:
		global_fog = lerpf(_prev_global_fog_density, global_fog_target, factor)
		fog_height = lerpf(_prev_fog_height_density, fog_height_target, factor)
		volumetric = lerpf(_prev_volumetric_fog_strength, volumetric_target, factor)
		procedural = lerpf(_prev_procedural_noise, procedural_target, factor)
		hdri = lerpf(_prev_hdri_sky, hdri_target, factor)
		_prev_global_fog_density = global_fog
		_prev_fog_height_density = fog_height
		_prev_volumetric_fog_strength = volumetric
		_prev_procedural_noise = procedural
		_prev_hdri_sky = hdri

	var particles: Dictionary = {}
	for key in particle_targets.keys():
		var key_str: String = String(key)
		var tgt: float = float(particle_targets[key_str])
		if not _initialized:
			particles[key_str] = tgt
		else:
			var prev_p: float = float(_prev_particles.get(key_str, 0.0))
			particles[key_str] = lerpf(prev_p, tgt, factor)
	if _initialized:
		_prev_particles = particles.duplicate()
	_initialized = true

	return {
		"quality": q,
		"planar_reflection": {
			"enabled": _planar_enabled,
			"count": planar_count,
			"target": planar_target,
			"strength": clampf(planar_strength, 0.0, 1.0),
		},
		"global_fog_density": clampf(global_fog, 0.0, 0.05),
		"fog_height_density": maxf(fog_height, 0.001),
		"volumetric_fog_strength": clampf(volumetric, 0.0, 1.0),
		"particles": particles,
		"procedural_noise": clampf(procedural, 0.0, 1.0),
		"hdri_sky": clampf(hdri, 0.0, 1.0),
		"minute_of_day": minute_of_day,
	}


func get_state() -> Dictionary:
	return {
		"max_planar_dist_m": _max_planar_dist_m,
		"planar_enabled": _planar_enabled,
		"lock_remaining": _lock_remaining,
		"initialized": _initialized,
		"prev_planar_strength": _prev_planar_strength,
		"prev_global_fog_density": _prev_global_fog_density,
		"prev_fog_height_density": _prev_fog_height_density,
		"prev_volumetric_fog_strength": _prev_volumetric_fog_strength,
		"prev_particles": _prev_particles.duplicate(),
		"prev_procedural_noise": _prev_procedural_noise,
		"prev_hdri_sky": _prev_hdri_sky,
	}
