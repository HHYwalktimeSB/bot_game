extends SceneTree

# Run with the same scene flags on both builds. Include every tick, even if
# transient differences would disappear by the end of the replay.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var demo = preload("res://integrated_test.tscn").instantiate()
	demo.count = 256
	root.add_child(demo)
	demo.set_process(false)
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	var contacts := 0
	var capped := 0
	var profiled := OS.get_cmdline_user_args().has("--profile")
	for tick in 240:
		demo.step = tick
		var cmd: Dictionary = demo.controls()
		# This harness bypasses the demo's process loop.
		if demo.global_solver: cmd._global = true
		cmd._trace = true
		cmd._profile = profiled
		if not demo.geo.advance_world(cmd):
			quit(1)
			return
		if profiled:
			var p: Dictionary = demo.geo.world.step_profile()
			# In the single-slice mixed fixture each completed island has
			# one final search without a contact. A deficit means exhaustion.
			if demo.mixed and p.get("capped",int(p.passes-p.contacts < p.islands))>0: capped += 1
			if absf(p.search-p.search_bulk-p.search_batch-p.search_local-p.search_scan)>.001 or \
					p.vm_join<0 or p.vm_owner_wait<p.vm_join or p.vm_owner_wait>p.vm_batch or \
					p.vm_batch>p.vm or p.vm_tail_mean<0 or p.vm_span_mean>p.vm_batch:
				push_error("Inconsistent step profile at tick %d"%tick)
				quit(1)
				return
		var state: Dictionary = demo.geo.world.state()
		var rows: Array = demo.geo.world.snapshots()
		if rows.size() != demo.count or state.tick != tick + 1:
			quit(1)
			return
		for row in rows:
			if row.tick != tick + 1 or row.error != "":
				quit(1)
				return
		contacts += state.pairs.size() / 2
		digest.update(var_to_bytes(state))
		digest.update(var_to_bytes(rows))
	if demo.mixed and profiled: print("capped_steps=",capped)
	print("contacts=", contacts, " sha256=", digest.finish().hex_encode())
	quit()
