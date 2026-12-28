class_name GSWeather
extends Node3D

## A map's everyday weather, from a [GSWeatherDoc]: add the node, [method apply] the document,
## call [method advance] once a frame.
##
## [codeblock]
## var w := GSWeather.new()
## add_child(w)
## var res := w.apply(map_document["weather"])        # a GSResult; a bad document leaves it off
## w.lightning.connect(func(strike, level): ...)       # a game may add a light, a sound, a shake
## w.thunder.connect(func(sound, strike, metres, loudness): audio.play(sound, loudness))
## # once a frame, with the camera and the clock every client shares:
## w.advance(delta, camera.global_position, match_time_seconds)
## [/codeblock]
##
## [b]Precipitation is gs-fx's, fog is gs-lighting's, and both are optional.[/b] When gs-fx is
## in the build the precipitation section is handed to its weather node (volumes and all); when
## GameSpice Lighting is in the build the fog is written onto the world's existing [Environment] by
## the same code that writes a map's lighting, never a second [WorldEnvironment]. Neither is
## named in this file, so a headless server with neither still parses documents, runs the
## schedule, answers [method wind] and emits [signal lightning] and [signal thunder]. The
## addons are reached by path and API level ([method fx_available], [method lighting_available]).
##
## [b]Lightning is not networked.[/b] [method advance] takes the shared match time, and the strikes
## are a function of the document's seed and that time ([GSWeatherSchedule]). Pass a negative
## [param match_time] (the default) and the node counts its own clock from zero, which is right
## for a single-player game and wrong for anything that must agree.
##
## [b]Nothing runs in [code]_process[/code][/b]: the game calls [method advance], as with GameSpice FX.

const CHANNEL := "weather"

## OFF draws nothing (no precipitation, flash or bolt) but the schedule, wind and signals run.
enum Quality { OFF, LOW, HIGH }

## Fog is applied from this alone when GameSpice Lighting is absent; the path of the optional rig.
const _FX_SCRIPT := "res://addons/gs_fx/runtime/gs_fx_weather.gd"
const _LIGHT_RIG := "res://addons/gs_lighting/runtime/gs_light_rig.gd"
const _LIGHT_DOC := "res://addons/gs_lighting/core/gs_light_document.gd"

## The API levels of the optional addons this needs (what introduced what is used).
const FX_LEVEL := 5
const LIGHTING_LEVEL := 6

## A time step larger than this (a seek, a pause, a late join) skips events rather than replaying
## them: thirty seconds of thunder in one frame is not a storm.
const MAX_STEP := 5.0

## Emitted once at the moment a strike's flash begins, whatever the quality or accessibility
## settings (a game may still want the event). [param strike] is a [GSWeatherSchedule] strike.
signal lightning(strike: Dictionary, level: float)

## Emitted when a strike's thunder reaches the camera: flash time plus distance over the speed of
## sound. [param sound] is one of the document's thunder ids ([code]&""[/code] if none),
## [param loudness] is 0.2 to 1 by distance. The game plays it through GameSpice Audio.
signal thunder(sound: StringName, strike: Dictionary, metres: float, loudness: float)

## Emitted when a document is applied or cleared: [code]{"loop": id, "wind": id}[/code] (empty
## strings for none, an empty dictionary when cleared). The game starts or stops its own loops.
signal ambience_changed(ids: Dictionary)

## Forwarded from gs-fx when its weather node says the camera entered or left a precipitation
## volume: the moment to fade the ambience loop.
signal ambience_inside_changed(inside: bool)

## Off: nodes made from here on run the script frames (parity checks).
static var native := true
## The world's [WorldEnvironment]. Empty finds the viewport's own environment.
@export var environment_ref: GSNodeRef = null

## The camera [method advance_with_camera] follows.
@export var camera_ref: GSNodeRef = null

## Quality and accessibility. A game assigns its own, or lets [method apply_config] do it.
@export var config: GSWeatherConfig = GSWeatherConfig.new()

