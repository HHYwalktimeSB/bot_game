extends Node3D

# Fixed-FPS benchmark runs faster/slower than wall time. Keep the same
# 5/15/45-second eviction policy relative to the simulated travel distance.
class BenchStream extends "res://chunk_physics.gd":
	func refresh(_now: float) -> void:
		super.refresh(_tick / 60.0)

var stream := BenchStream.new()
var fleet := []
var heavy := false
var count := 50
var duration := 600
var start := -1
var frame := 0
var previous := 0
var samples := []
var windows := []
var late := 0
var evictions := 0
var waits := 0
var moving := 0
var turns := 0
var peak_pending := 0
var peak_cells := 0
var home: Vector2
var player := Node3D.new()
var rng := RandomNumberGenerator.new()
var payload := 0
var peak_payload := 0
var started := Time.get_ticks_usec()

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 3:
		count = int(args[0])
		heavy = args[1] == "heavy"
		duration = int(args[2])
	rng.seed = 42
	add_child(stream)
	if not stream.configure_world(42,"res://build/fleet"):
		get_tree().quit(1)
		return
	stream.level_changed.connect(func(_cell, _old, level):
		if level == 0:
			evictions += 1
	)
	var layout := stream.city_layout
	home = layout.districts[layout.starter].center
	add_child(player)
	player.position = xyz(home)
	stream.track(player,"player")
	stream.production.install(stream.cell_at(player.position))
	$Camera.position = player.position + Vector3(0,400,145.59)
	for i in count:
		var line: Dictionary
		var route := i%5 < 2
		if route:
			line = layout.highways[(i/5*2+i%5)%layout.highways.size()]
		else:
			var town: Dictionary = layout.districts[layout.starter if i%5==2 else (i/5*2+i%5-3)%layout.districts.size()]
			line = town.streets[rng.randi_range(0,town.streets.size()-1)]
		var b := CharacterBody3D.new()
		b.collision_layer = 2
		b.collision_mask = 1
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(1.2,1,1.2)
		col.shape = shape
		b.add_child(col)
		var v := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = shape.size
		v.mesh = mesh
		b.add_child(v)
		add_child(b)
		b.position = xyz(line.a.lerp(line.b,rng.randf()))
		stream.track(b,"robot")
		fleet.append({"body":b,"line":line,"forward":rng.randf()>0.5,"speed":rng.randf_range(18,28) if route else rng.randf_range(3,7),"route":route,"distance":0.0})
	print("DEVICE ", OS.get_processor_name()," / ",RenderingServer.get_video_adapter_name()," cities=",layout.districts.size())

func xyz(p: Vector2) -> Vector3:
	return Vector3(p.x,0.5,p.y)

func decorate(cell: Vector2i, tile: StaticBody3D) -> void:
	tile.set_meta("processed",true)
	var data: Dictionary = stream.active[cell].data
	if heavy:
		var bytes := PackedByteArray()
		bytes.resize(32768+131072*data.buildings.size())
		bytes.fill(73)
		tile.set_meta("extra",bytes)
		payload += bytes.size()
		peak_payload = maxi(peak_payload,payload)
		tile.tree_exiting.connect(release.bind(bytes.size()))
		for plan in data.buildings:
			var rect: Rect2 = plan.part
			for j in 6:
				var col := CollisionShape3D.new()
				var shape := BoxShape3D.new()
				shape.size = Vector3(rect.size.x/8,0.6,rect.size.y/3)
				col.shape = shape
				var p := rect.position + rect.size*Vector2((j+1)/7.0,0.5)
				col.position = Vector3(p.x,plan.size.y+0.3,p.y)-tile.global_position
				tile.add_child(col)
	var offset := (cell-stream.cell_at(player.position)).abs()
	if maxi(offset.x,offset.y)<=3:
		var view := preload("res://city_view.gd").new()
		tile.add_child(view)
		view.build(data)
		if heavy:
			for plan in data.buildings:
				for j in 12:
					var rect: Rect2 = plan.part
					var p := rect.position+rect.size*Vector2((j%4+0.5)/4.0,(j/4+0.5)/3.0)
					view.block(Rect2(p,rect.size*0.08),plan.size.y,0.75,Color.GRAY)

func release(n: int) -> void:
	payload -= n

func _physics_process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	frame += 1
	stream.production.tick(frame,frame*0.8)
	for cell in stream.floors:
		var tile: StaticBody3D = stream.floors[cell]
		if not tile.has_meta("processed"):
			decorate(cell,tile)
	if start < 0:
		if frame > 5 and stream.pending.is_empty():
			start = frame+60
		return
	if frame == start:
		print("WARM ",(now-started)/1000.0)
	if frame > start:
		samples.append((now-previous)/1000.0)
		late += int(now-previous>16667)
		if samples.size()%900==0:
			var window := samples.slice(samples.size()-900)
			window.sort()
			windows.append([samples.size()/60,window[855],stream.active.size(),stream.floors.size(),evictions])
	if samples.size()>=duration:
		report()
		return
	previous = now
	peak_pending = maxi(peak_pending,stream.pending.size())
	peak_cells = maxi(peak_cells,stream.active.size())
	var space := get_world_3d().direct_space_state
	for i in fleet.size():
		var unit: Dictionary = fleet[i]
		var b: CharacterBody3D = unit.body
		var goal := xyz(unit.line.b if unit.forward else unit.line.a)
		var diff := goal-b.position
		diff.y = 0
		if diff.length()<1:
			unit.forward = not unit.forward
			if unit.route:
				turns += 1
		var before := b.position
		var ok := stream.advance(b,diff.normalized()*unit.speed+Vector3.DOWN,delta,0.6)
		if frame >= start:
			var distance := before.distance_to(b.position)
			unit.distance += distance
			moving += int(distance>0.001)
			waits += int(not ok)
		if heavy and (i+frame)%6==0:
			var ray := PhysicsRayQueryParameters3D.create(b.position,b.position,1)
			for j in 16:
				ray.to = b.position + Vector3.FORWARD.rotated(Vector3.UP,j*TAU/16)*32
				space.intersect_ray(ray)

func report() -> void:
	samples.sort()
	var total := 0.0
	for x in samples:
		total += x
	var idle := fleet.filter(func(u): return u.distance<1).size()
	var n := maxf(1,count*duration)
	print("RESULT ", JSON.stringify({"windows":windows,"late_pct":100.0*late/duration,"evictions":evictions,"bots":count,"heavy":heavy,"frames":duration,"mean":total/duration,"p95":samples[int(duration*0.95)],"p99":samples[int(duration*0.99)],"max":samples.back(),"cells":peak_cells,"floors":stream.floors.size(),"pending":peak_pending,"waiting_pct":100*waits/n,"moving_pct":100*moving/n,"idle":idle,"turns":turns,"extra_MiB":peak_payload/1048576.0}))
	set_physics_process(false)
	get_tree().quit()

