extends SceneTree
const District = preload("res://house/district.gd")
const ROUTE = [Vector3(1,0,-2.5),Vector3(1,1.6,-6.8),
	Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5)]
var changes := 0

func leg(space: TerrainSpace, goal: Vector3) -> bool:
	var row: Dictionary = space.snapshots()[0]
	var initial: float = row.y
	for i in 900:
		var d := Vector2(goal.x-row.x,goal.z-row.z)
		var angle := wrapf(atan2(-d.x,-d.y)-row.yaw,-PI,PI)
		var turn := clampi(roundi(angle*1700),-700,700)
		var speed := clampi(roundi(d.length()*2400),0,900) if absf(angle)<.12 else 0
		if d.length()<.035:
			speed = 0
			turn = 0
			if absf(row.left)+absf(row.right)<.001:
				print("Reached ",goal," actual y=",row.y)
				return absf(row.y-goal.y)<.001
		space.radio(1,speed-turn,speed+turn)
		space.step_programs()
		var prev: float = row.y
		row = space.snapshots()[0]
		var dy: float = row.y-prev
		if absf(dy)>.001:
			changes += 1
			if absf(absf(dy)-.16)>.001 or dy*(goal.y-initial)<=0:
				push_error(str(row))
				return false
	push_error(str(row))
	return false

func run(district) -> bool:
	if not district.prepare(1):
		return false
	district.transforms[0] = Transform3D.IDENTITY
	if not district.publish(1):
		return false
	var space: TerrainSpace = district.space
	var drive := FileAccess.get_file_as_bytes("res://build/native/drive.wasm")
	if not space.add_program(1,drive,Vector2(1,-2.5),false,0,.32,.18).is_empty():
		return false
	for i in [1,2,3,2,1,0]:
		if not leg(space,ROUTE[i]):
			return false
	print("Stair height changes: ",changes)
	return changes == 40

func _initialize():
	var district := District.new()
	var ok := run(district)
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if ok else 1)