## Seconds a newly set document takes to come in: the precipitation's density and the fog's
## density rise from nothing (from the map's own fog) over this long instead of in one frame.
## 0 (the default) sets them at once.
@export_range(0.0, 30.0, 0.1, "or_greater") var fade_in: float = 0.0

## The Rust frame step; null on a subclass (its overrides run), without the native library, or with [member native] off.
var _native: Object = _make_native()
var doc: GSWeatherDoc = null

var _fx: Node3D = null:
	set(value):
		_fx = value
		_fx_has_gust = value != null and value.has_method("set_gust")  # perf-lint: allow dynamic_call once per fx swap, caches the answer for the frame loop
var _fx_quality: int = -1
var _fx_density: float = -1.0
var _clock: float = 0.0
var _last_t: float = 0.0
var _have_t: bool = false
var _wind: Vector3 = Vector3.ZERO
var _time: float = 0.0
# 0 to 1 while a document fades in ([member fade_in]); the precipitation follows it in tenths.
var _ramp: float = 1.0

var _env: Environment = null
var _fog_dirty: bool = false
var _fog_saved: Dictionary = {}
# The fog density a fade goes from and to; GSSimWeather writes the steps between.
var _fog_from: float = 0.0
var _fog_full: float = 0.0
var _env_warned: bool = false
var _ref_warned: bool = false

var _sky: Node = null
var _sky_bound: bool = false
## When this node came up, and how long after that its first weather counts as already running.
var _entered_at: int = Time.get_ticks_msec()
const JOIN_MSEC := 5000
var _sky_queued: bool = false
var _sky_hour: float = -1.0
var _sky_cycle: float = 0.0
var _sky_level: float = 1.0
var _flashing: bool = false
var _flash_base_bg: float = 0.0
var _flash_base_amb: float = 0.0
# Cached once gs-fx is built, so advance() does no per-frame has_method lookup.
var _fx_has_gust: bool = false
var _flash_level: float = 0.0
var _bolt: MeshInstance3D = null
var _bolt_slot: int = -1


## Whether GameSpice FX is in this build at a level that has the weather node.
static func fx_available() -> bool:
	return GSAddonApi.build_level("gs_fx") >= FX_LEVEL


## Whether GameSpice Lighting is in this build at a level that can write fog onto an environment.
static func lighting_available() -> bool:
	return GSAddonApi.build_level("gs_lighting") >= LIGHTING_LEVEL


## Whether this process can draw. False on a dedicated server or any headless run.
static func can_render() -> bool:
	return not GSPlatform.is_headless()


## Takes the quality tier and accessibility switches from [param cfg].
func apply_config(cfg: GSWeatherConfig) -> void:
	config = cfg


## Validates [param data] (a dictionary, or an already parsed [GSWeatherDoc]) and sets up from
## it. A bad document is refused with a WARN and leaves the previous weather alone.
func apply(data: Variant) -> GSResult:
	var parsed: GSWeatherDoc = null
	if data is GSWeatherDoc:
		parsed = data
	elif data is Dictionary:
		var floor_s: float = config.min_thunder_interval if config != null else GSWeatherDoc.MIN_INTERVAL
		var res := GSWeatherDoc.parse(data, floor_s)
		if not res.ok:
			GSLog.warn(CHANNEL, "weather document refused", {"why": res.error.message})
			return res
		parsed = res.value
		if parsed.has_thunder and parsed.thunder_interval < GSWeatherDoc.MIN_INTERVAL:
			GSLog.warn(CHANNEL, "thunder faster than the photosensitivity floor (min_thunder_interval lowered)",
				{"mean_interval": parsed.thunder_interval, "default_floor": GSWeatherDoc.MIN_INTERVAL})
	else:
		return GSResult.fail(GSError.CODE_INVALID, "weather: apply() takes a Dictionary or a GSWeatherDoc")
	setup(parsed)
	return GSResult.success(parsed)


