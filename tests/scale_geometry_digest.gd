extends "res://tests/scale_geometry.gd"

# Run independently from timing. Cover all intermediate states at the seams.
func _initialize() -> void:
	var ok := setup()
	if OS.get_cmdline_user_args().has("--edits=32"):
		edits=32
		geo.high_water=384
		geo.low_water=320
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	for i in TICKS:
		if not ok or not (advance(i) if edits else geo.advance_world({"_trace":true})):
			ok=false
			break
		var state := geo.world.state()
		var fleet := geo.world.snapshots()
		if state.tick!=i+1 or fleet.size()!=N:
			ok=false
			break
		for row in fleet:
			if row.tick!=i+1 or not row.error.is_empty():
				ok=false
				break
		digest.update(var_to_bytes(state))
		digest.update(var_to_bytes(fleet))
	if ok:
		print("ticks=",TICKS," sha256=",digest.finish().hex_encode())
	stream.free()
	quit(int(not ok))
