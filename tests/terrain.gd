extends SceneTree
const Layout = preload("res://terrain_layout.gd")

func _initialize() -> void:
	var space := TerrainSpace.new()
	var ok := Layout.generate(space) and traverse(space)
	print("M2a geometry and movement ", ok)
	quit(0 if ok else 1)

func traverse(space: TerrainSpace) -> bool:
	if not space.spawn(Vector3(-2,0,0)):
		printerr(space.state())
		return false
	for i in 60:
		space.tick(Vector2(3.6,0))
	if not space.vault(Vector2.RIGHT):
		printerr(space.state())
		return false
	for i in 80:
		space.tick(Vector2.ZERO)
	if space.state().support != -1 or space.state().feet.x < 2:
		printerr(space.state())
		return false
	for i in 24:
		space.tick(Vector2(3.6,0))
	if not space.attach(30):
		printerr(space.state())
		return false
	for i in 70:
		space.tick(Vector2.ZERO,1)
	if space.state().support != 11 or space.state().depth != 0:
		printerr(space.state())
		return false
	for i in 130:
		space.tick(Vector2(3.6,0))
	if space.state().support != 14:
		printerr(space.state())
		return false
	if not space.spawn(Vector3(8,-1,-4)):
		printerr(space.state())
		return false
	for i in 80:
		space.tick(Vector2(0,3))
	if not is_equal_approx(space.state().depth,0.45) or space.state().support != -1:
		printerr(space.state())
		return false
	if not space.jump():
		printerr(space.state())
		return false
	var high := -1.0
	for i in 60:
		space.tick(Vector2.ZERO)
		high = maxf(high,space.state().feet.y)
	return is_equal_approx(high, -0.45) and space.state().support == -1

