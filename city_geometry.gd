extends RefCounted
const Stream = preload("res://chunk_physics.gd")

# Main-thread generation. TerrainSpace owns the native cells and shared shapes.
const Population = preload("res://house/population.gd")
var population: Population
var wildlife_stepped := false
var world := TerrainSpace.new()
var stream: Stream
var high_water := 128
var low_water := 96
var budget_bytes := 8 * 1024 * 1024
var adaptive_cache := true
var prefetch_limit := 4
var _sample_step := 0
var _previous := PackedVector2Array()
var _sample := PackedVector2Array()
var status := "Ready"
var revision := 0
var loaded: Array:
	get: return world.cached_cells()
var shapes: Dictionary:
	get: return world.cache_objects()
var references: Dictionary:
	get:
		var result := {}
		var items := shapes
		for id in items:
			result[id] = items[id].refs
		return result
var buildings: Dictionary:
	get:
		var result := {}
		for id in shapes:
			result[id] = lot_id(id)
		return result

static func lot_id(id: int) -> Vector3i:
	if id & (1<<61):
		return Vector3i((id>>48)&0x1fff,(((id>>28)+524288)&0xfffff)-524288,(((id>>8)+524288)&0xfffff)-524288)
	return Vector3i((id >> 40) & 0xfffff, (((id >> 20)+524288)&0xfffff)-524288, ((id+524288)&0xfffff)-524288)

func _init(source: Stream) -> void:
	stream = source
	revision = source.edits.version
	source.geometry_changed.connect(_invalidate)

func _invalidate(cells: Array, version: int) -> void:
	var patched := not stream.housing and version==revision+1 and version==stream.edits.version and not stream.edits.batch.is_empty() and world.edit_cells(stream.edits.batch)
	for cell in cells:
		if not patched:
			world.release_cell(cell,true)
		failed.erase(cell)
	revision = version

func ensure_cell(cell: Vector2i) -> bool:
	status = "Ready"
	if world.touch(cell):
		return true
	return _publish_cell(cell)

func _publish_cell(cell: Vector2i, limit := -1) -> bool:
	var data := stream.generate_cell(cell)
	if data.is_empty():
		status = "OutOfBounds"
		return false
	status = "Failed"
	if data.get("state") == null:
		return false
	if not stream.housing:
		for plan in data.buildings:
			plan.stable_id = stream.edits.stable_id(plan.id)
	var objects: Array = stream.housing.shapes(data) if stream.housing else data.buildings
	if not world.publish_cell(cell,objects,limit):
		if limit>=0:
			status = "Deferred"
		return false
	status = "Ready"
	return true

func release_cell(cell: Vector2i) -> bool:
	return world.release_cell(cell,false)

func trim() -> void:
	world.trim(high_water,low_water,budget_bytes,adaptive_cache)

func _finish_step(profile := false) -> void:
	# Promote only successful preparations. Speculation runs after physics,
	# so failures never enter the required-cell rollback list.
	world.trim(high_water,low_water,budget_bytes,adaptive_cache,true)
	var loaded_ahead := 0
	var begin := Time.get_ticks_usec() if profile else 0
	if _sample_step==0:
		if prefetch_limit>0 and budget_bytes>0 and not _previous.is_empty():
			var ahead := world.ahead_cells(_sample,_previous,stream.side,stream.size_m,prefetch_limit,budget_bytes)
			for cell in ahead:
				if _publish_cell(cell,budget_bytes):
					loaded_ahead+=1
			status = "Ready"
			if loaded_ahead:
				trim()
		_previous = _sample
	_sample_step = (_sample_step+1)%4
	if profile:
		timings.prefetched = loaded_ahead
		timings.prefetch_us = Time.get_ticks_usec()-begin

func _prepare_cell(cell: Vector2i, added: Array) -> bool:
	if world.touch(cell):
		return true
	if not _publish_cell(cell):
		_rollback_cells(added)
		return false
	added.append(cell)
	return true

func _rollback_cells(added: Array) -> void:
	for cell in added:
		release_cell(cell)

func ensure_area(area: Rect2) -> bool:
	if not area.is_finite() or area.size.x < 0 or area.size.y < 0:
		status = "Failed"
		return false
	var offset := Vector2.ONE * stream.side / 2
	var lo := Vector2i(((area.position + offset) / stream.size_m).floor())
	var hi := Vector2i(((area.end + offset) / stream.size_m).floor())
	if lo.x < 0 or lo.y < 0 or area.end.x >= offset.x or area.end.y >= offset.y:
		status = "OutOfBounds"
		return false
	status = "Ready"
	var added := []
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.y, hi.y + 1):
			if not _prepare_cell(Vector2i(x,z),added):
				return false
	return true

func cast(origin: Vector2, delta: Vector2, radius := 0.0, exclude := 0,
		bottom := -1e9, top := 1e9) -> Dictionary:
	if radius < 0 or bottom >= top:
		return {"ready": false, "status": "Failed"}
	if not ensure_area(Rect2(origin, delta).abs().grow(radius)):
		return {"ready": false, "status": status}
	var hit := world.cast(origin, delta, radius, exclude, bottom, top)
	hit.revision = revision
	hit.ready = true
	hit.status = status
	if hit.get("id",0) >= (1 << 60):
		hit.lot = lot_id(hit.id)
	trim()
	return hit

func nearby(point: Vector2, radius: float, exclude := 0) -> Dictionary:
	if not ensure_area(Rect2(point, Vector2.ZERO).grow(radius)):
		return {"ready": false, "status": status}
	var ids := world.nearby(point, radius, exclude)
	trim()
	return {"ready": true, "status": status, "revision": revision, "ids": ids}

