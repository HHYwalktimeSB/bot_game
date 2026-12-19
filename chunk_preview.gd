extends Node2D

const COLORS := [Color("182329"), Color("384d57"), Color("577f91"), Color("41ac98"), Color("ffb955")]
const DIRECTIONS := [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD]
@export var world_seed := 42
var chunks := preload("res://chunk_manager.gd").new()
var bodies: Array[Node3D] = []
var follow := false
var zoomed := false

func _ready() -> void:
	add_child(chunks)
	if not chunks.configure(world_seed):
		push_error("World generation failed")
		set_process(false)
		return
	for i in 4:
		var body := Node3D.new()
		add_child(body)
		bodies.append(body)
		chunks.track(body, "player" if i == 0 else "robot")
	chunks.level_changed.connect(func(_cell, _old, _new): queue_redraw())

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo():
		if event.keycode == KEY_SPACE:
			follow = not follow
		if event.keycode == KEY_TAB:
			zoomed = not zoomed

func _process(delta: float) -> void:
	var p := bodies[0]
	var direction := Vector3(float(Input.is_key_pressed(KEY_D))-float(Input.is_key_pressed(KEY_A)), 0,
		float(Input.is_key_pressed(KEY_S))-float(Input.is_key_pressed(KEY_W)))
	var limit := Vector3.ONE * (chunks.side / 2 - 0.1)
	p.position = (p.position + direction.normalized() * delta * 320).clamp(-limit, limit)
	for i in 3:
		var goal: Vector3 = p.position if follow else DIRECTIONS[i] * chunks.side * 0.38
		bodies[i+1].position = bodies[i+1].position.move_toward(goal, delta * 160)
	queue_redraw()

func _draw() -> void:
	if bodies.is_empty():
		return
	var screen := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var span := minf(screen.x, screen.y - 96)
	var scale_px: float = span / (chunks.size_m * 21 if zoomed else chunks.side)
	var center := screen / 2
	if zoomed:
		center -= Vector2(bodies[0].position.x, bodies[0].position.z) * scale_px
	draw_rect(Rect2(Vector2.ZERO, screen), Color("10171c"))
	draw_rect(Rect2(center - Vector2.ONE * chunks.side * scale_px / 2, Vector2.ONE * chunks.side * scale_px), COLORS[0])
	var counts := [0,0,0,0,0]
	for cell in chunks.active:
		var entry: Dictionary = chunks.active[cell]
		var rect: Rect2 = entry.data.bounds
		counts[entry.level] += 1
		draw_rect(Rect2(center + rect.position * scale_px, rect.size * scale_px - Vector2.ONE * 0.6), COLORS[entry.level])
	for i in 4:
		var pos := center + Vector2(bodies[i].position.x, bodies[i].position.z) * scale_px
		draw_circle(pos, 5, Color.WHITE if i == 0 else Color.CORAL)
		draw_string(font, pos + Vector2(7,-6), "P" if i == 0 else "R%d" % i)
	draw_rect(Rect2(0,0,screen.x,42), Color("10171c"))
	draw_string(font, Vector2(16,27), "WASD 移动玩家   |   Space 分散 / 召回   |   Tab 全图 / 局部     ·     " + ("跟随" if follow else "分散"))
	draw_rect(Rect2(0,screen.y-42,screen.x,42), Color("10171c"))
	counts[0] = chunks.width * chunks.width - chunks.active.size()
	for i in 5:
		var start := Vector2(12 + i * screen.x / 5, screen.y - 16)
		draw_rect(Rect2(start - Vector2(0,13), Vector2(14,14)), COLORS[i])
		draw_string(font, start + Vector2(20,0), ["卸载","数据","预载","弱加载","强加载"][i] + " %d" % counts[i])

