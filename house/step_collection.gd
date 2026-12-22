extends SceneTree

func trip(start: float, goal: float) -> bool:
	var space := TerrainSpace.new()
	var code := FileAccess.get_file_as_bytes("res://build/native/collect.wasm")
	if not space.add_wall(10,Rect2(-4,-1,8,5),start-.2,start):
		return false
	if not space.add_wall(11,Rect2(-4,-6,8,5),goal-.2,goal):
		return false
	var box := Rect2(-.15,-3.55,.3,.3)
	if not space.add_resource(20,box,.5,2,1,goal+3.2) or not space.add_resource(21,box,.5,1,1,goal):
		return false
	if not space.add_program(1,code,Vector2.ZERO,true,start,.32,.18).is_empty():
		return false
	var picked := false
	var row: Dictionary
	for i in 3600:
		space.step_programs()
		row = space.snapshots()[0]
		if row.held == 20 or not row.error.is_empty():
			return false
		if row.held == 21 and not picked:
			if not is_equal_approx(row.y,goal):
				return false
			picked = true
		if row.finished:
			print("home=",start," pickup=",goal," returned=",row.y," delivered=",row.delivered)
			return picked and row.delivered == 1 and is_equal_approx(row.y,start)
	push_error(str(row))
	return false

func _initialize():
	quit(0 if trip(0,.16) and trip(.16,0) else 1)
