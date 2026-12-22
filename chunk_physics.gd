extends "res://chunk_manager.gd"

signal geometry_changed(cells: Array, revision: int)
var edits := preload("res://geometry_edits.gd").new()
const Housing = preload("res://house/stream_housing.gd")
var housing: Housing

func stage_geometry(id: Vector3i, replacement: Dictionary, expected: int) -> bool:
	var old: Dictionary = edits.changes.get(id,{})
	if not edits.changes.has(id) and id.x >= 0 and id.x < city_layout.districts.size():
		old = city_layout.lot_plan(id.x,Vector2i(id.y,id.z))
		for site in city_layout.districts[id.x].sites:
			if site.structure.id == id:
				old = site.structure
	return edits.stage(id,old,replacement,expected)

func commit_geometry() -> Error:
	var affected := edits.commit()
	if affected.is_empty():
		return edits.error
	for cell in affected:
		if not active.has(cell):
			continue
		var data: Dictionary = active[cell].data
		var delta: Dictionary = edits.by_cell[cell]
		data.buildings = data.buildings.filter(func(b): return not delta.has(b.id))
		var added := []
		for id in delta:
			if delta[id]:
				var plan: Dictionary = edits.changes[id].duplicate()
				plan.part = data.bounds.intersection(plan.footprint)
				data.buildings.append(plan)
				added.append(plan)
		if floors.has(cell):
			var floor_body: StaticBody3D = floors[cell]
			for child in floor_body.get_children():
				if child.has_meta("building_id") and delta.has(child.get_meta("building_id")):
					floor_body.remove_child(child)
					child.queue_free()
			city_layout.attach_colliders(floor_body,{"buildings":added})
			ready_at[cell] = _tick+1
	geometry_changed.emit(affected,edits.version)
	edits.batch.clear()
	edits.by_cell.clear()
	return OK

# Flat prototype terrain. Only publish a collider after a physics sync.
var city_layout := preload("res://city_layout.gd").new()
var production := preload("res://production.gd").new()
var _local_stations := {}
var delay_ticks := 0
var pending := {}
var floors := {}
var ready_at := {}
var _paths := {}
var _tick := 0
var _budget: int
var _ahead: float
var _directory: String

func configure_world(world_seed: int, slot := "user://chunks", path := "res://world.cfg") -> bool:
	if not configure(world_seed, path):
		return false
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return false
	if not city_layout.setup(_world, world_seed, cfg, generator):
		return false
	_budget = cfg.get_value("chunks", "collision_budget")
	_ahead = cfg.get_value("chunks", "lookahead_seconds")
	_directory = slot.path_join("v1_%d_%d_%s" % [world_seed, size_m, FileAccess.get_sha256(path)])
	if _budget < 1 or _ahead < 0 or DirAccess.make_dir_recursive_absolute(_directory) != OK:
		return false
	var snapshot := _directory.path_join("world.cfg")
	if not FileAccess.file_exists(snapshot):
		var output := FileAccess.open(snapshot+".tmp",FileAccess.WRITE)
		if output == null:
			return false
		output.store_buffer(FileAccess.get_file_as_bytes(path))
		output.close()
		if DirAccess.rename_absolute(snapshot+".tmp",snapshot) != OK:
			return false
	if FileAccess.get_sha256(path) != FileAccess.get_sha256(snapshot):
		return false
	if not edits.open(_directory,side,size_m) or not production.setup(_directory):
		return false
	process_physics_priority = -100
	set_process(false)
	level_changed.connect(_transition)
	production.installed.connect(func(cell: Vector2i):
		if active.has(cell) and active[cell].level >= Level.WEAK:
			_local_stations[cell] = true
	)
	return true

func _exit_tree() -> void:
	var error := production.checkpoint()
	if error != OK:
		push_error("Production checkpoint: " + error_string(error))

func _file(cell: Vector2i) -> String:
	return _directory.path_join("%d_%d.bin" % [cell.x, cell.y])

func wildlife_file(manual := false) -> String:
	return _directory.path_join("wildlife_manual.bin" if manual else "wildlife.bin")

# Write-through changes survive unload and normal or unexpected scene exit.
func save_state(cell: Vector2i, state: Dictionary) -> Error:
	if not active.has(cell) or active[cell].data.state == null:
		return ERR_UNAVAILABLE
	var path := _file(cell)
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_var(state)
	file.flush()
	var error := file.get_error()
	file.close()
	if error == OK:
		error = DirAccess.rename_absolute(path + ".tmp", path)
	if error == OK:
		active[cell].data.state = state.duplicate(true)
	return error

