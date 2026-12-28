class_name GSWeatherRandom
extends RefCounted

## Weather rolled from a seed: [method roll] answers a whole [GSWeatherDoc] document, wind included.
## The same seed, kind and intensity give the same document on every peer, so a server sends three small values.
## Every number has its own indexed draw, so changing the intensity of a rolled storm never changes where its wind blows.

const RANDOM := &"random"
const CLEAR := &"clear"
const RAIN := &"rain"
const STORM := &"storm"
const SNOW := &"snow"
const BLIZZARD := &"blizzard"
const FOG := &"fog"
## The setting that asks for the weather of the map's climate ([GSWeatherClimate]).
const MAP := &"map"

## Every kind [method roll] makes, in the order [constant WEIGHTS] weighs them.
const KINDS: Array[StringName] = [CLEAR, RAIN, STORM, SNOW, BLIZZARD, FOG]
## How often &"random" picks each of [constant KINDS]; most matches are dry and clear.
const WEIGHTS: Array[float] = [12.0, 1.2, 0.5, 0.6, 0.15, 1.0]

## Metres a second, calmest and strongest, each kind rolls at intensity 1.
const WIND_SPEED := {
	CLEAR: Vector2(0.5, 4.0), RAIN: Vector2(3.0, 7.0), STORM: Vector2(11.0, 18.0),
	SNOW: Vector2(1.0, 5.0), BLIZZARD: Vector2(14.0, 24.0), FOG: Vector2(0.0, 1.5),
}
## Gust strength 0..1, least and most, each kind rolls at intensity 1.
const WIND_GUST := {
	CLEAR: Vector2(0.1, 0.3), RAIN: Vector2(0.2, 0.5), STORM: Vector2(0.5, 0.9),
	SNOW: Vector2(0.1, 0.4), BLIZZARD: Vector2(0.5, 1.0), FOG: Vector2(0.0, 0.2),
}

## The share of storms that are a hurricane: the heaviest rain, wind and the shortest sight. Rare.
const HURRICANE_SHARE := 0.15
const HURRICANE_WIND := Vector2(28.0, 36.0)

## The ceiling a document accepts for the precipitation's density.
const MAX_DENSITY := 4.0

enum _Draw { KIND, SEED, WIND_SPEED, WIND_DIR, WIND_GUST, WIND_PERIOD, DENSITY, FOG_END, FOG_TONE, STRIKES, REACH, HURRICANE }


## The weather of [param weather_seed]: a document [method GSWeatherDoc.parse] accepts. [param kind] is one of
## [constant KINDS], &"random" to let the seed pick, or &"map" to let it pick for [param climate]; an unknown kind is clear. [param intensity] 1 is the kind as
## designed, 0 leaves only its air, above 1 is heavier up to what a document can hold.
static func roll(weather_seed: int, kind: StringName = RANDOM, intensity: float = 1.0, climate: StringName = &"temperate") -> Dictionary:
	var s := GSRandomStream.new(weather_seed, &"gs_weather.random")
	var k := resolve(weather_seed, kind, climate)
	var power := maxf(intensity, 0.0) if is_finite(intensity) else 1.0
	var hurricane := k == STORM and s.unit_at(_Draw.HURRICANE) < HURRICANE_SHARE
	var speeds: Vector2 = HURRICANE_WIND if hurricane else WIND_SPEED[k]
	var gusts: Vector2 = WIND_GUST[k]
	var doc := {
		"seed": s.range_i_at(_Draw.SEED, 1, 0x7fffffff),
		"wind": {
			"vector": _vector(s.range_f_at(_Draw.WIND_SPEED, speeds.x, speeds.y) * power, s.range_f_at(_Draw.WIND_DIR, 0.0, 360.0)),
			"gust": clampf(s.range_f_at(_Draw.WIND_GUST, gusts.x, gusts.y) * power, 0.0, 1.0),
			"gust_period": s.range_f_at(_Draw.WIND_PERIOD, 6.0, 12.0),
		},
	}
	match k:
		RAIN:
			# Drizzle to a downpour: the harder it falls, the less far anyone sees.
			_fall(doc, s, "rain", Vector2(0.4, 2.0), power)
			var heavy := s.unit_at(_Draw.DENSITY)
			_fog(doc, s, Color(0.42, 0.46, 0.52), Vector2(320.0, 420.0).lerp(Vector2(110.0, 150.0), heavy), lerpf(0.4, 0.8, heavy), power)
		STORM:
			_fall(doc, s, "rain", Vector2(4.0, 4.0) if hurricane else Vector2(2.4, 3.4), power)
			_fog(doc, s, Color(0.26, 0.29, 0.35), Vector2(32.0, 48.0) if hurricane else Vector2(70.0, 130.0), 0.97 if hurricane else 0.9, power)
			_thunder(doc, s, power)
		SNOW:
			_fall(doc, s, "snow", Vector2(0.8, 1.8), power)
			_fog(doc, s, Color(0.76, 0.8, 0.86), Vector2(160.0, 280.0), 0.6, power)
		BLIZZARD:
			_fall(doc, s, "snow", Vector2(3.0, 4.0), power)
			_fog(doc, s, Color(0.8, 0.83, 0.88), Vector2(38.0, 60.0), 0.95, power)
		FOG:
			_fog(doc, s, Color(0.64, 0.68, 0.72), Vector2(45.0, 90.0), 0.95, power)
	return doc


