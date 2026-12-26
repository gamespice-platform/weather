class_name GSWindLoop
extends RefCounted

## A soft wind as a seamless 16 bit mono loop, made in [method step]s so a build with no worker threads never stalls for it.
## Filtered noise with the rumble cut and slow swells that repeat with the loop; the tail is cross-faded into the head.
## [method make] answers GameSpice Sim's twin when it is there; this script is the specification and the fallback.

const NATIVE_CLASS := &"GSSimWindLoop"
const NATIVE_API := 1
## The loop's loudness, root mean square of full scale: about -18 dB, so nothing it plays through can clip.
const RMS := 0.12

## Off: [method make] answers the script, for a side by side check.
static var native := true

var _count := 0
var _fade := 0
var _at := 0
var _phase := 0
var _noise := 1
var _dark := 0.0
var _deep := 0.0
var _rumble := 0.0
var _airy := 0.0
var _soft := 0.0
var _k_deep := 0.0
var _k_rumble := 0.0
var _k_airy := 0.0
var _power := 0.0
var _raw := PackedFloat32Array()
var _pcm := PackedByteArray()


## The native kernel where this build has it, else this script.
static func make() -> RefCounted:
	if native and ClassDB.class_exists(NATIVE_CLASS) \
			and ClassDB.class_get_integer_constant(NATIVE_CLASS, &"API") >= NATIVE_API:
		return ClassDB.instantiate(NATIVE_CLASS)
	return GSWindLoop.new()


## Starts a loop of [param count] samples at [param rate] a second, the last [param fade] of its noise folded into the head.
func begin(rate: float, count: int, fade: int, noise_seed: int) -> void:
	_count = maxi(count, 2)
	_fade = clampi(fade, 1, _count)
	_at = 0
	_phase = 0
	_noise = noise_seed & 0xffffffff
	_dark = 0.0
	_deep = 0.0
	_rumble = 0.0
	_airy = 0.0
	_soft = 0.0
	_k_deep = 1.0 - exp(-TAU * 260.0 / rate)
	_k_rumble = 1.0 - exp(-TAU * 55.0 / rate)
	_k_airy = 1.0 - exp(-TAU * 900.0 / rate)
	_power = 0.0
	_raw.resize(_count + _fade)
	_pcm.resize(_count * 2)


## Makes up to [param samples] more; true when the loop is done.
func step(samples: int) -> bool:
	var left := samples
	if _phase == 0:
		left = _blow(left)
	if _phase == 1:
		left = _fold(left)
	if _phase == 2:
		_encode(left)
	return _phase == 3


## The finished loop, 16 bit little endian.
func pcm() -> PackedByteArray:
	return _pcm


func _blow(samples: int) -> int:
	var end := mini(_at + samples, _raw.size())
	var spent := end - _at
	for i in range(_at, end):
		_noise = (_noise * 1664525 + 1013904223) & 0xffffffff
		var white := float(_noise) / 2147483648.0 - 1.0
		_dark += _k_deep * (white - _dark)
		_deep += _k_deep * (_dark - _deep)
		_rumble += _k_rumble * (_deep - _rumble)
		_airy += _k_airy * (white - _airy)
		_soft += _k_airy * (_airy - _soft)
		var turn := TAU * float(i % _count) / float(_count)
		var swell := 1.0 + 0.16 * sin(turn * 2.0) + 0.1 * sin(turn * 5.0 + 1.7)
		var bright := 0.16 + 0.07 * sin(turn * 3.0 + 0.6)
		_raw[i] = ((_deep - _rumble) + (_soft - _deep) * bright) * swell
	_at = end
	if _at >= _raw.size():
		_at = 0
		_phase = 1
	return samples - spent


## Folds the tail into the head at equal power and measures the loop.
func _fold(samples: int) -> int:
	var end := mini(_at + samples, _count)
	var spent := end - _at
	for i in range(_at, end):
		if i < _fade:
			var turn := TAU * 0.25 * float(i) / float(_fade)
			_raw[i] = _raw[_count + i] * cos(turn) + _raw[i] * sin(turn)
		_power += _raw[i] * _raw[i]
	_at = end
	if _at >= _count:
		_at = 0
		_phase = 2
	return samples - spent


func _encode(samples: int) -> void:
	var end := mini(_at + samples, _count)
	var gain := RMS / sqrt(maxf(_power / float(_count), 1e-18)) * 32767.0
	for i in range(_at, end):
		_pcm.encode_s16(i * 2, clampi(floori(_raw[i] * gain + 0.5), -32767, 32767))
	_at = end
	if _at >= _count:
		_phase = 3
		_raw = PackedFloat32Array()
