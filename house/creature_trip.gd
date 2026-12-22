extends RefCounted

# One replaceable event per creature. Times are absolute simulation ticks.
# The route doubles as a position query index while no physics cells exist.
var serial := 0
var due := -1
var expires := -1
var points := PackedVector3Array()
var times := PackedInt64Array()
var heard := []
var holding := false

func cancel() -> void:
	serial += 1
	due = -1
	points.clear()
	times.clear()
	holding = false

func schedule(start: Vector3, route: PackedVector3Array, now: int, speed: float) -> void:
	cancel()
	points.append(start)
	times.append(now)
	for p in route:
		var prev := points[-1]
		if p.is_equal_approx(prev): continue
		points.append(p)
		times.append(times[-1]+maxi(1,ceili(prev.distance_to(p)*60./speed)))
	due = times[-1]

func sample(now: int) -> Vector3:
	var i := times.bsearch(now)
	if i == 0: return points[0]
	if i >= times.size(): return points[-1]
	var t := float(now-times[i-1])/(times[i]-times[i-1])
	var p := points[i-1].lerp(points[i],t)
	# Keep the body above the riser until it has left the higher tread.
	if t < 1.: p.y = maxf(points[i-1].y,points[i].y)
	return p

func snapshot() -> Dictionary:
	return {"serial":serial,"due":due,"expires":expires,"points":points,
		"times":times,"heard":heard,"holding":holding}

func restore(data: Dictionary) -> bool:
	if not data.get("points") is PackedVector3Array or not data.get("times") is PackedInt64Array: return false
	if data.points.size()!=data.times.size() or not data.get("heard") is Array: return false
	if not data.get("serial") is int or not data.get("due") is int or not data.get("expires") is int or not data.get("holding") is bool: return false
	for i in data.times.size():
		if not data.points[i].is_finite() or (i>0 and data.times[i]<=data.times[i-1]): return false
	if data.times.size() and data.times[-1]!=data.due: return false
	serial = data.serial
	due = data.due
	expires = data.expires
	points = data.points
	times = data.times
	heard = data.heard
	holding = data.holding
	return true