## Uses [param d]. Replaces whatever weather was set up, restoring the fog first.
func setup(d: GSWeatherDoc) -> void:
	_teardown()
	doc = d
	_have_t = false
	_clock = 0.0
	_fog_dirty = d.has_fog
	_ramp = 0.0 if fade_in > 0.0 else 1.0
	if d.has_precipitation:
		_build_fx()
	GSLog.info(CHANNEL, "weather set", {"doc": d.describe(), "fx": _fx != null, "fog_via": "gs-lighting" if lighting_available() else "plain"})
	ambience_changed.emit({"loop": d.ambience_loop, "wind": d.ambience_wind} if d.has_ambience else {})
	_queue_sky()


## Removes the weather: precipitation gone, the world's own fog and light put back.
func clear() -> void:
	_teardown()
	doc = null
	_wind = Vector3.ZERO
	ambience_changed.emit({})
	_queue_sky()


## The time of day ([param hour] 0 to 24, below zero the map's own light), the real seconds a full day takes (0 stands
## still) and the brightness of the whole level (1 the map's own). Needs GameSpice Sim, as the overcast sky does.
# hot-script: rules a settings change, passed on to GSSimSkyLight
func set_time_of_day(hour: float, cycle_sec: float = 0.0, level: float = 1.0) -> void:
	_sky_hour = hour
	_sky_cycle = cycle_sec
	_sky_level = level
	_queue_sky()


## Looks for the level's lights and surfaces again: call after the level was replaced.
func rebind_sky() -> void:
	_sky_bound = false
	_queue_sky()


# Once at the end of the frame, however many changes it had.
# hot-script: rules a change of weather or settings, passed on to GSSimSkyLight
func _queue_sky() -> void:
	if not _sky_queued:
		_sky_queued = true
		_drive_sky.call_deferred()  # perf-lint: allow dynamic_call once per change of weather or settings


# Cloud, and how much of a storm, for what is falling and hanging in the air. Runs on a weather
# or settings change, never each frame: the light itself is GSSimSkyLight's.
# native-twin: GSSimSkyLight.bind_level
func _drive_sky() -> void:
	_sky_queued = false
	if not is_inside_tree():
		return
	var overcast := 0.0
	var storm := 0.0
	if doc != null and doc.has_precipitation:
		overcast = 0.75 + 0.25 * clampf(doc.precip_density, 0.0, 1.0)
	elif doc != null and doc.has_fog:
		# Rain a player does not draw keeps its cloud, a map's thin haze its blue sky.
		overcast = clampf(doc.fog_max_density * 1.25, 0.0, 0.9)
	if doc != null and doc.has_thunder:
		overcast = maxf(overcast, 0.9)
		storm = 1.0
	elif doc != null and doc.has_precipitation and doc.precip_kind == "rain":
		# A downpour is as dark as a storm, with or without lightning.
		storm = clampf(doc.precip_density - 1.0, 0.0, 1.0)
	var first := _sky == null
	if first:
		if (overcast <= 0.0 and _sky_hour < 0.0 and is_equal_approx(_sky_level, 1.0)) or not ClassDB.class_exists(&"GSSimSkyLight"):
			return
		_sky = ClassDB.instantiate(&"GSSimSkyLight")
		add_child(_sky)
	_sky.call("set_time", _sky_hour, _sky_cycle, _sky_level)  # perf-lint: allow dynamic_call on a weather or settings change only
	# A player who joins into rain sees it at once; rain that starts in a running match fades in.
	_sky.call("set_weather", overcast, storm, first and Time.get_ticks_msec() - _entered_at < JOIN_MSEC)  # perf-lint: allow dynamic_call on a weather or settings change only
	if not _sky_bound:
		_sky_bound = true
		var mood := ShaderMaterial.new()
		mood.shader = preload("gs_mood_sky.gdshader")
		_sky.call("bind_level", get_viewport(), mood, self)  # perf-lint: allow all once a level
	else:
		_sky.call("refresh")  # perf-lint: allow dynamic_call on a weather or settings change only


