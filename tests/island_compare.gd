extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var scenes := []
	for i in 2:
		var demo = preload("res://integrated_test.tscn").instantiate()
		demo.count = 256
		root.add_child(demo)
		demo.set_process(false)
		scenes.append(demo)
	var times := [[],[]]
	var worst := 0.0
	var mismatches := 0
	var contacts := [0,0]
	var max_tick := 0
	var first := 0
	for t in 240:
		var rows := []
		var states := []
		for i in 2:
			var demo = scenes[i]
			demo.step = t
			var cmd: Dictionary = demo.controls()
			cmd._global = i==0
			cmd._trace = true
			var begin := Time.get_ticks_usec()
			if not demo.geo.advance_world(cmd):
				quit(1)
				return
			times[i].append(Time.get_ticks_usec()-begin)
			rows.append(demo.geo.world.snapshots())
			states.append(demo.geo.world.state())
			contacts[i] += states[i].pairs.size()/2
		if states[0].pairs!=states[1].pairs:
			mismatches += 1
			if first==0: first=t+1
		var diff := maxf(absf(states[0].x-states[1].x),absf(states[0].z-states[1].z))
		if states[0].support!=states[1].support or states[0].feet.y!=states[1].feet.y or rows[0].size()!=256 or rows[1].size()!=256:
			quit(1)
			return
		for j in 256:
			var a: Dictionary = rows[0][j]
			var b: Dictionary = rows[1][j]
			if a.id!=b.id or a.tick!=t+1 or b.tick!=t+1 or a.error!="" or b.error!="":
				quit(1)
				return
			for k in ["x","y","z","yaw","left","right"]:
				diff=maxf(diff,absf(a[k]-b[k]))
		if diff>worst:
			worst=diff
			max_tick=t+1
	for i in 2:
		times[i].sort()
		print("trace solver global=",i==0," median_us=",times[i][119]," p95_us=",times[i][227])
	print("max component error %.14f tick %d contacts %s different ticks %d first %d" % [worst,max_tick,contacts,mismatches,first])
	quit(int(worst>1e-7 or mismatches>0))
