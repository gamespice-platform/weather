class_name GSSnowBake
extends RefCounted

## Where snow can lie on a map: a top-down height field, and the up-facing triangles the sky reaches, cut into chunks.
## begin, push (any number of times), finish, then [method step] until it answers true. [method make] answers GameSpice Sim's
## twin when it is there: scalar work is 64 bit and only stored values are 32 bit, so both give the same bits.

const NATIVE_CLASS := &"GSSimSnowBake"
const NATIVE_API := 1
## What an open column (nothing solid in it) holds in [method heights].
const OPEN := -100000.0

## Off: [method make] answers the script, for a side by side check.
static var native := true

var _ox := 0.0
var _oz := 0.0
var _nx := 0
var _nz := 0
var _cell := 1.0
var _up_min := 0.5
var _clear := 0.4
var _chunk := 32.0
var _wide := 1

var _vertices: Array[PackedVector3Array] = []
var _indices: Array[PackedInt32Array] = []
var _forms: Array[Transform3D] = []
var _heights := PackedFloat32Array()
## Up-facing triangles, nine floats each: the three corners in world space.
var _up := PackedFloat32Array()
var _chunks: Array[PackedVector3Array] = []
var _normals: Array[PackedVector3Array] = []

var _finished := false
var _surface := 0
var _tri := 0
## The row a triangle stopped at when the budget ran out, or -1 for a triangle not begun.
var _row := -1
var _culled := 0

# The triangle in hand: corners, slopes and rows. Members, so a triangle allocates nothing.
var _ax := 0.0
var _ay := 0.0
var _az := 0.0
var _bx := 0.0
var _by := 0.0
var _bz := 0.0
var _cx := 0.0
var _cy := 0.0
var _cz := 0.0
var _slope_x := 0.0
var _slope_z := 0.0
var _row_end := -1
var _lo := 0.0
var _hi := 0.0


## The native bake where this build has it, else this script.
static func make() -> RefCounted:
	if native and ClassDB.class_exists(NATIVE_CLASS) \
			and ClassDB.class_get_integer_constant(NATIVE_CLASS, &"API") >= NATIVE_API:
		return ClassDB.instantiate(NATIVE_CLASS)
	return GSSnowBake.new()


## Starts a bake over [param nx] by [param nz] cells of [param cell] metres from the corner ([param min_x], [param min_z]).
## A triangle counts as up-facing when its normal's y is [param up_min] or more, as open when it is no more than
## [param clearance] metres under what covers it, and goes to a chunk [param chunk] metres wide.
func begin(min_x: float, min_z: float, nx: int, nz: int, cell: float, up_min: float, clearance: float, chunk: float) -> void:
	_ox = min_x
	_oz = min_z
	_nx = maxi(nx, 1)
	_nz = maxi(nz, 1)
	_cell = cell
	_up_min = up_min
	_clear = clearance
	_chunk = chunk
	_vertices.clear()
	_indices.clear()
	_forms.clear()
	_up.clear()
	_heights.resize(_nx * _nz)
	_heights.fill(OPEN)
	_wide = int(float(_nx) * _cell / _chunk) + 1
	var deep := int(float(_nz) * _cell / _chunk) + 1
	_chunks.clear()
	_normals.clear()
	for i in _wide * deep:
		_chunks.append(PackedVector3Array())
		_normals.append(PackedVector3Array())
	_finished = false
	_surface = 0
	_tri = 0
	_row = -1
	_culled = 0


## Queues one surface: its triangles, by index or in threes when [param indices] is empty.
func push(vertices: PackedVector3Array, indices: PackedInt32Array, xform: Transform3D) -> void:
	_vertices.append(vertices)
	_indices.append(indices)
	_forms.append(xform)


## Nothing more will be pushed: the steps go on to choose the triangles the sky reaches.
func finish() -> void:
	_finished = true


## Does about [param budget] cells of work. True once everything pushed is in the field and, after [method finish],
## every triangle is in its chunk.
func step(budget: int) -> bool:
	var left := budget
	while _surface < _vertices.size():
		if left <= 0:
			return false
		left = _raster(left)
	if not _finished:
		return true
	@warning_ignore("integer_division")
	var ups := _up.size() / 9
	while _culled < ups:
		if left <= 0:
			return false
		left = _cull(left)
	return true