## Once a frame. [param camera_pos] places the precipitation and the thunder's delay;
## [param match_time] is the shared clock in seconds (negative: use this node's own clock).
# native-twin: GSSimWeather.advance
func advance(delta: float, camera_pos: Vector3, match_time: float = -1.0) -> void:
	if _native != null:
		_native.call("advance", self, delta, camera_pos, match_time)  # perf-lint: allow dynamic_call one call a frame into Rust
		return
	if doc == null:
		return
	if match_time >= 0.0:
		_time = match_time
	else:
		_clock += delta
		_time = _clock
	_wind = GSWeatherSchedule.wind_at(doc, _time)
	if _ramp < 1.0:
		_ramp = minf(1.0, _ramp + delta / fade_in) if fade_in > 0.0 else 1.0
		_fog_dirty = _fog_dirty or doc.has_fog
	_sync_fx(delta, camera_pos)
	_apply_fog()
	_events(camera_pos)
	_update_flash(camera_pos)


## [method advance] with the camera from [member camera_ref].
func advance_with_camera(delta: float, match_time: float = -1.0) -> void:
	var cam := camera_ref.resolve_or_null(self) as Camera3D if camera_ref != null else get_viewport().get_camera_3d()
	if cam == null:
		return
	advance(delta, cam.global_position, match_time)


## The wind now, in metres per second: for foliage, flags, projectiles, smoke. Zero with no wind.
func wind() -> Vector3:
	return _wind


## What gusts add to the document's steady wind right now (horizontal): the lean GameSpice FX's [code]set_gust[/code] gets.
func gust() -> Vector3:
	if doc == null:
		return Vector3.ZERO
	var steady := doc.wind_vector if doc.has_wind else Vector3.ZERO
	var g := _wind - steady
	return Vector3(g.x, 0.0, g.z)


## The flash brightness applied this frame, 0 to 1 (after the player's flash scale).
func flash_level() -> float:
	return _flash_level


## The time the last [method advance] used.
func current_time() -> float:
	return _time


## One line for a console or a debug overlay.
func describe() -> String:
	if doc == null:
		return "weather: none"
	return "weather: %s | precip %s, fog %s, quality %s, wind %s, flash %.2f, t=%.1f" % [
		doc.describe(),
		("drawn by gs-fx" if _fx != null else ("not drawn (gs-fx absent or no display)" if doc.has_precipitation else "none")),
		("on" if _env != null and _env.fog_enabled and doc.has_fog else ("pending" if _fog_dirty else "none")),
		Quality.keys()[clampi(config.quality, 0, 2)], _wind, _flash_level, _time,
	]


# --- internals ----------------------------------------------------------------

func _build_fx() -> void:
	if not fx_available() or not can_render():
		GSLog.debug(CHANNEL, "precipitation kept, not drawn", {"fx": fx_available(), "display": can_render()})
		return
	var script: Script = load(_FX_SCRIPT)
	_fx = script.new() as Node3D
	add_child(_fx)
	_fx_quality = -1
	_fx_density = -1.0
	var res: Variant = _fx.call("apply", doc.precipitation_dict())
	if res is GSResult and not (res as GSResult).ok:
		GSLog.warn(CHANNEL, "gs-fx refused the precipitation", {"why": (res as GSResult).error.message})
		_fx.queue_free()
		_fx = null
		return
	if _fx.has_signal("audible_changed"):
		_fx.connect("audible_changed", func(_sound: StringName, inside: bool) -> void: ambience_inside_changed.emit(inside))


