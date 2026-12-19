extends Node2D


var body := FlatMotion.new()
var vm := RobotVM.new()
const WALLS := [Rect2(-4,-4,8,0.1), Rect2(4,-4,0.1,8), Rect2(-4,4,8,0.1), Rect2(-4,-4,0.1,8)]
var view: Node2D
var tape: Array
var verify := false

func _ready() -> void:
	verify = "--verify-motion" in OS.get_cmdline_user_args()
	if verify:
		var data = JSON.parse_string(FileAccess.get_file_as_string("res://build/motion.json"))
		if not data or not data.drive or not data.collection or not data.accelerated:
			get_tree().quit(1)
			return
		tape = [data.drive, data.collection, data.accelerated]
		body.instantaneous = true
	else:
		var error := vm.start(FileAccess.get_file_as_bytes("res://bin/drive.wasm"), false, false)
		if not error.is_empty():
			push_error(error)
			get_tree().quit(1)
			return
		body.configure_push("--push" in OS.get_cmdline_user_args())
		body.add_robot(2, Vector2(0, -2), 1)
		for i in WALLS.size():
			body.add_wall(10 + i, WALLS[i])
	rebuild()

func rebuild() -> void:
	if view:
		view.free()
	view = Node2D.new()
	add_child(view)
	view.draw.connect(draw_bot)
	publish()

func _draw() -> void:
	if verify:
		return
	var center := get_viewport_rect().size / 2
	for wall in WALLS:
		draw_rect(Rect2(center + wall.position * 50, wall.size * 50), Color.SLATE_GRAY)
	draw_circle(center + body.position_of(2) * 50, body.radius * 50, Color.ORANGE)

func draw_bot() -> void:
	view.draw_circle(Vector2.ZERO, body.radius * 50, Color.TEAL)
	view.draw_line(Vector2.ZERO, Vector2.UP * 40, Color.WHITE, 5)

func publish() -> void:
	view.position = get_viewport_rect().size / 2 + Vector2(body.x, body.z) * 50
	view.rotation = -body.yaw

func _physics_process(_delta: float) -> void:
	if not verify:
		var axes := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		var left := roundi(clampf(-axes.y + axes.x, -1, 1) * 1000)
		var right := roundi(clampf(-axes.y - axes.x, -1, 1) * 1000)
		var reply := vm.request("tick %d %d" % [left, right]).split(" ")
		if reply.size() != 2 or not reply[0].is_valid_int() or not reply[1].is_valid_int():
			push_error(" ".join(reply))
			set_physics_process(false)
			return
		body.command(float(reply[0]), float(reply[1]))
		queue_redraw()
		body.advance()
		publish()
		return
	var row: Array = tape[0][body.tick]
	var fields := String(row[2]).split(" ")
	if fields.size() >= 2:
		body.command(float(fields[0]), float(fields[1]))
	body.advance(fields.size() == 1)
	if body.tick == 60:
		rebuild()
	publish()
	var matched: bool = row[0] == body.tick - 1 and absf(body.x - row[3]) <= 1e-8
	matched = matched and absf(body.z - row[4]) <= 1e-8 and absf(body.yaw - row[5]) <= 1e-8
	if not body.instantaneous:
		matched = matched and absf(body.left - row[7]) <= 1e-8 and absf(body.right - row[8]) <= 1e-8
	if not matched:
		printerr("Motion mismatch at ", row[0])
		get_tree().quit(1)
		return
	if body.tick == tape[0].size():
		print("Matched ticks ", body.tick)
		tape.pop_front()
		if tape.is_empty():
			set_physics_process(false)
			get_tree().quit()
		else:
			body = FlatMotion.new()
			body.instantaneous = tape.size() > 1
