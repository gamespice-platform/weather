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

## The look of what lies on the triangles. Set before attach(); a game may lay something else by the same pick (puddles:
## gs_puddle_cover.gdshader, with [member depth] as how much water there is).
var cover_shader: Shader = SHADER

enum _Phase { IDLE, WALK, READ, CHOOSE, GRAIN, HEIGHTS, MATERIAL, BUILD }


## True while the Rust step writes [member depth]: it does the showing and the waking itself.
var _stepping := false
## The Rust frame step, the only one there is; null only where GameSpice Sim is not in the build, and then nothing here moves.
var _native: Object = ClassDB.instantiate(&"GSSimSnowCover") if ClassDB.class_exists(&"GSSimSnowCover") else null
## Seconds from bare to fully covered at rate 1.
@export var fill_seconds: float = 180.0
## Milliseconds a frame the reading of a map may take.
@export var bake_ms: float = 2.0
## Cells along the longer side of the height field, at most.
@export var resolution: int = 1024
## Shaders whose surfaces take snow though their code reads as see-through or unshaded: a map whose light is baked.
@export var snow_shaders: Array[Shader] = []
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
var _holder: Node3D = null
var _material: ShaderMaterial = null
var _drawn_depth := -1.0
var _ready_to_draw := false


var _ticker: Node = null


func _ready() -> void:
	if _native != null:
		_ticker = _native.attach_ticker(self)
	_wake()


## Starts reading the map under [param map_root], in place of any before it. The depth and the rate stay.
# hot-script: rules runs when weather starts or a map is attached. Per-tick work here: WRITE IT IN RUST.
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


# hot-script: rules runs on an event: attach, clear or air change. Per-tick work here: WRITE IT IN RUST.
func _wake() -> void:
	if _ticker != null:
		_ticker.set_process(is_inside_tree() and (_phase != _Phase.IDLE or _is_changing()))
	else:
		set_process(is_inside_tree() and (_phase != _Phase.IDLE or _is_changing()))


# hot-script: rules runs on an event: attach, clear or air change. Per-tick work here: WRITE IT IN RUST.
func _is_changing() -> bool:
	return (_rate > 0.0 and depth < 1.0) or (_rate < 0.0 and depth > 0.0)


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