func _sync_fx(delta: float, camera_pos: Vector3) -> void:
	if _fx == null:
		return
	# GameSpice FX marks itself dirty on every set, so only touch it when something changed.
	if config.quality != _fx_quality:
		_fx_quality = config.quality
		_fx.set("quality", config.quality)  # perf-lint: allow dynamic_call only when the setting changed
	# A fade steps in tenths: each step rebuilds gs-fx's flakes, so not every frame.
	var density := config.density_scale * ceilf(_ramp * 10.0) / 10.0
	if not is_equal_approx(density, _fx_density):
		_fx_density = density
		_fx.set("density_scale", density)  # perf-lint: allow dynamic_call only when the setting or the fade's tenth changed
	# gs-fx is optional and has no class_name here, so it is driven by name.
	if _fx_has_gust:
		_fx.call("set_gust", gust())  # perf-lint: allow dynamic_call optional addon without class_name
	_fx.call("advance", delta, camera_pos)  # perf-lint: allow dynamic_call optional addon without class_name


func _find_env() -> Environment:
	if not is_inside_tree():
		return null
	if environment_ref != null:
		var res := environment_ref.resolve(self)
		var we: WorldEnvironment = res.value as WorldEnvironment if res.ok else null
		if we != null and we.environment != null:
			return we.environment
		if not _ref_warned:
			_ref_warned = true
			GSLog.warn(CHANNEL, "environment_ref found no WorldEnvironment with an Environment; using the viewport's", {"ref": environment_ref.describe()})
	var w := get_viewport().find_world_3d() if get_viewport() != null else null
	return w.environment if w != null else null


func _apply_fog() -> void:
	if not _fog_dirty:
		return
	var env := _find_env()
	if env == null:
		if not _env_warned:
			_env_warned = true
			GSLog.warn(CHANNEL, "no world environment to write fog onto; the fog waits for one (weather never makes a second)")
		return
	# Saved once per environment: a fade lerps from the map's own fog, not from weather's last frame.
	if _fog_saved.is_empty() or env != _env:
		if _sky != null:
			_sky.call("restore")
		_fog_saved = _snapshot_fog(env)
		_fog_from = env.fog_density if env.fog_enabled else 0.0
	_env = env
	if lighting_available():
		var light_doc: Variant = (load(_LIGHT_DOC) as Script).call("from_dictionary", {"fog": {
			"enabled": true, "colour": [doc.fog_colour.r, doc.fog_colour.g, doc.fog_colour.b],
			"start": doc.fog_start, "end": doc.fog_end, "max_density": doc.fog_max_density}})
		(load(_LIGHT_RIG) as Script).call("apply_fog", env, light_doc, 1.0)
	else:
		_apply_fog_plain(env)
	_fog_full = env.fog_density
	if _ramp < 1.0:
		env.fog_density = lerpf(_fog_from, _fog_full, _ramp)
	_fog_dirty = false
	if _sky != null:
		_sky.call("refresh")


## What gs-lighting's rig writes, for a build without it. A test pins the two together.
func _apply_fog_plain(env: Environment) -> void:
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = doc.fog_colour
	env.fog_depth_begin = doc.fog_start
	env.fog_depth_end = maxf(doc.fog_end, doc.fog_start + 1.0)
	env.fog_density = clampf(doc.fog_max_density, 0.0, 1.0)
	env.fog_depth_curve = 1.0
	env.fog_sky_affect = 0.0


static func _snapshot_fog(env: Environment) -> Dictionary:
	return {
		"fog_enabled": env.fog_enabled, "fog_mode": env.fog_mode, "fog_light_color": env.fog_light_color,
		"fog_depth_begin": env.fog_depth_begin, "fog_depth_end": env.fog_depth_end,
		"fog_density": env.fog_density, "fog_depth_curve": env.fog_depth_curve,
		"fog_sky_affect": env.fog_sky_affect,
	}


func _events(camera_pos: Vector3) -> void:
	var t := _time
	if _have_t and t > _last_t and t - _last_t <= MAX_STEP:
		_emit_strikes(_last_t, t, camera_pos)
	_last_t = t
	_have_t = true