## The highest solid thing of every cell, row by row along z; [constant OPEN] where there is none.
func heights() -> PackedFloat32Array:
	return _heights


func chunk_count() -> int:
	return _chunks.size()


## A chunk's triangles, three corners each. Empty where no snow can lie.
func chunk_vertices(index: int) -> PackedVector3Array:
	return _chunks[index]


func chunk_normals(index: int) -> PackedVector3Array:
	return _normals[index]


## Puts triangles of the current surface into the field until the budget or the surface runs out.
func _raster(budget: int) -> int:
	var left := budget
	var verts := _vertices[_surface]
	var index := _indices[_surface]
	var form := _forms[_surface]
	var bx := form.basis.x
	var by := form.basis.y
	var bz := form.basis.z
	var o := form.origin
	var flip := form.basis.determinant() < 0.0
	var indexed := not index.is_empty()
	@warning_ignore("integer_division")
	var count := (index.size() if indexed else verts.size()) / 3
	while _tri < count:
		if left <= 0:
			return left
		var at := _tri * 3
		var a := verts[index[at] if indexed else at]
		var b := verts[index[at + 1] if indexed else at + 1]
		var c := verts[index[at + 2] if indexed else at + 2]
		_ax = bx.x * a.x + by.x * a.y + bz.x * a.z + o.x
		_ay = bx.y * a.x + by.y * a.y + bz.y * a.z + o.y
		_az = bx.z * a.x + by.z * a.y + bz.z * a.z + o.z
		_bx = bx.x * b.x + by.x * b.y + bz.x * b.z + o.x
		_by = bx.y * b.x + by.y * b.y + bz.y * b.z + o.y
		_bz = bx.z * b.x + by.z * b.y + bz.z * b.z + o.z
		_cx = bx.x * c.x + by.x * c.y + bz.x * c.z + o.x
		_cy = bx.y * c.x + by.y * c.y + bz.y * c.z + o.y
		_cz = bx.z * c.x + by.z * c.y + bz.z * c.z + o.z
		var fresh := _row < 0
		var up := _open_triangle()
		if fresh:
			left -= 4
			_keep_if_up(-up if flip else up, flip)
		while _row <= _row_end:
			if left <= 0:
				return left
			left -= _fill_row()
			_row += 1
		_row = -1
		_tri += 1
	_tri = 0
	_vertices[_surface] = PackedVector3Array()
	_indices[_surface] = PackedInt32Array()
	_surface += 1
	return left


## Works out the triangle's slopes and rows; answers twice its area seen from above, positive when it faces up.
func _open_triangle() -> float:
	var ex := _bx - _ax
	var ey := _by - _ay
	var ez := _bz - _az
	var fx := _cx - _ax
	var fy := _cy - _ay
	var fz := _cz - _az
	var area := ex * fz - ez * fx
	if absf(area) < 1e-9:
		_row = 0
		_row_end = -1
		return 0.0
	_slope_x = (ey * fz - ez * fy) / area
	_slope_z = (ex * fy - ey * fx) / area
	var low := minf(_az, minf(_bz, _cz))
	var high := maxf(_az, maxf(_bz, _cz))
	if _row < 0:
		_row = maxi(ceili((low - _oz) / _cell - 0.5), 0)
	_row_end = mini(floori((high - _oz) / _cell - 0.5), _nz - 1)
	return area


func _keep_if_up(area: float, flip: bool) -> void:
	if area <= 0.0:
		return
	var nx := -_slope_x
	var nz := -_slope_z
	if 1.0 / sqrt(nx * nx + 1.0 + nz * nz) < _up_min:
		return
	_up.append(_ax)
	_up.append(_ay)
	_up.append(_az)
	_up.append(_cx if flip else _bx)
	_up.append(_cy if flip else _by)
	_up.append(_cz if flip else _bz)
	_up.append(_bx if flip else _cx)
	_up.append(_by if flip else _cy)
	_up.append(_bz if flip else _cz)


