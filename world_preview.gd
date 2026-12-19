extends Node2D

var world_seed := 42
var world: Dictionary

func _ready() -> void:
	get_viewport().size_changed.connect(queue_redraw)
	rebuild()

func rebuild() -> void:
	world = preload("res://world_layout.gd").generate(world_seed)
	queue_redraw()

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo() and event.keycode in [KEY_LEFT, KEY_RIGHT]:
		world_seed += 1 if event.keycode == KEY_RIGHT else -1
		rebuild()

func _draw() -> void:
	var screen := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, screen), Color("20282c"))
	draw_string(font, Vector2(20, 32), "←  种子 %d  →" % world_seed)
	if world.is_empty():
		draw_string(font, Vector2(20, 70), "生成失败，请检查配置")
		return
	var width := minf(screen.x, screen.y) - 80
	var ratio: float = width / world.side
	var center := screen / 2
	draw_rect(Rect2(center - Vector2.ONE * width / 2, Vector2.ONE * width), Color("b8976c"))
	for road in world.roads:
		draw_line(center + world.links[road][0] * ratio, center + world.links[road][1] * ratio, Color("473d35"), 3, true)
	for city in world.cities:
		var point: Vector2 = center + city.pos * ratio
		draw_circle(point, city.outer * ratio, Color("d9c59b"))
		draw_circle(point, city.radius * ratio, Color("405c5b"))
	var spawn: Vector2 = center + world.cities[world.starter].pos * ratio
	draw_arc(spawn,12,0,TAU,36,Color.GOLD,2,true)
	draw_string(font,spawn+Vector2(15,5),"出生镇",HORIZONTAL_ALIGNMENT_LEFT,-1,16,Color.WHITE)
	draw_string(font, Vector2(20, screen.y - 12), "%.2f km   |   %d 座城镇   |   城区及近郊 %.1f%%" % [world.side / 1000, world.cities.size(), world.area * 100])
