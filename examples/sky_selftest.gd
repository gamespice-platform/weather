## The overcast sky, the time of day and the level brightness on a world with a sun: what they
## change, and that clearing puts every value back. Needs GameSpice Sim; skipped without it.
extends Node3D

const FRAMES := 3

var _failed := 0
var _passed := 0
var _sun: DirectionalLight3D
var _env: Environment
var _sky_material: PanoramaSkyMaterial
var _surface: ShaderMaterial


func _ready() -> void:
	if not ClassDB.class_exists(&"GSSimSkyLight"):
		print("sky_selftest: skipped, no GameSpice Sim library")
		get_tree().quit(0)
		return
	_build()
	await _run()
	print("sky_selftest: %d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _build() -> void:
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.3
	_sun.light_color = Color(1.0, 0.95, 0.85)
	_sun.shadow_enabled = true
	_sun.rotation = Vector3(-0.9, 0.4, 0.0)
	add_child(_sun)
	_sky_material = PanoramaSkyMaterial.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_SKY
	_env.sky = Sky.new()
	_env.sky.sky_material = _sky_material
	_env.ambient_light_energy = 0.8
	_env.ambient_light_color = Color(0.6, 0.65, 0.7)
	_env.fog_light_color = Color(0.7, 0.75, 0.8)
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nuniform float gs_sky_flat = 0.0;\nuniform vec3 gs_sky_mul = vec3(1.0);\nuniform float gs_sky_lamps = 0.0;\n"
	_surface = ShaderMaterial.new()
	_surface.shader = shader
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.material_override = _surface
	add_child(mesh)


func _state() -> Array:
	var mul: Variant = _surface.get_shader_parameter("gs_sky_mul")
	var flat: Variant = _surface.get_shader_parameter("gs_sky_flat")
	return [_sun.light_energy, _sun.light_color, _sun.shadow_opacity, _sun.rotation, _env.sky.sky_material,
		_env.ambient_light_energy, _env.ambient_light_color, _env.background_energy_multiplier,
		_env.background_color, _env.fog_light_color,
		Vector3.ONE if mul == null else mul, 0.0 if flat == null else flat]


func _settle() -> void:
	for i in FRAMES:
		await get_tree().process_frame


func _run() -> void:
	var clear := _state()
	var w := GSWeather.new()
	w.config = GSWeatherConfig.new()
	add_child(w)
	var rain := {"seed": 1, "precipitation": {"kind": "rain", "density": 1.5,
		"volumes": [{"min": [-20, 0, -20], "max": [20, 20, 20]}]}}

	_check(w.apply(rain).ok, "rain applies")
	await _settle()
	_check(_sun.light_energy < 1.3 * 0.2, "rain leaves a faint sun (%.2f)" % _sun.light_energy)
	_check(_sun.shadow_opacity < 0.2, "and faint sun shadows (%.2f)" % _sun.shadow_opacity)
	_check(_env.sky.sky_material != _sky_material, "and an overcast sky in place of the map's")
	_check(float(_state()[11]) > 0.5, "and flat baked light")

	w.clear()
	# The cloud thins over some seconds, then the map's own values are back.
	await get_tree().create_timer(3.5).timeout
	_check(_state() == clear, "clear weather puts every value back: %s" % [_differences(clear)])

	w.set_time_of_day(0.0)
	await _settle()
	var night: Vector3 = _state()[10]
	_check(night.length() < Vector3.ONE.length() * 0.6, "night darkens the baked light (%s)" % night)
	_check(night.length() > 0.2, "but never to black")
	w.set_time_of_day(-1.0, 0.0, 1.0)
	await get_tree().create_timer(3.5).timeout
	_check(_state() == clear, "the map's own time puts every value back: %s" % [_differences(clear)])


func _differences(clear: Array) -> String:
	var now := _state()
	var out := ""
	for i in clear.size():
		if now[i] != clear[i]:
			out += "#%d %s != %s; " % [i, now[i], clear[i]]
	return out


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("  ok   " + label)
	else:
		_failed += 1
		print("  FAIL " + label)