## The kind [method roll] makes for these arguments: what &"random" or &"map" picked, or clear for an unknown one.
## [param climate] is one of [constant GSWeatherClimate.CLIMATES] and counts only for &"map".
static func resolve(weather_seed: int, kind: StringName, climate: StringName = &"temperate") -> StringName:
	if kind != RANDOM and kind != MAP:
		return kind if KINDS.has(kind) else CLEAR
	var weighted: Array = GSWeatherClimate.weights(climate) if kind == MAP else WEIGHTS
	var total: float = weighted.reduce(func(sum: float, w: float) -> float: return sum + w, 0.0)
	var at := GSRandomStream.new(weather_seed, &"gs_weather.random").unit_at(_Draw.KIND) * total
	for i in KINDS.size():
		at -= float(weighted[i])
		if at < 0.0:
			return KINDS[i]
	return CLEAR


## [param doc] with an operator's wind over the rolled one, as a copy. A value below 0 keeps the roll's.
## [param direction] is where the air goes, in degrees clockwise from north (-Z) seen from above; [param gust] is 0..1.
static func with_wind(doc: Dictionary, speed: float = -1.0, direction: float = -1.0, gust: float = -1.0) -> Dictionary:
	var out := doc.duplicate(true)
	var wind: Dictionary = out.get("wind", {})
	var blow := _of(wind)
	wind["vector"] = _vector(
		speed if speed >= 0.0 else Vector2(blow.x, blow.z).length(),
		direction if direction >= 0.0 else direction_of(blow))
	if gust >= 0.0:
		wind["gust"] = minf(gust, 1.0)
	out["wind"] = wind
	return out


## The steady wind speed of a document, metres a second.
static func speed_of(doc: Dictionary) -> float:
	var blow := _of(doc.get("wind", {}))
	return Vector2(blow.x, blow.z).length()


## Where [param wind] goes, in the degrees [method with_wind] takes.
static func direction_of(wind: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(wind.x, -wind.z)), 360.0)


## What [method GSSnowCover.set_rate] should be under a document: its density while it snows, a slow melt otherwise.
static func snow_rate(doc: Dictionary) -> float:
	var fall: Dictionary = doc.get("precipitation", {})
	if String(fall.get("kind", "")) == "snow":
		return float(fall.get("density", 1.0))
	return -2.0 if fall.has("kind") else -0.5


static func _of(wind: Dictionary) -> Vector3:
	var v: Array = wind.get("vector", [0.0, 0.0, 0.0])
	return Vector3(float(v[0]), float(v[1]), float(v[2])) if v.size() == 3 else Vector3.ZERO


static func _vector(speed: float, direction: float) -> Array:
	var turn := deg_to_rad(direction)
	return [sin(turn) * speed, 0.0, -cos(turn) * speed]


static func _fall(doc: Dictionary, s: GSRandomStream, kind: String, density: Vector2, power: float) -> void:
	if power <= 0.0:
		return
	doc["precipitation"] = {
		"kind": kind,
		"density": minf(s.range_f_at(_Draw.DENSITY, density.x, density.y) * power, MAX_DENSITY),
		"colour": [0.96, 0.97, 1.0, 0.95] if kind == "snow" else [0.74, 0.82, 0.95, 0.55],
	}


## Fog up to [param reach] metres (nearest, farthest); more power brings it closer and thicker.
static func _fog(doc: Dictionary, s: GSRandomStream, tone: Color, reach: Vector2, thickest: float, power: float) -> void:
	if power <= 0.0:
		return
	var end := maxf(s.range_f_at(_Draw.FOG_END, reach.x, reach.y) / clampf(power, 0.25, 4.0), 12.0)
	var shade := s.range_f_at(_Draw.FOG_TONE, 0.94, 1.06)
	doc["fog"] = {
		"colour": [minf(tone.r * shade, 1.0), minf(tone.g * shade, 1.0), minf(tone.b * shade, 1.0)],
		"start": end * 0.04, "end": end, "max_density": thickest * minf(power, 1.0),
	}


static func _thunder(doc: Dictionary, s: GSRandomStream, power: float) -> void:
	if power <= 0.0:
		return
	doc["thunder"] = {
		"mean_interval": maxf(s.range_f_at(_Draw.STRIKES, 9.0, 18.0) / power, GSWeatherDoc.MIN_INTERVAL),
		"chance": 0.85, "centre": [0.0, 0.0, 0.0],
		"min_distance": 120.0, "max_distance": s.range_f_at(_Draw.REACH, 700.0, 1400.0), "height": 240.0,
		"flash": {"sky": 1.4, "ambient": 0.7, "duration": 0.45}, "bolt": true,
	}
