class_name GSWindSound
extends Node

## The sound of the wind from its speed alone: silent in a light breeze, then a soft rush that stays under a game's own sounds.
## [method set_speed] takes the wind at the listener, gusts included. Two copies of one [GSWindLoop] at different pitches hide
## the repeat; nothing is made until the wind is strong enough to hear, or on a headless host.

## Metres a second below which the wind makes no sound, and at which it is as loud as it gets.
const CALM := 3.0
const FULL := 22.0
## The loudest the bed plays, a linear gain over a loop that is itself quiet ([constant GSWindLoop.RMS]).
const PEAK := 0.42

const RATE := 22050
const SECONDS := 8
const FADE_SECONDS := 1
## Samples a frame in script (about a millisecond) and in Rust.
const SLICE_SCRIPT := 900
const SLICE_NATIVE := 24000
const SILENT := 0.0005

## Off: nodes made from here on run the script frames (parity checks).
static var native := true
## The Rust frame step; null on a subclass (its overrides run), without the native library, or with [member native] off.
var _native: Object = _make_native()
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
var _slice := SLICE_SCRIPT
var _low: AudioStreamPlayer = null
var _high: AudioStreamPlayer = null


func _ready() -> void:
	_wake()


## The wind at the listener, metres a second.
func set_speed(metres_per_second: float) -> void:
	var next := maxf(metres_per_second, 0.0) if is_finite(metres_per_second) else 0.0
	if next == _speed:
		return
	_speed = next
	if not is_processing():
		_wake()


## The linear gain of a wind of [param speed] at volume 1: 0 up to [constant CALM], [constant PEAK] from [constant FULL] on.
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


func _wake() -> void:
	set_process(is_inside_tree() and DisplayServer.get_name() != "headless" and (_speed > CALM or _heard > 0.0))


# native-twin: GSSimWindSound.step
func _process(delta: float) -> void:
	if _native != null:
		_native.call("step", self, delta)  # perf-lint: allow dynamic_call one call a frame into Rust
		return
	_heard += (_speed - _heard) * (1.0 - exp(-delta / maxf(follow, 0.01)))
	if absf(_heard - _speed) < 0.01:
		_heard = _speed
	if _low == null:
		if _bake == null and loudness() <= SILENT:
			_rest()
			return
		_make_slice()
		return
	_play()


## Settled: nothing changes until the next [method set_speed].
func _rest() -> void:
	if _heard == _speed:
		set_process(false)


func _play() -> void:
	var gain := loudness()
	if gain <= SILENT:
		if _low.playing:
			_low.stop()
			_high.stop()
		_rest()
		return
	var rise := level(_heard) / PEAK
	var tone := pitch(_heard)
	_low.volume_db = linear_to_db(gain)
	_low.pitch_scale = tone * 0.74
	# The thinner copy only joins in a real wind.
	_high.volume_db = linear_to_db(maxf(gain * rise * 0.7, 0.00001))
	_high.pitch_scale = tone * 1.13
	if not _low.playing:
		_low.play()
		_high.play(float(SECONDS) * 0.41)
	_rest()


func _make_slice() -> void:
	if _bake == null:
		_start_bake()
	if _bake.step(_slice):
		_build_players()


func _start_bake() -> void:
	_bake = GSWindLoop.make()
	_slice = SLICE_SCRIPT if _bake is GSWindLoop else SLICE_NATIVE
	_bake.begin(float(RATE), RATE * SECONDS, RATE * FADE_SECONDS, 0x51ed270b)


func _build_players() -> void:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = _bake.pcm()
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = RATE * SECONDS
	_bake = null
	_low = _build_player(stream)
	_high = _build_player(stream)
	_route()


func _build_player(stream: AudioStreamWAV) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = stream
	add_child(player)
	return player


func _route() -> void:
	if _low == null:
		return
	var to := bus if AudioServer.get_bus_index(bus) >= 0 else &"Master"
	_low.bus = to
	_high.bus = to


## Only the stock script gets one: a subclass may have its own idea of a frame.
func _make_native() -> Object:
	if native and GSWindLoop.native and get_script() == GSWindSound and ClassDB.class_exists(&"GSSimWindSound"):
		return ClassDB.instantiate(&"GSSimWindSound")
	return null
