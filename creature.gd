extends RefCounted

# One instance per animal. All durations use the world's 60 Hz clock.
enum Mode { WANDER, INVESTIGATE, CHASE, SEARCH }
var mode := Mode.WANDER
var offline := false

# Streamed animals project their L0 trip only when state is observed.
func refresh_trip() -> void:
	pass

var position: Vector2:
	get:
		if offline: refresh_trip()
		return position
var elevation := 0.:
	get:
		if offline: refresh_trip()
		return elevation
var goal_y := 0.
var goal: Vector2
var focus: Vector2
var source := -1
var remaining := 0:
	get:
		if offline: refresh_trip()
		return remaining
var reason := "spawn"
var rng := RandomNumberGenerator.new()
var nav := preload("res://creature_nav.gd").new()
var approach: Callable

func _init(start: Vector2, world_seed: int) -> void:
	position = start
	goal = start
	rng.seed = world_seed

func change(next: Mode, why: String, duration: int, id := -1) -> void:
	nav.reset()
	mode = next
	reason = why
	remaining = duration
	source = id

func roam(center: Vector2, radius: float) -> void:
	nav.reset()
	goal = center + Vector2.from_angle(rng.randf_range(-PI, PI)) * radius

# Sounds are samples for this tick. A continuous emitter refreshes its ID.
func hear(sounds: Array) -> void:
	var best := 0.0
	var chosen := -1
	var point := Vector2.ZERO
	for sound in sounds:
		var offset := Vector2(position.distance_to(sound.point),elevation-sound.get("height",0.))
		var score: float = sound.radius - offset.length()
		if score <= 0: continue
		if source == sound.id: score += 2.0
		if score > best or (score == best and sound.id < chosen):
			best = score
			chosen = sound.id
			point = sound.point
			goal_y = sound.get("height",0.)
	if chosen < 0: return
	if chosen != source:
		change(Mode.INVESTIGATE, "heard" if source < 0 else "switched", 600, chosen)
	goal = point
	remaining = 600

func reached(radius: float, clear: Callable) -> bool:
	var final_leg := approach if approach.is_valid() else clear
	return position.distance_to(goal) <= radius and final_leg.call(position,goal-position)

func tick(player: Vector2, visible: bool, sounds: Array, clear: Callable, player_y := 0.) -> void:
	remaining -= 1
	if visible:
		if mode != Mode.CHASE: change(Mode.CHASE, "seen", 0)
		goal = player
		goal_y = player_y
		remaining = 120
	elif mode == Mode.CHASE and (remaining <= 0 or reached(.85,clear)):
		begin_search("lost")
	if mode != Mode.CHASE:
		hear(sounds)
	if mode == Mode.INVESTIGATE:
		if remaining <= 0:
			begin_search("timeout")
		elif reached(1.1,clear):
			if remaining == 600:
				move_step(0.,clear)
				return
			begin_search("arrived")
	if mode == Mode.SEARCH:
		if remaining <= 0:
			change(Mode.WANDER, "search ended", 0)
		elif remaining % 60 == 0:
			roam(focus, 1.6)
	if mode == Mode.WANDER and (remaining <= 0 or position.distance_to(goal) < 0.1):
		goal_y = elevation
		roam(position, 2.0)
		remaining = 150

	var speed: float = [0.9, 2.4, 3.5, 1.5][mode]
	move_step(speed,clear)

func move_step(speed: float, clear: Callable) -> void:
	if speed == 0.: return
	var final_leg := approach if approach.is_valid() else clear
	var point := nav.waypoint(position,goal,clear,final_leg)
	var stop := 0.85 if mode == Mode.CHASE and point == goal else 0.0
	var motion := (point-position).limit_length(minf(speed/60., maxf(0., position.distance_to(point)-stop)))
	if motion.is_zero_approx(): return
	if clear.call(position,motion):
		position += motion
	else:
		nav.reset()
		if mode == Mode.WANDER: remaining = 0

func begin_search(why: String) -> void:
	focus = goal
	change(Mode.SEARCH, why, 240)
	roam(focus, 1.6)
