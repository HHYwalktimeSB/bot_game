extends RefCounted

# Prototype depth/proximity head. Only return visible samples within reach,
# without object IDs, geometry lists or floor labels.
const CELL := .25
const RANGE := 2.5
const RADIUS := .32
const STEP := .18

var rng := RandomNumberGenerator.new()
var noisy := false

func scan(space: TerrainSpace, estimate: Vector3) -> PackedVector3Array:
	var pos := estimate
	var heading_error := 0.0
	if noisy:
		# Only the simulated sensor uses the physical origin for ray casting.
		var body: Dictionary = space.snapshots()[0]
		pos = Vector3(body.x,body.y,body.z)
		heading_error = space.localization(1).yaw-body.yaw
	var points := PackedVector3Array()
	var eye := pos+Vector3.UP*.98
	var center := Vector2(pos.x,pos.z).snapped(Vector2.ONE*CELL)
	var n := int(RANGE/CELL)
	for i in range(-n,n+1):
		for j in range(-n,n+1):
			var p := center+Vector2(i,j)*CELL
			if p.distance_to(Vector2(pos.x,pos.z))>RANGE:
				continue
			var origin := Vector3(p.x,eye.y,p.y)
			var depth := space.cast_static_3d(origin,Vector3.DOWN*1.85,0)
			if not depth.get("id",0) or depth.time<.05:
				continue
			var ground: Vector3 = origin-Vector3.UP*(depth.time*1.85)
			var ray := ground+Vector3.UP*.005-eye
			if space.cast_static_3d(eye,ray,0).get("id",0):
				continue
			# A wheel can already touch the following riser. Measure the
			# highest solid inside the footprint, then require headroom.
			var y := snappedf(ground.y,.001)
			# Reject narrow fence tops and isolated edges. The centre and
			# lateral samples must all find support within one step.
			var stable := true
			for offset in [Vector3.LEFT,Vector3.RIGHT,Vector3.FORWARD,Vector3.BACK]:
				var probe: Vector3 = ground+offset*.10+Vector3.UP*(STEP+.005)
				if not space.cast_static_3d(probe,Vector3.DOWN*(2*STEP+.01),0).get("id",0):
					stable = false
					break
			if not stable:
				continue
			var hi := y+2*STEP
			if not space.cast(p,Vector2.ZERO,RADIUS,1,hi,y+1).is_empty():
				continue
			if not space.cast(p,Vector2.ZERO,RADIUS,1,y+.001,hi).is_empty():
				for k in 11:
					var mid := (y+hi)*.5
					if space.cast(p,Vector2.ZERO,RADIUS,1,mid,hi+.001).is_empty():
						hi = mid
					else:
						y = mid
				y = snappedf(y,.001)
			if not space.cast(p,Vector2.ZERO,RADIUS+.055,1,y+STEP,y+1).is_empty():
				continue
			var sample := Vector3(p.x,y,p.y)
			if noisy:
				var errors := [rng.randf_range(-.008,.008),rng.randf_range(-.008,.008),rng.randf_range(-.008,.008)]
				errors.sort()
				sample = estimate+(sample-pos).rotated(Vector3.UP,heading_error)
				sample.y += errors[1]
				sample.x += rng.randf_range(-.01,.01)
				sample.z += rng.randf_range(-.01,.01)
			points.append(sample)
	return points
