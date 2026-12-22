extends RefCounted

# The base owns membership. Death pages override all snapshots. An overlay holds only
# records changed since that base. Only the writer accesses saved while busy.
var generation := ""
var dirty := {}
var saved := {}
var writer := Thread.new()
var last_count := 0
var deferred := false

# A gameplay commit precedes removal. Only durable segments or a durable
# full baseline may replace the WAL.
var journal := DeathJournal.new()
var journal_failed := false
const MAX_FRAME := 64*1024*1024

static func log_path(path: String,key: String) -> String:
	return path+"."+key.sha256_text()+".wal"

static func digest(payload: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(payload)
	return context.finish()

func commit_deaths(path: String,records: Array) -> Error:
	if journal_failed or generation.is_empty(): return ERR_FILE_CANT_WRITE
	var body := var_to_bytes([generation,records])
	if body.size()>MAX_FRAME: return ERR_INVALID_DATA
	var frame := PackedByteArray()
	frame.resize(8)
	frame.encode_u32(0,body.size())
	frame.encode_u32(4,body.size()^0xffffffff)
	frame.append_array(body)
	frame.append_array(digest(body))
	if journal.commit(ProjectSettings.globalize_path(log_path(path,generation)),frame): return OK
	# Never append beyond a possibly torn tail until recovery or checkpoint.
	journal.close_log()
	journal_failed = true
	return ERR_FILE_CANT_WRITE

static func trim_tail(name: String,file: FileAccess,length: int) -> Error:
	file.close()
	var repair := FileAccess.open(name,FileAccess.READ_WRITE)
	if not repair: return FileAccess.get_open_error()
	return repair.resize(length)

func replay(path: String,key: String,total: int,out: Dictionary) -> Error:
	journal.close_log()
	var name := log_path(path,key)
	if key.is_empty() or not FileAccess.file_exists(name): return OK
	var file := FileAccess.open(name,FileAccess.READ)
	if not file: return FileAccess.get_open_error()
	var end := file.get_length()
	while file.get_position()<end:
		var start := file.get_position()
		if end-start<8: return trim_tail(name,file,start)
		var length := file.get_32()
		if file.get_32()!=(length^0xffffffff) or length==0 or length>MAX_FRAME: return ERR_FILE_CORRUPT
		if end-start<40+length: return trim_tail(name,file,start)
		var body := file.get_buffer(length)
		if digest(body)!=file.get_buffer(32): return ERR_FILE_CORRUPT
		var entry = bytes_to_var(body)
		if not entry is Array or entry.size()!=2 or entry[0]!=key or not entry[1] is Array: return ERR_FILE_CORRUPT
		if entry[1].is_empty() or entry[1].size()>total: return ERR_FILE_CORRUPT
		for death in entry[1]:
			if not death is Dictionary or not death.get("id") is int: return ERR_FILE_CORRUPT
			var id: int = death.id
			if id<1 or id>total or (out.has(id) and out[id]!=death): return ERR_FILE_CORRUPT
			out[id] = death
	return OK

static func atomic_write(path: String, record: Dictionary,durable := false) -> Error:
	var file := FileAccess.open(path+".tmp",FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_var(record,false)
	file.flush()
	var error := file.get_error()
	file.close()
	if error==OK and durable:
		return OK if DeathJournal.publish(ProjectSettings.globalize_path(path)) else ERR_FILE_CANT_WRITE
	if error==OK: error = DirAccess.rename_absolute(path+".tmp",path)
	return error

func write_changes(path: String, header: Dictionary, changes: Dictionary) -> Error:
	saved.merge(changes,true)
	header.changes = saved
	return atomic_write(path+".delta",header)

func flush() -> Error:
	if not writer.is_started(): return OK
	var error: Error = writer.wait_to_finish()
	if error!=OK: push_error("Wildlife delta: "+error_string(error))
	return error

# Detach packed arrays on both capture and restore. The live route and trip
# may be cleared while a previous snapshot is being serialized.
func detached(row: Dictionary) -> Dictionary:
	row = row.duplicate()
	row.trip = row.trip.duplicate()
	row.route = row.route.duplicate()
	row.trip.points = row.trip.points.duplicate()
	row.trip.times = row.trip.times.duplicate()
	return row

func capture(a) -> void:
	dirty[a.creature_id] = detached(a.snapshot())

func submit(path: String, header: Dictionary) -> void:
	if writer.is_alive():
		deferred = true
		return
	flush()
	header.generation = generation
	last_count = dirty.size()
	var error := writer.start(write_changes.bind(path,header,dirty),Thread.PRIORITY_LOW)
	deferred = error!=OK
	if error==OK: dirty = {}
	else: push_error("Wildlife writer: "+error_string(error))

func reset(key: String, changes := {},unmerged := [],tick := 0) -> void:
	flush()
	tail = unmerged
	tail_pages = 0
	merge_at = tick+MERGE_INTERVAL
	retry_merge = 0
	# Called after a committed full checkpoint or a drained restore.
	pending_deaths.clear()
	stop_pump()
	journal.close_log()
	journal_failed = false
	generation = key
	dirty = {}
	saved = changes
	deferred = false

func read_delta(path: String, base: Dictionary) -> Error:
	if not base.has("generation") or not FileAccess.file_exists(path+".delta"): return OK
	var file := FileAccess.open(path+".delta",FileAccess.READ)
	if not file: return FileAccess.get_open_error()
	var delta = file.get_var(false)
	file.close()
	if not delta is Dictionary: return ERR_FILE_CORRUPT
	if delta.get("generation")!=base.generation: return OK
	if not delta.get("changes") is Dictionary or not base.get("live") is Array: return ERR_FILE_CORRUPT
	for id in delta.changes:
		var updated = delta.changes[id]
		if not id is int or not updated is Dictionary or updated.get("id")!=id: return ERR_FILE_CORRUPT
		if not updated.get("route") is PackedVector3Array or not updated.get("trip") is Dictionary: return ERR_FILE_CORRUPT
		if not updated.trip.get("points") is PackedVector3Array or not updated.trip.get("times") is PackedInt64Array: return ERR_FILE_CORRUPT
	base.waiting = delta.get("waiting",{})
	base.prefer_local = delta.get("prefer_local",false)
	base.sampled = delta.get("sampled",delta.get("destination"))
	for key in ["sim_tick","destination","pulse","beacon","changes","queue"]:
		base[key] = delta.get(key)
	return OK

# Each durable segment covers only the tail since the last merge. The main
# thread serializes ownership of the journal handle with the hit writer.
const MERGE_RECORDS := 512
const MERGE_PAGES := 32
const MERGE_INTERVAL := 3600
var tail := []
var tail_pages := 0
var merge_at := MERGE_INTERVAL
var retry_merge := 0
var compactor := Thread.new()

static func segment_prefix(key: String) -> String:
	return "segment_"+key.sha256_text()+"_"

# Common rows are stored column-wise so recovery need not deserialize a
# dictionary and its repeated field names for every historical death.
static func encode_tail(records: Array) -> PackedByteArray:
	var ids := PackedInt32Array()
	var ticks := PackedInt64Array()
	var points := PackedVector3Array()
	var cells := PackedInt32Array()
	var causes := PackedStringArray()
	for row in records:
		# Preserve legacy rows or future metadata exactly.
		if row.size()!=6 or row.get("batch")!=true: return var_to_bytes(records)
		ids.append(row.id)
		ticks.append(row.tick)
		points.append(row.feet)
		cells.append(row.cell.x)
		cells.append(row.cell.y)
		causes.append(row.cause)
	return var_to_bytes({"ids":ids,"ticks":ticks,"points":points,"cells":cells,"causes":causes})

static func unpack_segment(name: String,key: String,total: int,out: Dictionary) -> Error:
	var file := FileAccess.open(name,FileAccess.READ)
	if not file: return FileAccess.get_open_error()
	var pack = file.get_var(false)
	file.close()
	if not pack is Dictionary or pack.get("generation")!=key or pack.get("version")!=1: return ERR_FILE_CORRUPT
	if not pack.get("size") is int or pack["size"]<1 or pack["size"]>MAX_FRAME: return ERR_FILE_CORRUPT
	if not pack.get("payload") is PackedByteArray or not pack.get("checksum") is PackedByteArray: return ERR_FILE_CORRUPT
	var suffix := name.get_file().trim_prefix(segment_prefix(key))
	if suffix!="open.zst" and suffix!=pack.checksum.hex_encode()+".zst": return ERR_FILE_CORRUPT
	if digest(pack.payload)!=pack.checksum: return ERR_FILE_CORRUPT
	var raw: PackedByteArray = pack.payload.decompress(pack["size"],FileAccess.COMPRESSION_ZSTD)
	if raw.size()!=pack["size"]: return ERR_FILE_CORRUPT
	var rows = bytes_to_var(raw)
	if rows is Dictionary:
		if not rows.get("ids") is PackedInt32Array or not rows.get("ticks") is PackedInt64Array: return ERR_FILE_CORRUPT
		if not rows.get("points") is PackedVector3Array or not rows.get("cells") is PackedInt32Array: return ERR_FILE_CORRUPT
		if not rows.get("causes") is PackedStringArray: return ERR_FILE_CORRUPT
		var count: int = rows.ids.size()
		if count<1 or count>total or rows.ticks.size()!=count or rows.points.size()!=count: return ERR_FILE_CORRUPT
		if rows.cells.size()!=2*count or rows.causes.size()!=count: return ERR_FILE_CORRUPT
		for i in count:
			var id: int = rows.ids[i]
			if id<1 or id>total: return ERR_FILE_CORRUPT
			var cell := Vector2i(rows.cells[i*2],rows.cells[i*2+1])
			var row := {"id":id,"tick":rows.ticks[i],"feet":rows.points[i],"cell":cell,"cause":rows.causes[i],"batch":true}
			if out.has(id) and out[id]!=row: return ERR_FILE_CORRUPT
			out[id] = row
		return OK
	if not rows is Array or rows.is_empty() or rows.size()>total: return ERR_FILE_CORRUPT
	for row in rows:
		if not row is Dictionary or not row.get("id") is int: return ERR_FILE_CORRUPT
		var id: int = row.id
		if id<1 or id>total or (out.has(id) and out[id]!=row): return ERR_FILE_CORRUPT
		out[id] = row
	return OK

func read_segments(path: String,key: String,total: int,out: Dictionary) -> Error:
	var directory := path+".deaths"
	if key.is_empty() or not DirAccess.dir_exists_absolute(directory): return OK
	var dir := DirAccess.open(directory)
	if not dir: return DirAccess.get_open_error()
	var prefix := segment_prefix(key)
	for name in dir.get_files():
		if not name.begins_with(prefix) or not name.ends_with(".zst"): continue
		var error := unpack_segment(directory.path_join(name),key,total,out)
		if error!=OK: return error
	return OK

func compact_tail(path: String,key: String,records: Array) -> Error:
	var directory := path+".deaths"
	var error := DirAccess.make_dir_recursive_absolute(directory)
	if error!=OK: return error
	# Slow trickles share one partial segment instead of producing one file
	# per interval. Never reopen sealed segments when folding in a new tail.
	var prefix := directory.path_join(segment_prefix(key))
	var partial := prefix+"open.zst"
	var has_partial := FileAccess.file_exists(partial)
	if has_partial:
		var merged := {}
		error = unpack_segment(partial,key,2147483647,merged)
		if error!=OK: return error
		for row in records:
			if merged.has(row.id) and merged[row.id]!=row: return ERR_FILE_CORRUPT
			merged[row.id] = row
		records = merged.values()
	var raw := encode_tail(records)
	if raw.is_empty() or raw.size()>MAX_FRAME: return ERR_INVALID_DATA
	var payload := raw.compress(FileAccess.COMPRESSION_ZSTD)
	if payload.is_empty(): return ERR_INVALID_DATA
	var checksum := digest(payload)
	var pack := {"generation":key,"version":1,"size":raw.size(),"checksum":checksum,"payload":payload}
	var name := partial if records.size()<MERGE_RECORDS else prefix+checksum.hex_encode()+".zst"
	error = atomic_write(name,pack,true)
	if error!=OK: return error
	# A crash between publication and cleanup leaves identical copies. Replay
	# accepts matching IDs only. Never delete a source before durable publish.
	journal.close_log()
	var wal := log_path(path,key)
	if FileAccess.file_exists(wal):
		error = DirAccess.remove_absolute(wal)
		if error!=OK: return error
	if has_partial and name!=partial: DirAccess.remove_absolute(partial)
	retire_pages(path,false)
	return OK

func finish_merge() -> Error:
	if not compactor.is_started(): return OK
	var error: Error = compactor.wait_to_finish()
	if error==OK:
		tail = []
		tail_pages = 0
		pending_deaths = []
		stop_pump()
	else:
		push_warning("Wildlife log retained: "+error_string(error))
	return error

func maintain(path: String,tick: int) -> void:
	if compactor.is_started():
		if compactor.is_alive(): return
		finish_merge()
	if tail.is_empty() or journal_failed or tick<retry_merge: return
	if tail.size()<MERGE_RECORDS and tail_pages<MERGE_PAGES and tick<merge_at: return
	if death_writer.is_alive(): return
	finish_deaths()
	retry_merge = tick+60
	var error := compactor.start(compact_tail.bind(path,generation,tail),Thread.PRIORITY_LOW)
	if error==OK: merge_at = tick+MERGE_INTERVAL
	else: push_warning("Wildlife compactor: "+error_string(error))

# Legacy single-kill pages remain readable. New deaths share one immutable
# batch per frame, independently of the periodic delta writer.
const PAGE_SHIFT := 5
const PAGE_SIZE := 1 << PAGE_SHIFT
var next_batch := 0
var death_writer := Thread.new()
var pending_deaths := []
var writing_deaths := []
var death_path := ""
var retry_at := 0

func enqueue_death(path: String, death: Dictionary) -> void:
	if pending_deaths.is_empty() and writing_deaths.is_empty():
		death_path = path
		var tree := Engine.get_main_loop() as SceneTree
		if not tree.process_frame.is_connected(pump_deaths):
			tree.process_frame.connect(pump_deaths)
	# Flat records contain only values. Never expose the worker's copy to gameplay.
	var snapshot := death.duplicate()
	tail.append(snapshot)
	pending_deaths.append(snapshot)

static func write_batch(path: String,key: String,number: int,records: Array) -> Error:
	var directory := path+".deaths"
	var error := DirAccess.make_dir_recursive_absolute(directory)
	if error!=OK: return error
	var file := directory.path_join("batch_%d.bin"%number)
	return atomic_write(file,{"generation":key,"records":records})

func finish_deaths() -> Error:
	if not death_writer.is_started(): return OK
	var error: Error = death_writer.wait_to_finish()
	if error==OK:
		next_batch += 1
		tail_pages += 1
	else:
		writing_deaths.append_array(pending_deaths)
		pending_deaths = writing_deaths
	writing_deaths = []
	return error

func submit_deaths() -> Error:
	if pending_deaths.is_empty(): return OK
	var job := write_batch.bind(death_path,generation,next_batch,pending_deaths)
	var error := death_writer.start(job,Thread.PRIORITY_LOW)
	if error==OK:
		writing_deaths = pending_deaths
		pending_deaths = []
	return error

func stop_pump() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree.process_frame.is_connected(pump_deaths):
		tree.process_frame.disconnect(pump_deaths)
	retry_at = 0

func pump_deaths() -> void:
	if compactor.is_started(): return
	if death_writer.is_alive() or Time.get_ticks_msec()<retry_at: return
	var error := finish_deaths()
	if error==OK: error = submit_deaths()
	if error!=OK:
		retry_at = Time.get_ticks_msec()+1000
		push_warning("Wildlife deaths pending, retrying: "+error_string(error))
	elif writing_deaths.is_empty():
		stop_pump()

# Explicit durability barrier for loading, manual saves and independent readers.
func flush_deaths() -> Error:
	finish_merge()
	var error := finish_deaths()
	if error==OK: error = submit_deaths()
	if error==OK: error = finish_deaths()
	if error==OK: stop_pump()
	return error

func read_deaths(path: String,key: String,total: int,out: Dictionary) -> Error:
	var directory := path+".deaths"
	if key.is_empty() or not DirAccess.dir_exists_absolute(directory): return OK
	var dir := DirAccess.open(directory)
	if not dir: return DirAccess.get_open_error()
	for name in dir.get_files():
		if not name.ends_with(".bin"): continue
		var file := FileAccess.open(directory.path_join(name),FileAccess.READ)
		if not file: return FileAccess.get_open_error()
		var page = file.get_var(false)
		file.close()
		if not page is Dictionary or not page.get("generation") is String: return ERR_FILE_CORRUPT
		if page.generation!=key: continue
		var batch := name.begins_with("batch_") and name.get_basename().trim_prefix("batch_").is_valid_int()
		if batch: next_batch = maxi(next_batch,name.get_basename().trim_prefix("batch_").to_int()+1)
		if not page.get("records") is Array or page.records.is_empty() or page.records.size()>(total if batch else PAGE_SIZE): return ERR_FILE_CORRUPT
		for death in page.records:
			if not death is Dictionary or not death.get("id") is int: return ERR_FILE_CORRUPT
			var id: int = death.id
			if not batch and name!="%d.bin"%((id-1)>>PAGE_SHIFT): return ERR_FILE_CORRUPT
			if death.get("batch",false)!=batch or id<1 or id>total or out.has(id): return ERR_FILE_CORRUPT
			out[id] = death
	return OK

func retire_pages(path: String,segments := true) -> void:
	# The new generation is already committed, so interrupted cleanup is safe.
	var dir := DirAccess.open(path+".deaths")
	if not dir: return
	for name in dir.get_files():
		if segments and name.begins_with("segment_") and name.ends_with(".zst"): dir.remove(name)
		if name.ends_with(".bin") and name.get_basename().trim_prefix("batch_").is_valid_int(): dir.remove(name)

