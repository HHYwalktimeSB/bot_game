extends RefCounted

# Keep one guaranteed individual search. Additional requests use the shared
# field under a separate budget, leaving old and unusual routes a way forward.
const Flow = preload("res://house/creature_flow.gd")
var field: Flow
var local_field: Flow
var emitter := Vector3.INF
var shared := {}
var served := {}
var age := 0
var extra := {}
var step_start := 0
var quota := 24
var shared_total := 0
var flow_total := 0
var builds := 0
var step_us := 0
var deadline := 0

func update(stream,player: Vector3,destination: Vector3,active: int,sounds := []) -> void:
	step_start = Time.get_ticks_usec()
	served.clear()
	shared.clear()
	extra.clear()
	if field and field.revision!=stream.edits.version: field = null
	if local_field and local_field.revision!=stream.edits.version: local_field = null
	if step_us>14500: quota = maxi(4,quota-6)
	elif step_us<10000: quota = mini(40,quota+3)
	deadline = step_start+12500
	# Remember the last short pulse too: listeners can still be queued after
	# a one-tick sound has stopped. A district beacon has its own larger field.
	if not sounds.is_empty():
		var sound: Dictionary = sounds[-1]
		emitter = Vector3(sound.point.x,sound.height,sound.point.y)
	if pending.size()<8 and active<8: return
	var expand_until := step_start+(1400 if step_us>14500 else 3400)
	if destination.is_finite() and destination.y==0. and (field==null or field.center!=Vector2(destination.x,destination.z)):
		field = Flow.new(stream,destination,160.)
		age = 0
		builds += 1
	elif not destination.is_finite() and emitter.is_finite() and emitter.y==0.:
		var sink := Vector2(emitter.x,emitter.z)
		if not field or field.center.distance_squared_to(sink)>4.:
			field = Flow.new(stream,emitter,32.)
			age = 0
			builds += 1
	if field:
		age += 1
		field.expand(stream,self,expand_until)
	# A short field follows the player. Retain its sink within two metres;
	# the connector to the actual player is checked again for every route.
	var p := Vector2(player.x,player.z)
	if player.y==0. and (not field or field.center.distance_squared_to(p)>4.):
		if local_field==null or local_field.center.distance_squared_to(p)>4.:
			local_field = Flow.new(stream,player,32.)
			builds += 1
		if Time.get_ticks_usec()<expand_until: local_field.expand(stream,self,expand_until)

func add_requests(ids: Array,active: Dictionary,waiting: Dictionary,navigating: Dictionary) -> void:
	if not field or not field.finished or pending.is_empty() or ids.size()>512: return
	var seen := {}
	for id in ids: seen[id] = true
	for id in pending:
		if seen.has(id) or active.has(id): continue
		if not waiting.has(id) and not navigating.has(id): continue
		extra[id] = true
		ids.append(id)
		if extra.size()>=quota: break

func shared_path(id: int,start: Vector3,target: Vector3) -> PackedVector3Array:
	if shared.size()>=quota or start.y!=0. or target.y!=0.: return []
	var result := PackedVector3Array()
	if field: result = field.route(start,target)
	if result.is_empty() and local_field: result = local_field.route(start,target)
	if not result.is_empty():
		shared[id] = true
		served[id] = true
		pending.erase(id)
		shared_total += 1
		if result.size()>1: flow_total += 1
	return result

var pending := {}
var reserved := 0
var used := false
var cells := {}
var graphs := {}
var prefer_local := false
var revision := -1

func begin(active := {}) -> void:
	used = false
	reserved = 0
	for id in pending:
		reserved = id
		break
	# Alternate a nearby request and the oldest ID during a large wave.
	if pending.size()>32:
		prefer_local = not prefer_local
		if prefer_local:
			for id in pending:
				if active.has(id):
					reserved = id
					break
	pending.erase(reserved)

func acquire(id: int,start: Vector3,target: Vector3) -> bool:
	# A cold field may not have reached this street yet. Keep those requests
	# queued, but never suppress stairs or indefinitely delay an exact search.
	if field and not field.failed and not field.finished and age<60 and pending.size()>=8:
		if start.y==0. and target.y==0. and Vector2(target.x,target.z)==field.center:
			pending[id] = true
			return false
	if used or (reserved!=0 and id!=reserved):
		pending[id] = true
		return false
	used = true
	served[id] = true
	pending.erase(id)
	return true

# Only immutable geometry is shared. Each walker owns its collision state.
func geometry(stream, cell: Vector2i) -> Dictionary:
	if revision!=stream.edits.version:
		revision = stream.edits.version
		cells.clear()
		graphs.clear()
	if not cells.has(cell):
		var data: Dictionary = stream.generate_cell(cell)
		if data.is_empty() or data.state==null: return {}
		if cells.size()>=32: cells.erase(cells.keys()[0])
		cells[cell] = {"buildings":data.buildings,"shapes":stream.housing.shapes(data)}
	return cells[cell]
