extends SceneTree

const Layout = preload("res://wasteland_layout.gd")

func _initialize() -> void:
	for s in range(1000):
		if not valid(s):
			push_error("Invalid seed %d" % s)
			quit(1)
			return
	print("1000 layouts passed")
	quit()

func valid(s: int) -> bool:
	var plans := Layout.generate(s)
	if plans != Layout.generate(s):
		return false
	var occupied: Array[Rect2] = []
	var stations := 0
	for p in plans:
		var size := Vector2(p.size.x, p.size.z)
		if p.turns % 2:
			size = Vector2(size.y, size.x)
		var rect := Rect2(Vector2(p.origin.x, p.origin.z) - size / 2, size)
		for other in occupied:
			if rect.intersects(other):
				return false
		occupied.append(rect)
		for i in range(-2, 3):
			var edge := i * Layout.STEP - Layout.ROAD / 2
			if rect.intersects(Rect2(edge, -80, Layout.ROAD, 160)) or rect.intersects(Rect2(-80, edge, 160, Layout.ROAD)):
				return false
		if p.kind == "逃生站":
			stations += 1
			var route: float = absf(p.entrance.x) + absf(p.entrance.z)
			if route < Layout.RADIUS * 0.3 or route > Layout.RADIUS * 0.6:
				return false
	return stations == 1 and occupied.size() == 16