# Split from _events so the per-frame path stays a time compare: the lists are only built
# when a doc has thunder, and they hold a strike only on the frame it happens.
func _emit_strikes(t0: float, t: float, camera_pos: Vector3) -> void:
	if not doc.has_thunder:
		return
	for st: Dictionary in GSWeatherSchedule.strikes_between(doc, t0, t):
		lightning.emit(st, GSWeatherSchedule.flash_envelope(doc, st, t))  # perf-lint: allow emit_in_loop one event per strike
	for th: Dictionary in GSWeatherSchedule.thunders_between(doc, camera_pos, t0, t):
		var metres: float = th["listener_distance"]
		thunder.emit(th["sound"], th, metres, GSWeatherSchedule.distance_dim(doc, metres))  # perf-lint: allow emit_in_loop one event per thunder


func _flash_allowed() -> bool:
	return config.quality > 0 and config.allow_flashes and config.flash_scale > 0.0


func _update_flash(camera_pos: Vector3) -> void:
	if not doc.has_thunder:
		_end_flash()
		return
	var env := _env if _env != null else _find_env()
	if env == null or not _flash_allowed():
		_end_flash()
		return
	_env = env
	var slot := GSWeatherSchedule.brightest_slot(doc, _time, camera_pos)
	var level := 0.0
	if slot >= 0:
		level = GSWeatherSchedule.slot_level(doc, slot, _time, camera_pos) * config.flash_scale
	_flash_level = level
	if level <= 0.0:
		_end_flash()
		return
	if not _flashing:
		_flashing = true
		_flash_base_bg = env.background_energy_multiplier
		_flash_base_amb = env.ambient_light_energy
	env.background_energy_multiplier = _flash_base_bg + level * doc.flash_sky
	env.ambient_light_energy = _flash_base_amb + level * doc.flash_ambient
	_draw_bolt(slot, camera_pos, level)


func _end_flash() -> void:
	_flash_level = 0.0
	if _flashing and _env != null:
		_env.background_energy_multiplier = _flash_base_bg
		_env.ambient_light_energy = _flash_base_amb
	_flashing = false
	if _bolt != null:
		_bolt.visible = false
	_bolt_slot = -1


func _draw_bolt(slot: int, camera_pos: Vector3, level: float) -> void:
	if not doc.bolt or config.quality < Quality.HIGH or not can_render() or slot < 0:
		return
	if _bolt == null:
		_bolt = MeshInstance3D.new()
		_bolt.top_level = true
		_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.disable_fog = true
		mat.albedo_color = Color(0.85, 0.9, 1.0, 1.0)
		_bolt.material_override = mat
		add_child(_bolt)
	var mat2 := _bolt.material_override as StandardMaterial3D
	mat2.albedo_color.a = clampf(level * 1.4, 0.0, 1.0)
	if _bolt_slot != slot:
		_bolt_slot = slot
		var st := GSWeatherSchedule.strike(doc, slot)
		var ground: Vector3 = st["position"]
		var top := ground + Vector3.UP * doc.thunder_height
		var metres := camera_pos.distance_to(ground)
		_bolt.mesh = GSWeatherBolt.mesh(GSWeatherBolt.points(doc, st, top, ground), camera_pos, 0.25 + metres * 0.006)
	_bolt.visible = true


func _teardown() -> void:
	_end_flash()
	if _sky != null:
		_sky.call("restore")
	if _bolt != null:
		_bolt.queue_free()
		_bolt = null
	if _fx != null:
		_fx.queue_free()
		_fx = null
	if _env != null and not _fog_saved.is_empty():
		for key in _fog_saved:
			_env.set(key, _fog_saved[key])
	_fog_saved = {}
	_fog_dirty = false
	_env_warned = false
	_env = null


## Only the stock script gets one: a subclass may have its own idea of a frame.
func _make_native() -> Object:
	if native and get_script() == GSWeather and ClassDB.class_exists(&"GSSimWeather"):
		return ClassDB.instantiate(&"GSSimWeather")
	return null
