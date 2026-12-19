extends RefCounted

# A committed overlay is keyed by the original lot, never by clipped pieces.
# Write a complete new revision before publishing it at a simulation boundary.
var version := 0
var changes := {}
var pending := {}
var _file := ""
var _index := {}
var _side: float
var _size: int
var error := OK
var batch := []
var by_cell := {}

static func stable_id(lot: Vector3i) -> int:
	return (1 << 60) | (lot.x << 40) | ((lot.y & 0xfffff) << 20) | (lot.z & 0xfffff)

func open(directory: String, side: float, size: int) -> bool:
	_side = side
	_size = size
	_file = directory.path_join("geometry_v1.bin")
	if not FileAccess.file_exists(_file):
		return true
	var file := FileAccess.open(_file,FileAccess.READ)
	if not file:
		return false
	var saved = file.get_var(false)
	if not saved is Dictionary or saved.get("format") != 1 or not saved.get("changes") is Dictionary:
		return false
	if not saved.get("version") is int or saved.version < 1:
		return false
	for id in saved.changes:
		if not id is Vector3i or not saved.changes[id] is Dictionary:
			return false
		var plan: Dictionary = saved.changes[id]
		if not plan.is_empty() and (plan.get("id") != id or not valid(plan)):
			return false
	changes = saved.changes
	version = saved.version
	reindex()
	return true

func valid(plan: Dictionary) -> bool:
	if not plan.get("footprint") is Rect2 or not plan.get("size") is Vector3:
		return false
	var rect: Rect2 = plan.footprint
	return rect.is_finite() and rect.has_area() and plan.size.is_finite() and plan.size.y > 0 \
		and Rect2(-Vector2.ONE*_side/2,Vector2.ONE*_side).encloses(rect) \
		and preload("res://wasteland_layout.gd").TYPES.has(plan.get("kind"))

func cells(rect: Rect2) -> Array:
	var result := []
	var shift := Vector2.ONE * _side / 2
	var lo := Vector2i(((rect.position+shift)/_size).floor())
	var hi := Vector2i(((rect.end+shift)/_size).ceil())
	for x in range(lo.x,hi.x):
		for z in range(lo.y,hi.y):
			result.append(Vector2i(x,z))
	return result

func reindex() -> void:
	_index.clear()
	for id in changes:
		var plan: Dictionary = changes[id]
		if plan.is_empty():
			continue
		for cell in cells(plan.footprint):
			if not _index.has(cell):
				_index[cell] = []
			_index[cell].append(id)

func apply(cell: Vector2i,data: Dictionary) -> void:
	if changes.is_empty():
		return
	data.buildings = data.buildings.filter(func(b): return not changes.has(b.id))
	for id in _index.get(cell,[]):
		var plan: Dictionary = changes[id].duplicate()
		plan.part = data.bounds.intersection(plan.footprint)
		data.buildings.append(plan)

func stage(id: Vector3i, old: Dictionary, replacement: Dictionary, expected: int) -> bool:
	if expected != version or pending.has(id) or (old.is_empty() and replacement.is_empty()):
		return false
	if not replacement.is_empty() and not valid(replacement):
		return false
	if old.is_empty() and id.x < 524288:
		return false
	if id.x < 0 or id.x >= 1048576 or absi(id.y) >= 524288 or absi(id.z) >= 524288:
		return false
	var plan := replacement.duplicate(true)
	if not plan.is_empty():
		var center: Vector2 = plan.footprint.get_center()
		plan.id = id
		plan.damage = 0
		plan.turns = 0
		plan.origin = Vector3(center.x,0,center.y)
		plan.entrance = Vector3(center.x,0,plan.footprint.end.y)
		plan.erase("part")
	pending[id] = {"old":old,"new":plan}
	return true

func commit() -> Array:
	if pending.is_empty():
		return []
	var next := changes.duplicate()
	for id in pending:
		next[id] = pending[id].new
	var temp := _file+".tmp"
	var output := FileAccess.open(temp,FileAccess.WRITE)
	if not output:
		error = FileAccess.get_open_error()
		return []
	output.store_var({"format":1,"version":version+1,"changes":next})
	output.flush()
	error = output.get_error()
	output.close()
	if error == OK:
		error = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(_file))
	if error != OK:
		return []
	changes = next
	version += 1
	# Publish only after the durable replacement succeeds. Union old and new
	# footprints per lot, including pieces removed by a move or shrink.
	batch.clear()
	by_cell.clear()
	for id in pending:
		var old: Dictionary = pending[id].old
		var plan: Dictionary = pending[id].new
		var before := [] if old.is_empty() else cells(old.footprint)
		var after := [] if plan.is_empty() else cells(plan.footprint)
		batch.append({"stable_id":stable_id(id),"before":before,"after":after,"plan":plan})
		for cell in before:
			by_cell.get_or_add(cell,{})[id] = false
			if _index.has(cell):
				_index[cell].erase(id)
				if _index[cell].is_empty():
					_index.erase(cell)
		for cell in after:
			by_cell.get_or_add(cell,{})[id] = true
			_index.get_or_add(cell,[]).append(id)
	pending.clear()
	return by_cell.keys()
