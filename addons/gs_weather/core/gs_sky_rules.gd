class_name GSSkyRules
extends RefCounted

## The time of day and level brightness cvars, the same names in every game: [code]sv_time_of_day[/code],
## [code]sv_time_cycle_sec[/code] and [code]sv_light_level[/code]. REPLICATED: the server binds them ([method bind_cvars]),
## a client follows its link ([method follow_cvars]) and hands them to its [GSWeather] ([method drive]).
## The hour is a pure function of the shared clock, so a player who joins late sees the same sun.

signal changed

## Name, default, help.
const VARS := {
	"time_of_day": ["sv_time_of_day", "map",
		"Time of day: map (the map's own light), dawn, day, dusk, night, or an hour from 0 to 24."],
	"cycle_sec": ["sv_time_cycle_sec", "0",
		"Real seconds a full day takes. 0 keeps the time of day still."],
	"light_level": ["sv_light_level", "1",
		"Brightness of the whole level: 1 the map's own, 0.1 very dark, 2 bright."],
}
const HOURS := {"map": -1.0, "dawn": 6.5, "day": 13.0, "dusk": 17.5, "night": 0.0}
## Where a day cycle starts when the time of day is the map's own.
const MAP_HOUR := 12.0
const LIGHT_MIN := 0.1
const LIGHT_MAX := 2.0
## How often the running sky is held against the shared clock, and how far off (hours) it may be.
const RESYNC_SEC := 2.0
const RESYNC_HOURS := 0.25

var time_of_day: String = "map"
var cycle_sec: String = "0"
var light_level: String = "1"

var _weather: GSWeather = null
var _seconds: Callable = Callable()
## The hour last handed over and when (milliseconds): where the running sky should be by now.
var _handed_hour: float = -1.0
var _handed_at: int = 0


## The hour [param text] names, below zero for the map's own light, NAN for text that names none.
static func hour_of(text: String) -> float:
	var word := text.strip_edges().to_lower()
	if HOURS.has(word):
		return HOURS[word]
	if not word.is_valid_float():
		return NAN
	var hour := word.to_float()
	return fposmod(hour, 24.0) if hour >= 0.0 and hour <= 24.0 else NAN


## The hour at [param seconds] of the shared clock.
func hour_at(seconds: float) -> float:
	var hour := hour_of(time_of_day)
	var cycle := cycle_sec.to_float()
	if cycle <= 0.0:
		return hour
	return fposmod((MAP_HOUR if hour < 0.0 else hour) + seconds * 24.0 / cycle, 24.0)


## Hands the settings to [param weather], now and at each change. [param seconds] returns the shared clock.
func drive(weather: GSWeather, seconds: Callable = Callable()) -> void:
	_weather = weather
	_seconds = seconds
	apply()
	if weather != null and seconds.is_valid():
		var check := Timer.new()
		check.name = "SkyClock"
		check.wait_time = RESYNC_SEC
		check.autostart = true
		check.timeout.connect(resync)
		weather.add_child(check)


## Sets the light again when the shared clock has moved away from the running sky (a join's first ticks, a new match).
func resync() -> void:
	var cycle := cycle_sec.to_float()
	if cycle <= 0.0 or not _seconds.is_valid():
		return
	var shown := _handed_hour + float(Time.get_ticks_msec() - _handed_at) * 0.001 * 24.0 / cycle
	if absf(wrapf(hour_at(float(_seconds.call())) - shown, -12.0, 12.0)) > RESYNC_HOURS:
		apply()


## Sets the light again.
func apply() -> void:
	if _weather == null or not is_instance_valid(_weather):
		return
	var now := float(_seconds.call()) if _seconds.is_valid() else 0.0
	_handed_hour = hour_at(now)
	_handed_at = Time.get_ticks_msec()
	_weather.set_time_of_day(_handed_hour, cycle_sec.to_float(), light_level.to_float())


## Registers the cvars ([param add] is the module's `add_cvar`, taking flags as a fourth argument).
func bind_cvars(add: Callable, flags: int) -> Array:
	var out: Array = []
	for key: String in VARS:
		var row: Array = VARS[key]
		var made: Variant = add.call(row[0], str(get(key)), row[2], flags)
		if not (made is Object):
			continue
		var cv := made as Object
		if cv.has_signal(&"changed"):
			cv.connect(&"changed", func(_old: Variant, value: Variant) -> void: set_cvar(row[0], str(value)))
		if cv.has_method(&"get_string"):
			set_cvar(row[0], String(cv.call(&"get_string")))
		out.append(cv)
	return out


## Follows the server's values through its link; false for an older shell's link.
func follow_cvars(source: Object) -> bool:
	if source == null or not is_instance_valid(source):
		return false
	if not source.has_method(&"replicated_cvar") or not source.has_signal(&"replicated_cvar_changed"):
		return false
	for key: String in VARS:
		var held := String(source.call(&"replicated_cvar", VARS[key][0], ""))
		if held != "":
			set_cvar(VARS[key][0], held)
	if not source.is_connected(&"replicated_cvar_changed", _on_replicated):
		source.connect(&"replicated_cvar_changed", _on_replicated)
	return true


## Sets what the cvar [param cvar_name] holds; false for a name or value that is not one, which changes nothing.
func set_cvar(cvar_name: String, value: String) -> bool:
	var text := value.strip_edges().to_lower()
	for key: String in VARS:
		if VARS[key][0] != cvar_name:
			continue
		if key == "time_of_day":
			if is_nan(hour_of(text)):
				return false
		elif not text.is_valid_float() or not is_finite(text.to_float()):
			return false
		elif key == "cycle_sec":
			text = str(maxf(text.to_float(), 0.0))
		else:
			text = str(clampf(text.to_float(), LIGHT_MIN, LIGHT_MAX))
		if text != String(get(key)):
			set(key, text)
			apply()
			changed.emit()
		return true
	return false


func _on_replicated(cvar_name: String, value: String) -> void:
	var _set := set_cvar(cvar_name, value)