# Retain the player's current neighborhood across unrelated remote queries.
func prepare_player(point: Vector2, radius := 4.0) -> bool:
	var area := Rect2(point, Vector2.ZERO).grow(radius)
	if not ensure_area(area):
		return false
	var protected := []
	for cell in loaded:
		if stream.bounds(cell).intersects(area, true):
			protected.append(cell)
	world.protect(protected)
	trim()
	return true

func spawn_player(feet: Vector3) -> bool:
	# Match the 5 m player sweep before the first tick, including the camera.
	return prepare_player(Vector2(feet.x, feet.z),5.0) and world.spawn(feet,{"step_height":.18} if stream.housing else {})

func tick_player(velocity: Vector2, climb := 0.0) -> bool:
	var state := world.state()
	if state.is_empty():
		return false
	var feet: Vector3 = state.feet
	# Cover the current footprint, the longest vault and the next swept segment.
	if not prepare_player(Vector2(feet.x,feet.z), 4.0 + velocity.length() / 60.0):
		return false
	return world.tick(velocity, climb)
# Deferred preparation never runs the VM. A caller can poll request_cell
# between simulation boundaries while supply runs on the main thread.
var waiting := {}
var failed := {}

func request_cell(cell: Vector2i) -> String:
	if cell.x < 0 or cell.y < 0 or cell.x >= stream.width or cell.y >= stream.width:
		return "OutOfBounds"
	if world.touch(cell):
		return "Ready"
	if failed.has(cell):
		return "Failed"
	waiting[cell] = true
	return "Pending"

func supply(limit := 4) -> void:
	for cell in waiting.keys():
		if limit <= 0:
			break
		waiting.erase(cell)
		if not ensure_cell(cell):
			failed[cell] = status
		limit -= 1
	trim()

func retry(cell: Vector2i) -> String:
	failed.erase(cell)
	return request_cell(cell)

# Device range (12 m) plus one step of travel and the footprint. Never
# submit a partial fleet tick if even one robot is missing geometry.
var timings := {}

# Call once per loading frame. Recheck current positions and edits every
# batch. Deferred means leave the remaining work to normal mandatory prep.
func warm_spawn(limit := 8) -> String:
	var state := world.state()
	if state.is_empty() or limit<1:
		return "Failed"
	var feet: Vector3 = state.feet
	_prepare_programs([],false,true,Vector2(feet.x,feet.z),limit)
	return status

func _prepare_programs(added: Array, profile := false, include_player := false, player_pos := Vector2.ZERO, warm_limit := 0) -> bool:
	if not stream.edits.pending.is_empty() and stream.commit_geometry() != OK:
		status = "Failed"
		return false
	var begin := Time.get_ticks_usec() if profile else 0
	var positions := world.program_positions()
	if profile: timings.snapshot = Time.get_ticks_usec()-begin
	var plan := world.prepare_cells(positions,stream.side,stream.size_m,include_player,player_pos)
	status = plan.status
	if status != "Ready":
		return false
	if profile:
		timings.cell_requests = plan.requests
		timings.unique_cells = plan.unique
		timings.coverage_reused = int(plan.reused)
		timings.cold_prepare = int(not plan.cells.is_empty())
	for cell in plan.cells:
		if warm_limit>0:
			if world.touch(cell):
				continue
			if added.size()>=warm_limit:
				status = "Pending"
				return false
			if not _publish_cell(cell,maxi(0,budget_bytes)):
				_rollback_cells(added)
				return false
			added.append(cell)
			continue
		if not _prepare_cell(cell,added):
			return false
	if _sample_step==0:
		_sample = positions
	return true

func advance_world(input: Dictionary) -> bool:
	var profile := bool(input.get("_profile",false))
	var begin := Time.get_ticks_usec() if profile else 0
	var state := world.state()
	if state.is_empty():
		return false
	var feet: Vector3 = state.feet
	# Reject invalid controls before consuming sounds or advancing AI timers.
	if population:
		var axis: Vector2 = input.get("move",Vector2.ZERO)
		var pack := float(input.get("pack",0.))
		if not axis.is_finite() or not is_finite(pack) or pack<0 or not is_finite(input.get("climb",0.)):
			status = "Rejected"
			return false
	# Prepare the entire tick before running any VM. Keep the cells resident
	# through commit, and undo only new publications if the controller rejects.
	var added := []
	if not _prepare_programs(added,profile,true,Vector2(feet.x,feet.z)):
		return false
	if profile:
		timings.geometry = Time.get_ticks_usec()-begin-timings.snapshot
		begin = Time.get_ticks_usec()
	var rows := []
	if population:
		if not population.prepare_motion(world,rows):
			_rollback_cells(added)
			return false
		input = input.duplicate()
		input.creatures = rows
	if not world.advance_world(input):
		_rollback_cells(added)
		status = "Rejected"
		return false
	if profile:
		timings.native = Time.get_ticks_usec()-begin
		begin = Time.get_ticks_usec()
	if population:
		if not population.finish_motion(world,rows): return false
		wildlife_stepped = true
	stream.production.tick(state.tick+1,(state.tick+1)/60.0)
	_finish_step(profile)
	if profile: timings.production_trim = Time.get_ticks_usec()-begin
	return true

func step_programs() -> bool:
	if not _prepare_programs([]):
		return false
	world.step_programs()
	_finish_step()
	return true
