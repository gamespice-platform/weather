class_name GSWindSound
extends Node

## The sound of the wind from its speed alone: silent in a light breeze, then a soft rush that stays under a game's own sounds.
## [method set_speed] takes the wind at the listener, gusts included. Two copies of one noise loop at different pitches hide
## the repeat; nothing is made until the wind is strong enough to hear, or on a headless host.

## Metres a second below which the wind makes no sound, and at which it is as loud as it gets.
const CALM := 3.0
const FULL := 22.0
## The loudest the bed plays, a linear gain over a loop that is itself quiet (0.12 root mean square).
const PEAK := 0.42


## The Rust frame step, the only one there is; null only where GameSpice Sim is not in the build, and then nothing here moves.
var _native: Object = ClassDB.instantiate(&"GSSimWindSound") if ClassDB.class_exists(&"GSSimWindSound") else null
## 0 is off, 1 as designed.
@export var volume: float = 1.0:
	set(value):
		volume = maxf(value, 0.0) if is_finite(value) else 1.0
		_wake()
## The bus to play on; one that does not exist plays on Master.
@export var bus: StringName = &"Master":
	set(value):
		bus = value
		_route()
## Seconds the sound takes to follow a change of the wind.
@export var follow: float = 1.2

var _speed := 0.0
var _heard := 0.0
var _bake: RefCounted = null
var _low: AudioStreamPlayer = null
var _high: AudioStreamPlayer = null


var _ticker: Node = null


func _ready() -> void:
	if _native != null:
		_ticker = _native.attach_ticker(self)
	_wake()


## The wind at the listener, metres a second.
func set_speed(metres_per_second: float) -> void:
	var next := maxf(metres_per_second, 0.0) if is_finite(metres_per_second) else 0.0
	if next == _speed:
		return
	_speed = next
	if not (_ticker.is_processing() if _ticker != null else is_processing()):
		_wake()


## The linear gain of a wind of [param speed] at volume 1: 0 up to [constant CALM], [constant PEAK] from [constant FULL] on.
# hot-script: rules read for tests and the status report. Per-tick work here: WRITE IT IN RUST.
static func level(speed: float) -> float:
	var t := clampf((speed - CALM) / (FULL - CALM), 0.0, 1.0)
	return PEAK * pow(t, 1.4)


## The playback speed of a wind of [param speed].
static func pitch(speed: float) -> float:
	return lerpf(0.78, 1.18, clampf((speed - CALM) / (FULL - CALM), 0.0, 1.0))


## The linear gain being played now, and whether anything is.
func loudness() -> float:
	return level(_heard) * volume


func is_sounding() -> bool:
	return _low != null and _low.playing


# hot-script: rules runs when weather starts or a map is attached. Per-tick work here: WRITE IT IN RUST.
func _wake() -> void:
	if _ticker != null:
		_ticker.set_process(is_inside_tree() and DisplayServer.get_name() != "headless" and (_speed > CALM or _heard > 0.0))
	else:
		set_process(is_inside_tree() and DisplayServer.get_name() != "headless" and (_speed > CALM or _heard > 0.0))


func _route() -> void:
	if _low == null:
		return
	var to := bus if AudioServer.get_bus_index(bus) >= 0 else &"Master"
	_low.bus = to
	_high.bus = to
