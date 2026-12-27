class_name GSSnowCover
extends Node3D

## Snow that builds up on a map's up-facing surfaces under the open sky, never indoors; the map needs nothing made for it.
## It is geometry of its own over the map's untouched materials, read once over several frames; then the graphics card does the work.
## Skipped: anything that moves, see-through or unshaded surfaces, and the group or meta [constant SKIP]. Use: docs/design.md.

## The map has been read and the snow can be seen; [method is_ready_to_draw] answers true from here on.
signal baked

## A node with this group or meta takes no snow, nor does anything under it.
const SKIP := &"gs_snow_skip"
const SHADER := preload("gs_snow_cover.gdshader")
## How far under what covers it a surface may be and still count as open, metres.
const CLEARANCE := 0.4
## The least y of a surface's normal that holds snow.
const UP_MIN := 0.5
const CHUNK := 32.0
const FINEST_CELL := 0.25
## A mesh narrower than this, metres, takes no snow.
const SMALLEST := 0.35
## Cells a call between two looks at the clock.
const SLICE_SCRIPT := 1500
const SLICE_NATIVE := 60000
const NOISE_SIZE := 64

enum _Phase { IDLE, WALK, READ, CHOOSE, GRAIN, HEIGHTS, MATERIAL, BUILD }

## Off: nodes made from here on run the script frames (parity checks).
static var native := true
## True while the Rust step writes [member depth]: it does the showing and the waking itself.
var _stepping := false
## The Rust frame step; null on a subclass (its overrides run), without the native library, or with [member native] off.
var _native: Object = _make_native()
## Seconds from bare to fully covered at rate 1.
@export var fill_seconds: float = 180.0
## Milliseconds a frame the reading of a map may take.
@export var bake_ms: float = 2.0
## Cells along the longer side of the height field, at most.
@export var resolution: int = 1024
## Reads the map on a headless host too, where nothing can be drawn.
@export var bake_headless: bool = false

## How much snow lies, 0 bare to 1 covered.
var depth: float = 0.0:
	set(value):
		depth = clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
		if _stepping:
			return
		_show_depth()
		_wake()
## The highest thing at every spot of the map, metres (one 32 bit float a cell), once baked.
var height_texture: ImageTexture = null
## The map's area [member height_texture] covers, on x and z, and a cell's width.
var height_area := Rect2()
var height_cell := 0.0

static var _grain: ImageTexture = null

var _rate := 0.0
var _root: Node3D = null
var _phase := _Phase.IDLE
var _stack: Array[Node] = []
var _nodes: Array[GeometryInstance3D] = []
var _box := AABB()
var _node_at := 0
var _surface_at := 0
var _chunk_at := 0
var _bake: RefCounted = null
var _slice := SLICE_SCRIPT
var _holder: Node3D = null
var _material: ShaderMaterial = null
var _drawn_depth := -1.0
var _arrays := []
var _ready_to_draw := false


func _ready() -> void:
	_wake()


## Starts reading the map under [param map_root], in place of any before it. The depth and the rate stay.
func attach(map_root: Node3D) -> void:
	_drop()
	if map_root == null or (DisplayServer.get_name() == "headless" and not bake_headless):
		return
	_root = map_root
	_stack.append(map_root)
	_phase = _Phase.WALK
	_wake()


## How fast snow builds: 1 covers the map in [member fill_seconds], 2 in half that, below 0 it melts, 0 holds.
func set_rate(rate: float) -> void:
	_rate = rate if is_finite(rate) else 0.0
	_wake()


func rate() -> float:
	return _rate


## Takes all the snow away and lets the map go.
func clear() -> void:
	_drop()
	_rate = 0.0
	depth = 0.0


## True once the map has been read; the snow of [member depth] is then drawn.
func is_ready_to_draw() -> bool:
	return _ready_to_draw


## The pieces of snow in the scene, at any depth.
func piece_count() -> int:
	return _holder.get_child_count() if _holder != null else 0


func _drop() -> void:
	_phase = _Phase.IDLE
	_root = null
	_stack.clear()
	_nodes.clear()
	_box = AABB()
	_bake = null
	_node_at = 0
	_surface_at = 0
	_chunk_at = 0
	if _holder != null:
		_holder.queue_free()
		_holder = null
	_material = null
	height_texture = null
	height_area = Rect2()
	_drawn_depth = -1.0
	_ready_to_draw = false


func _wake() -> void:
	set_process(is_inside_tree() and (_phase != _Phase.IDLE or _is_changing()))


func _is_changing() -> bool:
	return (_rate > 0.0 and depth < 1.0) or (_rate < 0.0 and depth > 0.0)


