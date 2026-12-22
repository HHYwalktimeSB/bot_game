extends "res://exploration.gd"

@export var behavior: Script = preload("res://creature.gd")
var animal:
	get:
		if wildlife: return wildlife.live.get(1)
		return animal
var body: Node3D
var info: Label
var beacon := false
var pulse := false

func _ready() -> void:
	super()
	if done: return
	if wildlife: return
	for i in 16:
		var point := home + Vector2.from_angle(i*PI/8)*9.
		if clear_path(point, Vector2.ZERO):
			animal = behavior.new(point, world_seed)
			if "approach" in animal: animal.approach = clear_approach
			break
	if animal == null:
		finish("no creature spawn")
		return
	if visuals:
		body = Node3D.new()
		add_child(body)
		box(body, Vector3(.55,.8,.55), Color.ORANGE_RED)
		body.position = Vector3(animal.position.x,.4,animal.position.y)
		info = Label.new()
		add_child(info)
		info.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		info.position = Vector2(12,get_viewport().get_visible_rect().size.y-42)

func _unhandled_key_input(event: InputEvent) -> void:
	super(event)
	if wildlife: return
	if done or not event.is_pressed() or event.is_echo(): return
	if event.keycode == KEY_B: beacon = not beacon
	if event.keycode == KEY_G: pulse = true
	if event.keycode in [KEY_H,KEY_M]:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_tree().change_scene_to_file("res://house/creature.tscn" if event.keycode == KEY_H else "res://house/creature_district.tscn")

func clear_path(origin: Vector2, motion: Vector2) -> bool:
	var hit := geo.cast(origin,motion,.4,0,.05,.8)
	return hit.ready and not hit.get("id",0)

# Only the final route probe may ignore the emitting robot. Every actual
# movement still checks its entire collision shape through clear_path.
func clear_approach(origin: Vector2, motion: Vector2) -> bool:
	# A player pressed against a wall can occupy a narrower space than the
	# animal. Sweep to stopping distance, then check the remaining sightline.
	var stop := 0.
	if animal.mode == animal.Mode.CHASE: stop = .85
	if animal.mode == animal.Mode.INVESTIGATE: stop = 1.1
	if stop == 0.: return clear_path(origin,motion)
	var body_motion := motion.limit_length(maxf(0.,motion.length()-stop))
	var exclude := maxi(0,animal.source)
	var hit := geo.cast(origin,body_motion,.4,exclude,.05,.8)
	if not hit.ready or hit.get("id",0): return false
	hit = geo.cast(origin+body_motion,motion-body_motion,.01,exclude,.05,.8)
	return hit.ready and not hit.get("id",0)

func after_world_step() -> void:
	if wildlife:
		super()
		return
	var state := geo.world.state()
	var player := Vector2(state.feet.x,state.feet.z)
	var pos: Vector2 = animal.position
	var seen := false
	if pos.distance_to(player) <= (4. if state.height < 1.4 else 7.):
		if geo.ensure_area(Rect2(pos,player-pos).abs().grow(.02)):
			var eye := Vector3(pos.x,.7,pos.y)
			var ray := geo.world.cast_static_3d(eye,state.feet+Vector3.UP*state.height*.6-eye,.01)
			seen = not ray.is_empty() and not ray.id
			geo.trim()
	var sounds := []
	if pulse:
		sounds.append({"id":0,"point":player,"radius":24.})
		pulse = false
	if beacon:
		for bot in geo.world.snapshots():
			if bot.id == mini(2,count):
				sounds.append({"id":bot.id,"point":Vector2(bot.x,bot.z),"radius":18.})
				break
	var old := [animal.mode,animal.source]
	animal.tick(player,seen,sounds,clear_path)
	var label: String = animal.Mode.keys()[animal.mode]
	if old != [animal.mode,animal.source]:
		print("M5 tick=%d %s source=%d reason=%s" % [step,label,animal.source,animal.reason])
	if visuals:
		body.position = Vector3(animal.position.x,.4,animal.position.y)
		info.text = "M5  %s (%s)   B robot beacon [%s]   G shout   H house   M district" % [label,animal.reason,beacon]
