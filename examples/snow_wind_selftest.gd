extends Node

## Random weather, the snow that lies on a map and the sound of the wind, with no renderer (the demo shows the look).
## The two bakes must agree in script and in GameSpice Sim's library; without it both are the script, and the lines say so.
## [codeblock] godot --headless --path . res://examples/snow_wind_selftest.tscn [/codeblock]

const SECTIONS := 5
const CHECKS := 37

var _passed := 0
var _failed := 0
var _section_count := 0
var _quiet := false
var _quiet_failures := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run()


func _run() -> void:
	_test_random()
	_test_snow_bake()
	await _test_snow_cover()
	_test_wind_sound()
	_test_armed()
	_line("")
	_line("%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _passed + _failed != CHECKS:
		_line("ERROR: %d of %d sections and %d of %d checks ran." % [_section_count, SECTIONS, _passed + _failed, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _test_random() -> void:
	_section("Random weather: the same roll everywhere, and always a document")
	var broken := 0
	var picked := {}
	for i in 400:
		var kind := GSWeatherRandom.resolve(i, &"random")
		picked[kind] = int(picked.get(kind, 0)) + 1
		for power: float in [0.0, 0.5, 1.0, 40.0]:
			if not GSWeatherDoc.parse(GSWeatherRandom.roll(i, &"random", power)).ok:
				broken += 1
	_check(broken == 0, "400 seeds at four intensities all parse (%d refused)" % broken)
	_check(picked.size() == GSWeatherRandom.KINDS.size(), "random picks every kind")
	_check(picked.values().max() == picked[&"clear"], "and clear most often")
	var a := GSWeatherRandom.roll(42, &"storm", 1.0)
	_check(a == GSWeatherRandom.roll(42, &"storm", 1.0), "one seed is one storm")
	_check(a != GSWeatherRandom.roll(43, &"storm", 1.0), "another seed is another")
	_check(a.has("thunder") and a["precipitation"]["kind"] == "rain", "a storm is rain and thunder")
	_check(not GSWeatherRandom.roll(42, &"clear").has("precipitation"), "clear has nothing falling")
	_check(GSWeatherRandom.roll(42, &"nonsense") == GSWeatherRandom.roll(42, &"clear"), "an unknown kind is clear")
	var speed := GSWeatherRandom.speed_of(a)
	_check(speed >= 11.0 and speed <= 18.0, "a storm blows hard (%.1f m/s)" % speed)
	var heavy := GSWeatherRandom.roll(42, &"storm", 1.5)
	_check(is_equal_approx(GSWeatherRandom.speed_of(heavy), speed * 1.5), "intensity scales the wind")
	var set_wind := GSWeatherRandom.with_wind(a, 5.0, 90.0, 0.25)
	var v: Array = set_wind["wind"]["vector"]
	_check(Vector3(v[0], v[1], v[2]).is_equal_approx(Vector3(5, 0, 0)) and set_wind["wind"]["gust"] == 0.25, "an operator's wind replaces the roll's: 90 degrees is east")
	_check(is_equal_approx(GSWeatherRandom.speed_of(GSWeatherRandom.with_wind(a)), speed), "and -1 keeps it")
	_check(GSWeatherRandom.speed_of(a) == speed, "without touching the roll itself")
	_check(GSWeatherRandom.snow_rate(GSWeatherRandom.roll(1, &"snow")) > 0.0 and GSWeatherRandom.snow_rate(a) < 0.0, "snow builds up, rain washes it off")


## A 20 m floor with a 6 m roof three metres over its middle, a slope too steep for snow and a see-through pane.
func _snow_map() -> Node3D:
	var map := Node3D.new()
	_slab(map, Vector3(20, 1, 20), Vector3(0, -0.5, 0))
	_slab(map, Vector3(6, 0.2, 6), Vector3(0, 3.1, 0))
	var pane := _slab(map, Vector3(4, 0.2, 4), Vector3(-7, 5, -7))
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pane.material_override = glass
	return map


func _slab(under: Node3D, size: Vector3, at: Vector3) -> MeshInstance3D:
	var slab := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 19
	box.subdivide_depth = 19
	slab.mesh = box
	slab.position = at
	under.add_child(slab)
	return slab


func _test_snow_bake() -> void:
	_section("Snow lands on what faces the sky")
	var script := _bake_box(false)
	var tops := 0
	var covered := 0
	for i in script.chunk_count():
		for p: Vector3 in script.chunk_vertices(i):
			tops += 1
			if p.y < 1.0 and maxf(absf(p.x), absf(p.z)) < 1.9:
				covered += 1
	_check(tops > 0, "an open floor and a roof take snow (%d corners)" % tops)
	_check(covered == 0, "the floor under the roof takes none")
	var heights: PackedFloat32Array = script.heights()
	_check(is_equal_approx(heights[20 * 40 + 20], 3.0), "the field holds the roof over the middle")
	_check(is_equal_approx(heights[2 * 40 + 2], 0.0) and heights.size() == 1600, "and the floor at the corner")
	# Without GameSpice Sim both are the script, and the check proves only that a bake repeats.
	var other := _bake_box(true)
	var same: bool = other.heights() == heights and other.chunk_count() == script.chunk_count()
	for i in script.chunk_count():
		same = same and other.chunk_vertices(i) == script.chunk_vertices(i) and other.chunk_normals(i) == script.chunk_normals(i)
	_check(same, "the %s bake gives the same bits" % ("script" if other is GSSnowBake else "native"))


## The floor and roof of [method _snow_map], turned and mirrored in part, straight into a bake a few cells at a time.
func _bake_box(with_native: bool) -> RefCounted:
	GSSnowBake.native = with_native
	var bake := GSSnowBake.make()
	GSSnowBake.native = true
	bake.begin(-10.0, -10.0, 40, 40, 0.5, 0.5, 0.4, 8.0)
	var floor_box := BoxMesh.new()
	floor_box.size = Vector3(20, 0.0, 20)
	floor_box.subdivide_width = 19
	floor_box.subdivide_depth = 19
	var faces := floor_box.get_mesh_arrays()
	var corners: PackedVector3Array = faces[Mesh.ARRAY_VERTEX]
	var index: PackedInt32Array = faces[Mesh.ARRAY_INDEX]
	bake.push(corners, index, Transform3D.IDENTITY)
	bake.push(corners, index, Transform3D(Basis.from_scale(Vector3(-0.3, 1.0, 0.3)), Vector3(0, 3, 0)))
	bake.push(corners, index, Transform3D(Basis(Vector3(1, 2, 0.5).normalized(), 0.7).scaled(Vector3(0.2, 1, 0.2)), Vector3(7, 2, 6)))
	bake.finish()
	while not bake.step(37):
		pass
	return bake


func _test_snow_cover() -> void:
	_section("Snow cover: attaches to a map as it is, and leaves it as it was")
	var map := _snow_map()
	add_child(map)
	var before := map.get_child_count()
	var cover := GSSnowCover.new()
	cover.bake_headless = true
	cover.fill_seconds = 0.2
	add_child(cover)
	cover.attach(map)
	for i in 2000:
		if cover.is_ready_to_draw():
			break
		await get_tree().process_frame
	_check(cover.is_ready_to_draw(), "the map is read")
	_check(cover.piece_count() > 0, "and has snow to show (%d pieces)" % cover.piece_count())
	_check(cover.height_texture != null and cover.height_area.size.x >= 20.0, "the field covers the map")
	_check(cover.depth == 0.0 and not cover.is_processing(), "nothing lies and nothing runs until it snows")
	cover.set_rate(1.0)
	for i in 2000:
		if cover.depth >= 1.0:
			break
		await get_tree().process_frame
	_check(cover.depth == 1.0, "snow builds up to full")
	await get_tree().process_frame
	_check(not cover.is_processing(), "and then costs nothing")
	_check(map.get_child_count() == before and (map.get_child(0) as MeshInstance3D).material_override == null, "the map's nodes and materials are as they were")
	cover.clear()
	_check(cover.piece_count() == 0 and cover.depth == 0.0 and cover.height_texture == null and not cover.is_processing(), "clear takes it all away")
	cover.attach(map)
	map.free()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not cover.is_processing() and cover.piece_count() == 0, "a map freed while it is read stops the reading")
	cover.free()


func _test_wind_sound() -> void:
	_section("Wind sound: silent when calm, softly louder with speed, no seam")
	_check(GSWindSound.level(0.0) == 0.0 and GSWindSound.level(GSWindSound.CALM) == 0.0, "a light breeze is silent")
	var rising := true
	for i in range(4, 22):
		rising = rising and GSWindSound.level(i + 1.0) > GSWindSound.level(i) and GSWindSound.pitch(i + 1.0) > GSWindSound.pitch(i)
	_check(rising, "louder and higher with every metre a second")
	_check(GSWindSound.level(80.0) == GSWindSound.PEAK and GSWindSound.PEAK < 0.5, "and never above its peak, however hard it blows")
	var sound := GSWindSound.new()
	add_child(sound)
	sound.set_speed(20.0)
	_check(not sound.is_processing() and not sound.is_sounding(), "a headless host makes no sound and spends nothing")
	sound.free()
	var loop := _wind_loop(false)
	var rms := 0.0
	var peak := 0
	var step := 0
	@warning_ignore("integer_division")
	var count := loop.size() / 2
	for i in count:
		var v := loop.decode_s16(i * 2)
		rms += float(v * v)
		peak = maxi(peak, absi(v))
		step = maxi(step, absi(v - loop.decode_s16(((i + 1) % count) * 2)))
	rms = sqrt(rms / count) / 32767.0
	_check(absf(rms - GSWindLoop.RMS) < 0.002, "the loop is as loud as it says (%.3f)" % rms)
	_check(peak < 32767, "and never clips (peak %d)" % peak)
	var seam := absi(loop.decode_s16(0) - loop.decode_s16((count - 1) * 2))
	_check(seam <= step and step < 6000, "the seam steps no more than the wind itself (%d of %d)" % [seam, step])
	var other := _wind_loop(true)
	var worst := 0
	for i in count:
		worst = maxi(worst, absi(other.decode_s16(i * 2) - loop.decode_s16(i * 2)))
	_check(other.size() == loop.size() and worst <= 1, "the %s loop is the same (%d apart)" % ["native" if ClassDB.class_exists(GSWindLoop.NATIVE_CLASS) else "script", worst])


func _wind_loop(with_native: bool) -> PackedByteArray:
	GSWindLoop.native = with_native
	var bake := GSWindLoop.make()
	GSWindLoop.native = true
	bake.begin(22050.0, 44100, 11025, 0x51ed270b)
	while not bake.step(1777):
		pass
	return bake.pcm()


func _test_armed() -> void:
	_section("The suite is armed: a broken thing fails the checks that guard it")
	_quiet = true
	_check(GSWeatherRandom.roll(1, &"storm") == GSWeatherRandom.roll(2, &"storm"), "(deliberately wrong) two seeds, one storm")
	_check(GSWindSound.level(10.0) == 0.0, "(deliberately wrong) a fresh wind is silent")
	_quiet = false
	_check(_quiet_failures == 2, "the harness caught both deliberately wrong claims (%d)" % _quiet_failures)


func _section(title: String) -> void:
	_section_count += 1
	_line("")
	_line("%d. %s" % [_section_count, title])


func _check(cond: bool, label: String) -> void:
	if _quiet:
		if not cond:
			_quiet_failures += 1
		return
	if cond:
		_passed += 1
		_line("  ok    %s" % label)
	else:
		_failed += 1
		_line("  FAIL  %s" % label)


func _line(text: String) -> void:
	print(text)
