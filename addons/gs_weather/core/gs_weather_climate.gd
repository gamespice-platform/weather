class_name GSWeatherClimate
extends RefCounted

## What climate a map is in, and what weather that climate has: the &"map" choice of a weather setting.
## [method detect] reads what a converted map already says, so no map needs converting again. A map's `environment.climate` wins over every guess.
## gs-map-convert's `gsbsp/climate.py` writes that key at conversion with the same rules; change both together.

const TEMPERATE := &"temperate"
const RAINY := &"rainy"
const SNOWY := &"snowy"
const ARID := &"arid"
const TROPICAL := &"tropical"
const COASTAL := &"coastal"
const INDOOR := &"indoor"

const CLIMATES: Array[StringName] = [TEMPERATE, RAINY, SNOWY, ARID, TROPICAL, COASTAL, INDOOR]

## How often each climate has each of [constant GSWeatherRandom.KINDS]: clear, rain, storm, snow, blizzard, fog.
const WEIGHTS := {
	TEMPERATE: [5.0, 2.0, 1.0, 0.5, 0.25, 1.0],
	RAINY: [1.5, 5.0, 3.0, 0.0, 0.0, 1.5],
	SNOWY: [2.0, 0.0, 0.0, 5.0, 2.0, 1.0],
	ARID: [9.0, 0.25, 0.25, 0.0, 0.0, 0.25],
	TROPICAL: [3.0, 4.0, 3.0, 0.0, 0.0, 1.0],
	COASTAL: [4.0, 2.5, 1.5, 0.0, 0.0, 3.0],
	INDOOR: [1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
}

## Words looked for in the sky's name, the map's name and prop models: [text, climate, points]. A text starting "^" must start a word.
const SKY_WORDS: Array = [
	["snow", SNOWY, 3], ["glacier", SNOWY, 3], ["alpine", SNOWY, 3], ["winter", SNOWY, 3], ["arctic", SNOWY, 3], ["borealis", SNOWY, 3],
	["dust", ARID, 3], ["desert", ARID, 3], ["badlands", ARID, 3], ["goldrush", ARID, 2], ["wasteland", ARID, 1],
	["jungle", TROPICAL, 3], ["^rain", RAINY, 3], ["^storm", RAINY, 3],
	["tides", COASTAL, 2], ["ocean", COASTAL, 2], ["island", COASTAL, 2], ["coast", COASTAL, 2], ["strand", COASTAL, 2], ["beach", COASTAL, 2],
]
const NAME_WORDS: Array = [
	["snow", SNOWY, 3], ["winter", SNOWY, 3], ["^ice", SNOWY, 3], ["frost", SNOWY, 3], ["arctic", SNOWY, 3], ["alpine", SNOWY, 3], ["glacier", SNOWY, 3], ["boreas", SNOWY, 3],
	["^dust", ARID, 2], ["desert", ARID, 3], ["sahara", ARID, 3], ["^mesa", ARID, 2],
	["jungle", TROPICAL, 3], ["tropic", TROPICAL, 3], ["aztec", TROPICAL, 2], ["jurassic", TROPICAL, 2],
	["beach", COASTAL, 2], ["island", COASTAL, 2], ["coast", COASTAL, 2], ["harbor", COASTAL, 2], ["harbour", COASTAL, 2], ["docks", COASTAL, 2], ["ocean", COASTAL, 2], ["resort", COASTAL, 2],
	["^rain", RAINY, 3], ["^storm", RAINY, 3],
	["indoor", INDOOR, 3], ["underground", INDOOR, 3], ["bunker", INDOOR, 2], ["bedroom", INDOOR, 3], ["garage", INDOOR, 2],
]
## A prop is one point, never enough alone: a cactus in a pot stands in a bank lobby as well as in a desert.
const PROP_WORDS: Array = [["palm", TROPICAL, 1], ["cactus", ARID, 1], ["snow", SNOWY, 1], ["de_dust", ARID, 1]]
## Which climate wins a tie, strongest first.
const ORDER: Array[StringName] = [SNOWY, ARID, TROPICAL, RAINY, COASTAL, INDOOR]
## The points a climate needs before a map stops being temperate.
const NEEDED := 2


## The weights of [param climate] over [constant GSWeatherRandom.KINDS]; an unknown one is temperate.
static func weights(climate: StringName) -> Array:
	return WEIGHTS.get(climate, WEIGHTS[TEMPERATE])


## The climate of a map. [param manifest] is its mesh manifest or map document, [param map_name] its id, [param world] its
## drawn world's document where it has one (that one carries the BSP's entities, sky and props). Any may be empty.
static func detect(manifest: Dictionary, map_name: String = "", world: Dictionary = {}) -> StringName:
	for doc: Dictionary in [manifest, world]:
		var declared := StringName(str(_dict(doc.get("environment")).get("climate", "")).to_lower())
		if CLIMATES.has(declared):
			return declared

	var fell := _precipitation(world if world.has("entities") else manifest)
	if fell != &"":
		return fell

	var lighting := _dict(manifest.get("lighting"))
	var environment := _dict(world.get("environment", manifest.get("environment")))
	var sky := str(lighting.get("sky_name", _dict(environment.get("sky")).get("name", ""))).to_lower()
	if sky.contains("space"):
		return INDOOR

	var points := {}
	_match_words(sky, SKY_WORDS, points)
	var names := map_name.to_lower()
	for key: String in ["id", "name"]:
		names += " " + str(manifest.get(key, "")).to_lower()
	_match_words(names, NAME_WORDS, points)
	_ground(manifest if _is_drawn(manifest) else world, points)
	_props(world if world.has("props") else manifest, points)
	_fog(lighting.get("fog", environment.get("fog")), points)

	var best := TEMPERATE
	var most := NEEDED - 1
	for climate: StringName in ORDER:
		var got: int = points.get(climate, 0)
		if got > most:
			most = got
			best = climate
	return best


## The kind [param weather_seed] picks under [param climate]: the same answer for the same two on every peer.
static func resolve(weather_seed: int, climate: StringName) -> StringName:
	return GSWeatherRandom.resolve(weather_seed, GSWeatherRandom.MAP, climate)


static func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _is_drawn(doc: Dictionary) -> bool:
	return doc.has("surfaces") or doc.has("boxes") or doc.has("terrain")


static func _add(points: Dictionary, climate: StringName, amount: int) -> void:
	points[climate] = int(points.get(climate, 0)) + amount


## Each climate gains the best of its matching words once, however many match.
static func _match_words(text: String, table: Array, points: Dictionary) -> void:
	var words := " " + text
	for mark: String in ["_", "-", "/", ".", "\\"]:
		words = words.replace(mark, " ")
	var found := {}
	for row: Array in table:
		var needle: String = row[0]
		if needle.begins_with("^"):
			needle = " " + needle.substr(1)
		# "de_dust" is one thing: a needle with a mark in it is read from the text as written.
		if words.contains(needle) or (needle.contains("_") and text.contains(needle)):
			found[row[1]] = maxi(int(found.get(row[1], 0)), int(row[2]))
	for climate: StringName in found:
		_add(points, climate, found[climate])


## What the map itself rains or snows (`func_precipitation`), or empty.
static func _precipitation(doc: Dictionary) -> StringName:
	var rain := 0
	var snow := 0
	var entities: Variant = doc.get("entities")
	if not entities is Array:
		return &""
	for entry: Variant in entities:
		var entity := _dict(entry)
		if str(entity.get("classname", "")) != "func_precipitation":
			continue
		var type := int(str(_dict(entity.get("keys", entity)).get("preciptype", "0")).to_float())
		if type == 1 or type == 3 or type == 7:
			snow += 1
		elif type == 0 or type == 4 or type == 6:
			rain += 1
	if rain == 0 and snow == 0:
		return &""
	return SNOWY if snow >= rain else RAINY


## How much of the map is snow, ice, sand or water, by its surfaces' or boxes' materials.
static func _ground(doc: Dictionary, points: Dictionary) -> void:
	var shares := {"snow": 0.0, "sand": 0.0, "water": 0.0}
	var total := 0.0
	var surfaces: Variant = doc.get("surfaces", doc.get("boxes"))
	if not surfaces is Array:
		return
	for entry: Variant in surfaces:
		var surface := _dict(entry)
		var weight := float(surface.get("index_count", 0.0))
		var size: Variant = surface.get("size")
		if size is Array and (size as Array).size() == 3:
			weight = float(size[0]) * float(size[2])
		total += weight
		var words := str(surface.get("material", surface.get("mat", ""))).to_lower()
		for mark: String in ["_", "-", "/", ".", "\\"]:
			words = words.replace(mark, " ")
		for word: String in words.split(" ", false):
			if word.begins_with("snow") or word == "ice":
				shares["snow"] += weight
				break
			if word.begins_with("sand") and not word.begins_with("sandst") and not word.begins_with("sandb"):
				shares["sand"] += weight
				break
			if word.begins_with("water"):
				shares["water"] += weight
				break
	if total <= 0.0:
		return
	var snow: float = shares["snow"] / total
	var sand: float = shares["sand"] / total
	if snow >= 0.15:
		_add(points, SNOWY, 4)
	elif snow >= 0.05:
		_add(points, SNOWY, 1)
	if sand >= 0.3:
		_add(points, ARID, 3)
	elif sand >= 0.1:
		_add(points, ARID, 1)
	if shares["water"] / total >= 0.15:
		_add(points, COASTAL, 1)


static func _props(doc: Dictionary, points: Dictionary) -> void:
	var props: Variant = doc.get("props")
	if not props is Array:
		return
	var models := ""
	var seen := {}
	for entry: Variant in props:
		var prop := _dict(entry)
		var model := str(prop.get("model", prop.get("id", ""))).to_lower()
		if not seen.has(model):
			seen[model] = true
			models += model + " "
	_match_words(models, PROP_WORDS, points)


## A warm, sandy fog is one point towards arid: enough only beside another sign.
static func _fog(fog: Variant, points: Dictionary) -> void:
	if fog is Array:
		fog = (fog as Array)[0] if not (fog as Array).is_empty() else {}
	var colour: Variant = _dict(fog).get("colour")
	if colour is Array and (colour as Array).size() >= 3 and float(colour[0]) - float(colour[2]) > 0.15:
		_add(points, ARID, 1)