func generate_cell(cell: Vector2i) -> Dictionary:
	var data := super.generate_cell(cell)
	if data.is_empty():
		return data
	city_layout.populate(data)
	edits.apply(cell,data)
	if housing: housing.prepare(data,edits)
	data.state = {}
	if FileAccess.file_exists(_file(cell)):
		var file := FileAccess.open(_file(cell), FileAccess.READ)
		var value = file.get_var(false) if file else null
		if value is Dictionary:
			data.state = value
		else:
			data.state = null
			push_error("Unreadable chunk " + _file(cell))
	return data

func _transition(cell: Vector2i, old: int, level: int) -> void:
	production.settle(cell)
	if level >= Level.WEAK and production.stations.has(cell):
		_local_stations[cell] = true
	else:
		_local_stations.erase(cell)
	if level >= Level.WEAK and old < Level.WEAK:
		pending[cell] = _tick + delay_ticks
	elif level < Level.WEAK:
		pending.erase(cell)
		ready_at.erase(cell)
		if floors.has(cell):
			floors[cell].queue_free()
			floors.erase(cell)

func _physics_process(_delta: float) -> void:
	_tick += 1
	if not edits.pending.is_empty() and edits.error == OK:
		commit_geometry()
	refresh(Time.get_ticks_msec() * 0.001)
	for cell in _local_stations:
		if available(cell):
			production.settle(cell)
	var remaining := _budget
	for cell in pending.keys():
		if pending[cell] > _tick:
			continue
		pending.erase(cell)
		if active[cell].data.state == null:
			continue
		var rect := bounds(cell)
		var center := rect.get_center()
		var floor_body := StaticBody3D.new()
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(rect.size.x, 1, rect.size.y)
		collision.shape = shape
		floor_body.add_child(collision)
		add_child(floor_body)
		floor_body.global_position = Vector3(center.x, -0.5, center.y)
		city_layout.attach_colliders(floor_body, active[cell].data)
		floors[cell] = floor_body
		ready_at[cell] = _tick + 1
		remaining -= 1
		if remaining == 0:
			break

func _merge_requests() -> void:
	super._merge_requests()
	for body in _paths.keys():
		if not _centers.has(body):
			_paths.erase(body)
			continue
		for cell in _paths[body]:
			_request(cell, Level.WEAK)

func available(cell: Vector2i) -> bool:
	return ready_at.has(cell) and ready_at[cell] <= _tick

# Sweep the full footprint, including diagonal corners and intermediate cells.
# Return the first fraction of travel touching an unavailable expanded tile.
func _entry(rect: Rect2, origin: Vector2, motion: Vector2) -> float:
	var first := 0.0
	var last := 1.0
	for axis in 2:
		if is_zero_approx(motion[axis]):
			if origin[axis] < rect.position[axis] or origin[axis] > rect.end[axis]:
				return INF
			continue
		var a := (rect.position[axis] - origin[axis]) / motion[axis]
		var b := (rect.end[axis] - origin[axis]) / motion[axis]
		first = maxf(first, minf(a,b))
		last = minf(last, maxf(a,b))
	return first if first <= last else INF

func advance(body: CharacterBody3D, desired: Vector3, delta: float, radius: float) -> bool:
	if not sources.has(body) or cell_at(body.global_position).x < 0:
		body.velocity = Vector3.ZERO
		return false
	var origin := Vector2(body.global_position.x, body.global_position.z)
	var speed := Vector2(desired.x, desired.z)
	var limit := Vector2.ONE * (side / 2 - radius - 0.02)
	var goal := (origin + speed * delta).clamp(-limit, limit)
	var step := goal - origin
	var ahead := step.normalized() * maxf(step.length(), speed.length() * _ahead)
	var extent := Rect2(origin, Vector2.ZERO).expand(origin + ahead).grow(radius + 0.01)
	var offset := Vector2.ONE * side / 2
	var lo := Vector2i(((extent.position + offset) / size_m).floor()).max(Vector2i.ZERO)
	var hi := Vector2i(((extent.end + offset) / size_m).floor()).min(Vector2i.ONE * (width-1))
	var path := []
	var safe := 1.0
	var supported := true
	for x in range(lo.x, hi.x+1):
		for z in range(lo.y, hi.y+1):
			var cell := Vector2i(x,z)
			var hit := _entry(bounds(cell).grow(radius), origin, ahead)
			if hit == INF:
				continue
			path.append(cell)
			if not available(cell):
				if hit == 0:
					supported = false
				var distance := hit * ahead.length()
				if distance <= step.length() + 0.01:
					safe = minf(safe, maxf(0, distance - 0.01) / maxf(step.length(), 0.001))
	if _paths.get(body) != path:
		_paths[body] = path
		_dirty = true
	if not supported:
		body.velocity = Vector3.ZERO
		return false
	body.velocity = Vector3(step.x * safe / delta, desired.y, step.y * safe / delta)
	body.move_and_collide(Vector3(step.x,0,step.y) * safe)
	if body.move_and_collide(Vector3.UP * desired.y * delta):
		body.velocity.y = 0
	return safe == 1.0