# native-twin: GSSimSnowCover.step
func _process(delta: float) -> void:
	if _native != null:
		_native.call("step", self, delta, SHADER)  # perf-lint: allow dynamic_call one call a frame into Rust
		return
	if _is_changing():
		depth += _rate * delta / maxf(fill_seconds, 0.001)
	if _phase == _Phase.IDLE:
		return
	if not is_instance_valid(_root):
		_drop()
	elif _root.is_inside_tree():
		_bake_slice(Time.get_ticks_usec() + int(bake_ms * 1000.0))
	_wake()


func _bake_slice(until: int) -> void:
	match _phase:
		_Phase.WALK:
			_walk(until)
		_Phase.READ:
			if _work(until):
				_read_next()
		_Phase.CHOOSE:
			if _work(until):
				_phase = _Phase.GRAIN
		_Phase.GRAIN:
			_make_grain()
			_phase = _Phase.HEIGHTS
		_Phase.HEIGHTS:
			_build_heights()
			_phase = _Phase.MATERIAL
		_Phase.MATERIAL:
			_build_material()
			_phase = _Phase.BUILD
		_Phase.BUILD:
			_build_next()


## Runs the bake until the time is up; true when it has nothing left to do.
func _work(until: int) -> bool:
	while not _bake.step(_slice):
		if Time.get_ticks_usec() >= until:
			return false
	return true


func _walk(until: int) -> void:
	while not _stack.is_empty():
		var node: Node = _stack.pop_back()
		if is_instance_valid(node) and not _is_passed_over(node):
			_take(node as GeometryInstance3D)
			_stack.append_array(node.get_children())
		if Time.get_ticks_usec() >= until:
			return
	if _nodes.is_empty():
		_phase = _Phase.IDLE
		_finish_bake()
		return
	_start_bake()


## True for a branch that takes no snow: it moves, is hidden for good, is a sky, or says so itself.
func _is_passed_over(node: Node) -> bool:
	if node == self or node.is_in_group(SKIP) or node.has_meta(SKIP) or node.has_meta(&"mover"):
		return true
	if node is RigidBody3D or node is CharacterBody3D or node is AnimatableBody3D or node is Skeleton3D:
		return true
	var solid := node as Node3D
	if solid == null:
		return false
	return String(solid.name).to_lower().begins_with("sky") or not (solid.visible or _is_culled(solid))


## Hidden only because the camera cannot see it now: GameSpice Map marks what its visibility switches on and off.
func _is_culled(node: Node3D) -> bool:
	var parent := node.get_parent()
	return node.has_meta(&"vis_clusters") or node.has_meta(&"vis_cast") or node.has_meta(&"shadow_cell") \
		or (parent != null and parent.has_meta(&"vis_clusters"))


func _take(shape: GeometryInstance3D) -> void:
	var mesh := _mesh_of(shape)
	if mesh == null or mesh.get_surface_count() == 0:
		return
	var cast: int = shape.get_meta(&"vis_cast", shape.cast_shadow)
	var skinned := shape as MeshInstance3D
	if cast == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or (skinned != null and skinned.skin != null):
		return
	var box := shape.global_transform * shape.get_aabb()
	if maxf(box.size.x, box.size.z) < SMALLEST or not box.is_finite():
		return
	_box = box if _nodes.is_empty() else _box.merge(box)
	_nodes.append(shape)


func _mesh_of(shape: GeometryInstance3D) -> Mesh:
	var single := shape as MeshInstance3D
	if single != null:
		return single.mesh
	var many := shape as MultiMeshInstance3D
	return many.multimesh.mesh if many != null and many.multimesh != null else null


func _start_bake() -> void:
	var long := maxf(_box.size.x, _box.size.z)
	height_cell = maxf(FINEST_CELL, long / float(maxi(resolution, 16)))
	var nx := ceili(_box.size.x / height_cell) + 1
	var nz := ceili(_box.size.z / height_cell) + 1
	height_area = Rect2(_box.position.x, _box.position.z, nx * height_cell, nz * height_cell)
	_bake = GSSnowBake.make()
	_slice = SLICE_SCRIPT if _bake is GSSnowBake else SLICE_NATIVE
	_bake.begin(_box.position.x, _box.position.z, nx, nz, height_cell, UP_MIN, CLEARANCE, CHUNK)
	_phase = _Phase.READ


## Hands the bake the next surface that can hold snow, or moves on when there is none.
func _read_next() -> void:
	while _node_at < _nodes.size():
		var shape := _nodes[_node_at] if is_instance_valid(_nodes[_node_at]) else null
		var mesh := _mesh_of(shape) if shape != null and shape.is_inside_tree() else null
		if mesh == null or _surface_at >= mesh.get_surface_count():
			_node_at += 1
			_surface_at = 0
			continue
		var surface := _surface_at
		_surface_at += 1
		if _holds_snow(shape, mesh, surface):
			_push(shape, mesh, surface)
			return
	_nodes.clear()
	_bake.finish()
	_phase = _Phase.CHOOSE


