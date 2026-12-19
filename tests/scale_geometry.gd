extends SceneTree
# Same 128 independent corridors for every cache and edit policy.
const Stream = preload("res://chunk_physics.gd")
const Geometry = preload("res://city_geometry.gd")
const N := 2048
const TICKS := 840
var stream := Stream.new()
var geo := Geometry.new(stream)
var seams: Array[Vector2] = []
var edits := 0
var rows: Array[Dictionary] = []

func setup() -> bool:
	var slot := "user://scale311/%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
	if not stream.configure_world(42,slot) or stream.size_m!=64 or stream.side!=8000:
		return false
	var home: Vector2 = stream.city_layout.districts[stream.city_layout.starter].center
	if not geo.spawn_player(Vector3(home.x,0,home.y)):
		return false
	var bytes := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	for j in 400:
		var p := Vector2(-3648+384*(j%20),-3616+384*floori(j/20.0))
		var hit := geo.cast(p,Vector2.ZERO,27)
		if not hit.ready or hit.has("id") or p.distance_to(home)<100:
			continue
		var group := seams.size()
		seams.append(p)
		for k in 16:
			var id := group*16+k+1
			var start := p+Vector2((k-7.5)*2,0.5+(group%32)*0.49)
			if not geo.world.add_program(id,bytes,start,false).is_empty():
				return false
			geo.world.radio(id,1000,1000)
		if seams.size()==128:
			break
	# Drop all unpinned placement queries before the cold first step.
	geo.world.trim(0,0,0)
	return seams.size()==128

func advance(i: int) -> bool:
	var before := geo.world.cache_stats()
	var begin := Time.get_ticks_usec()
	for j in edits:
		var plan := {}
		if i%2==0:
			plan = {"kind":"物流仓库","footprint":Rect2(seams[j]+Vector2(22,-1),Vector2(2,2)),"size":Vector3(2,4,2)}
		if not stream.stage_geometry(Vector3i(524288,j,1),plan,i):
			return false
	var staged := Time.get_ticks_usec()
	if edits>0 and (stream.commit_geometry()!=OK or geo.revision!=i+1):
		return false
	var committed := Time.get_ticks_usec()
	if not geo.advance_world({"_profile":true}):
		return false
	var end := Time.get_ticks_usec()
	var after := geo.world.cache_stats()
	var row := geo.timings.duplicate()
	row.stage = staged-begin
	row.commit = committed-staged
	row.total = end-begin
	row.loads = after.loads-before.loads
	row.evictions = after.evictions-before.evictions
	row.resident = after.cells
	row.payload = after.bytes
	rows.append(row)
	if edits>0:
		for j in edits:
			var hit := geo.world.cast(seams[j]+Vector2(23,0),Vector2.ZERO,0,0,0,1)
			if hit.has("id") != (i%2==0):
				return false
	if (i+1)%60==0:
		var fleet := geo.world.snapshots()
		if fleet.size()!=N or geo.world.state().tick!=i+1:
			return false
		for r in fleet:
			if r.tick!=i+1 or not r.error.is_empty() or absf(r.left)+absf(r.right)<.001:
				return false
	return true

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg=="--no-prefetch":
			geo.prefetch_limit=0
		if arg=="--fixed":
			geo.adaptive_cache=false
		if arg=="--roomy":
			geo.high_water=384
			geo.low_water=320
		if arg.begins_with("--edits="):
			edits=arg.get_slice("=",1).to_int()
	var ok := edits in [0,1,32] and setup()
	var warm := {"batches":0,"us":0,"max_us":0,"loads":0}
	if ok and OS.get_cmdline_user_args().has("--warmup"):
		var before := geo.world.cache_stats()
		var result := "Pending"
		while result=="Pending" and warm.batches<128:
			var start := Time.get_ticks_usec()
			result=geo.warm_spawn(8)
			var elapsed := Time.get_ticks_usec()-start
			warm.batches+=1
			warm.us+=elapsed
			warm.max_us=maxi(warm.max_us,elapsed)
			var stats := geo.world.cache_stats()
			if stats.loads-before.loads>8 or stats.bytes>geo.budget_bytes or geo.world.state().tick!=0:
				ok=false
				break
			warm.loads+=stats.loads-before.loads
			before=stats
		ok=ok and result=="Ready" and warm.loads>=128
	for i in TICKS:
		if not ok or not advance(i):
			ok=false
			break
	if ok:
		var crossed := 0
		var positions := geo.world.program_positions()
		for i in N:
			if positions[i].y<seams[i>>4].y:
				crossed+=1
		var stats := {}
		var over := 0
		var prefetched := 0
		var on_demand := 0
		for row in rows:
			over+=int(row.total>1000000./60)
			prefetched+=int(row.prefetched)
			on_demand+=int(row.loads)-int(row.prefetched)
			if row.payload>geo.budget_bytes or row.prefetched>geo.prefetch_limit:
				ok=false
		for key in rows[0]:
			var values := []
			for row in rows:
				values.append(row[key])
			values.sort()
			stats[key]=[snappedf(values.reduce(func(a,b):return a+b,0.0)/TICKS,.01),
				values[ceili(TICKS*.95)-1],values[ceili(TICKS*.99)-1],values.back()]
		ok=ok and crossed==N and rows[0].loads+warm.loads>=128
		print(JSON.stringify({"ok":ok,"ticks":TICKS,"robots":N,"edits":edits,"crossed":crossed,
			"high":geo.high_water,"first":rows[0],"stats":stats,"over":over,"revision":geo.revision,
			"prefetched":prefetched,"on_demand":on_demand,"adaptive":geo.adaptive_cache,
			"warmup":warm,
			"vm":geo.world.vm_stats(),"final":var_to_bytes(geo.world.snapshots()).hex_encode().sha256_text()}))
	else:
		push_error("stress failed at %d, status %s"%[rows.size(),geo.status])
	stream.free()
	quit(int(not ok))