## The span of the triangle along the line z, into _lo and _hi.
func _span(z: float) -> void:
	_lo = INF
	_hi = -INF
	_cross(z, _ax, _az, _bx, _bz)
	_cross(z, _bx, _bz, _cx, _cz)
	_cross(z, _cx, _cz, _ax, _az)


func _cross(z: float, x0: float, z0: float, x1: float, z1: float) -> void:
	if (z < z0 and z < z1) or (z > z0 and z > z1) or z0 == z1:
		return
	var x := x0 + (x1 - x0) * ((z - z0) / (z1 - z0))
	_lo = minf(_lo, x)
	_hi = maxf(_hi, x)


## Raises the cells of row _row under the triangle; answers what it cost.
func _fill_row() -> int:
	var z := _oz + (float(_row) + 0.5) * _cell
	_span(z)
	if _hi < _lo:
		return 2
	var from := maxi(ceili((_lo - _ox) / _cell - 0.5), 0)
	var to := mini(floori((_hi - _ox) / _cell - 0.5), _nx - 1)
	var base := _ay + (z - _az) * _slope_z
	var at := _row * _nx
	for col in range(from, to + 1):
		var y := base + (_ox + (float(col) + 0.5) * _cell - _ax) * _slope_x
		if y > _heights[at + col]:
			_heights[at + col] = y
	return 2 + maxi(to - from + 1, 0)


## Looks at the next up-facing triangle until one of its cells is open to the sky, and files it if one is.
func _cull(budget: int) -> int:
	var left := budget
	var at := _culled * 9
	_ax = _up[at]
	_ay = _up[at + 1]
	_az = _up[at + 2]
	_bx = _up[at + 3]
	_by = _up[at + 4]
	_bz = _up[at + 5]
	_cx = _up[at + 6]
	_cy = _up[at + 7]
	_cz = _up[at + 8]
	var fresh := _row < 0
	_open_triangle()
	var mx := (_ax + _bx + _cx) / 3.0
	var my := (_ay + _by + _cy) / 3.0
	var mz := (_az + _bz + _cz) / 3.0
	var open := false
	if fresh:
		left -= 4
		# A triangle smaller than a cell may hold no cell centre: ask the cell its middle is in.
		var col := clampi(floori((mx - _ox) / _cell), 0, _nx - 1)
		var row := clampi(floori((mz - _oz) / _cell), 0, _nz - 1)
		open = my >= _heights[row * _nx + col] - _clear
	while not open and _row <= _row_end:
		if left <= 0:
			return left
		var z := _oz + (float(_row) + 0.5) * _cell
		_span(z)
		left -= 2
		if _hi >= _lo:
			var from := maxi(ceili((_lo - _ox) / _cell - 0.5), 0)
			var to := mini(floori((_hi - _ox) / _cell - 0.5), _nx - 1)
			var base := _ay + (z - _az) * _slope_z
			var line := _row * _nx
			for col in range(from, to + 1):
				left -= 1
				if base + (_ox + (float(col) + 0.5) * _cell - _ax) * _slope_x >= _heights[line + col] - _clear:
					open = true
					break
		_row += 1
	if open:
		_file(mx, mz)
	_row = -1
	_culled += 1
	return left


func _file(mx: float, mz: float) -> void:
	var cx := clampi(floori((mx - _ox) / _chunk), 0, _wide - 1)
	@warning_ignore("integer_division")
	var cz := clampi(floori((mz - _oz) / _chunk), 0, _chunks.size() / _wide - 1)
	var id := cz * _wide + cx
	var length := sqrt(_slope_x * _slope_x + 1.0 + _slope_z * _slope_z)
	var normal := Vector3(-_slope_x / length, 1.0 / length, -_slope_z / length)
	_chunks[id].append(Vector3(_ax, _ay, _az))
	_chunks[id].append(Vector3(_bx, _by, _bz))
	_chunks[id].append(Vector3(_cx, _cy, _cz))
	_normals[id].append(normal)
	_normals[id].append(normal)
	_normals[id].append(normal)