func _push(shape: GeometryInstance3D, mesh: Mesh, surface: int) -> void:
	var arrays := mesh.surface_get_arrays(surface)
	if arrays.size() <= Mesh.ARRAY_INDEX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices := PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
		indices = arrays[Mesh.ARRAY_INDEX]
	var many := shape as MultiMeshInstance3D
	if many == null:
		_bake.push(vertices, indices, shape.global_transform)
		return
	var form := many.global_transform
	var shown := many.multimesh.visible_instance_count
	for i in (many.multimesh.instance_count if shown < 0 else shown):
		_bake.push(vertices, indices, form * many.multimesh.get_instance_transform(i))


func _holds_snow(shape: GeometryInstance3D, mesh: Mesh, surface: int) -> bool:
	var array_mesh := mesh as ArrayMesh
	if array_mesh != null and array_mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
		return false
	var material := shape.material_override
	var single := shape as MeshInstance3D
	if material == null and single != null:
		material = single.get_surface_override_material(surface)
	if material == null:
		material = mesh.surface_get_material(surface)
	var base := material as BaseMaterial3D
	if base != null:
		return base.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
			and base.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED
	var custom := material as ShaderMaterial
	if custom == null or custom.shader == null:
		return true
	var code := custom.shader.code
	return not (code.contains("ALPHA") or code.contains("hint_screen_texture") or code.contains("unshaded") or code.contains("shader_type sky"))


func _build_heights() -> void:
	var heights: PackedFloat32Array = _bake.heights()
	var nx := roundi(height_area.size.x / height_cell)
	@warning_ignore("integer_division")
	var nz := heights.size() / nx
	height_texture = ImageTexture.create_from_image(
		Image.create_from_data(nx, nz, false, Image.FORMAT_RF, heights.to_byte_array()))


func _build_material() -> void:
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.render_priority = -20
	_material.set_shader_parameter(&"heights", height_texture)
	_material.set_shader_parameter(&"grain", _make_grain())
	_material.set_shader_parameter(&"corner", height_area.position)
	_material.set_shader_parameter(&"cell", height_cell)
	_material.set_shader_parameter(&"clearance", CLEARANCE)
	_material.set_shader_parameter(&"up_min", UP_MIN)
	_holder = Node3D.new()
	_holder.name = "Snow"
	_holder.top_level = true
	_holder.visible = false
	add_child(_holder)
	_holder.global_transform = Transform3D.IDENTITY


## One piece of snow a frame, past the empty ones.
func _build_next() -> void:
	while _chunk_at < _bake.chunk_count():
		var at := _chunk_at
		_chunk_at += 1
		var vertices: PackedVector3Array = _bake.chunk_vertices(at)
		if not vertices.is_empty():
			_build_piece(vertices, _bake.chunk_normals(at))
			return
	_bake = null
	_phase = _Phase.IDLE
	_finish_bake()


func _build_piece(vertices: PackedVector3Array, normals: PackedVector3Array) -> void:
	_arrays.resize(Mesh.ARRAY_MAX)
	_arrays[Mesh.ARRAY_VERTEX] = vertices
	_arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays)
	mesh.surface_set_material(0, _material)
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	piece.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_holder.add_child(piece)


func _finish_bake() -> void:
	_ready_to_draw = true
	_drawn_depth = -1.0
	_show_depth()
	baked.emit()


## Tells the graphics card the depth when it has changed enough to see.
func _show_depth() -> void:
	if not _ready_to_draw or _holder == null:
		return
	if absf(depth - _drawn_depth) < 0.004 and depth > 0.0 and depth < 1.0:
		return
	if depth == _drawn_depth:
		return
	_drawn_depth = depth
	_holder.visible = depth > 0.0
	_material.set_shader_parameter(&"depth", depth)


static func _make_grain() -> ImageTexture:
	if _grain != null:
		return _grain
	var bytes := PackedByteArray()
	bytes.resize(NOISE_SIZE * NOISE_SIZE)
	var state := 0x2f6e2b1
	for i in bytes.size():
		state = (state * 1664525 + 1013904223) & 0xffffffff
		bytes[i] = state >> 24
	var image := Image.create_from_data(NOISE_SIZE, NOISE_SIZE, false, Image.FORMAT_L8, bytes)
	image.generate_mipmaps()
	_grain = ImageTexture.create_from_image(image)
	return _grain


## Only the stock script gets one: a subclass may have its own idea of a frame.
func _make_native() -> Object:
	if native and GSSnowBake.native and get_script() == GSSnowCover and ClassDB.class_exists(&"GSSimSnowCover"):
		return ClassDB.instantiate(&"GSSimSnowCover")
	return null
