extends SceneTree

const Scheduler := preload("res://tick_scheduler.gd")
const TARGET_HZ := 30
const WARMUP_USEC := 3_000_000

class BenchmarkRobot extends "res://robot.gd":
	func _ready() -> void:
		spawn_transform = global_transform
		run_program()

class TickEnd extends Node:
	signal completed

	func _physics_process(_delta: float) -> void:
		completed.emit()

var robots: Array[BenchmarkRobot] = []
var duration_usec := 20_000_000
var warmup_start: int
var tick_start: int
var first_completion := 0
var previous_completion: int
var intervals: Array[int] = []
var callback_times: Array[int] = []
var callback_work_usec := 0
var scheduler: Scheduler
var slow_ticks := 0
var max_pending_ticks := 0.0

func _initialize() -> void:
	Engine.physics_ticks_per_second = TARGET_HZ
	Engine.max_fps = 120
	setup.call_deferred()

func setup() -> void:
	var count := 1
	for argument in OS.get_cmdline_user_args():
		var value := argument.get_slice("=", 1)
		if argument.begins_with("--robots=") and value.is_valid_int():
			count = value.to_int()
		if argument.begins_with("--seconds=") and value.is_valid_int():
			duration_usec = value.to_int() * 1_000_000
	if count < 1 or duration_usec < 1_000_000:
		printerr("Expected positive --robots=N and --seconds=N.")
		quit(2)
		return

	var yard := preload("res://test_yard.tscn").instantiate()
	scheduler = yard.get_node("TickScheduler")
	if "--adaptive" in OS.get_cmdline_user_args():
		scheduler.tick_completed.connect(func(_tick: int, _game_seconds: float): record_tick())
	else:
		scheduler.free()
		scheduler = null
	yard.get_node("SourceEditor").set_script(null)
	var prototype := yard.get_node("Robot") as CharacterBody3D
	yard.remove_child(prototype)
	var columns := ceili(sqrt(float(count)))
	var floor_collision := yard.get_node("Floor/Collision") as CollisionShape3D
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(10.0 + 6.0 * columns, 0.5, 70.0 + 6.0 * columns)
	floor_collision.shape = floor_shape
	var camera := yard.get_node("Camera") as Camera3D
	for index in count:
		var robot := prototype.duplicate() as CharacterBody3D
		robot.set_script(BenchmarkRobot)
		robot.position = Vector3(3.0 * (index % columns) - 1.5 * columns,
			0.01, 30.0 + 3.0 * floori(float(index) / columns))
		for child in robot.get_children():
			if child is MeshInstance3D:
				child.hide()
		yard.add_child(robot)
		robots.append(robot)
	prototype.free()
	root.add_child(yard)
	for robot in robots:
		if camera.is_position_in_frustum(robot.global_position):
			printerr("Benchmark robot is inside the camera frustum.")
			quit(2)
			return

	var end := TickEnd.new()
	end.process_physics_priority = 90
	end.completed.connect(record_physics_step)
	yard.add_child(end)
	physics_frame.connect(func(): tick_start = Time.get_ticks_usec())
	warmup_start = Time.get_ticks_usec()

func record_physics_step() -> void:
	callback_work_usec += Time.get_ticks_usec() - tick_start
	if scheduler == null:
		record_tick()

func record_tick() -> void:
	var now := Time.get_ticks_usec()
	var work_usec := callback_work_usec
	callback_work_usec = 0
	for robot in robots:
		if robot.vm == null or robot.starting:
			printerr("Motor host failed: ", robot.status_label.text)
			quit(2)
			return
	if now - warmup_start < WARMUP_USEC:
		return
	if first_completion == 0:
		first_completion = now
		previous_completion = now
		return
	intervals.append(now - previous_completion)
	callback_times.append(work_usec)
	if scheduler != null:
		if scheduler.mode == "slow":
			slow_ticks += 1
		max_pending_ticks = maxf(max_pending_ticks, scheduler.pending_ticks)
	previous_completion = now
	if now - first_completion >= duration_usec:
		report(now - first_completion)
		quit()

func report(elapsed_usec: int) -> void:
	var interval_budget_usec := 1_000_000.0 / TARGET_HZ
	var long_intervals := 0
	var total_callback_usec := 0
	for interval in intervals:
		if interval > interval_budget_usec * 1.5:
			long_intervals += 1
	for callback_time in callback_times:
		total_callback_usec += callback_time
	callback_times.sort()
	var count := intervals.size()
	print(JSON.stringify({
		"robots": robots.size(),
		"display": DisplayServer.get_name(),
		"seconds": elapsed_usec / 1_000_000.0,
		"ticks": count,
		"hz": count * 1_000_000.0 / elapsed_usec,
		"tick_deficit": elapsed_usec / interval_budget_usec - count,
		"physics_callbacks_mean_ms": total_callback_usec / float(count) / 1000.0,
		"physics_callbacks_p95_ms": callback_times[ceili(count * 0.95) - 1] / 1000.0,
		"intervals_over_50ms": long_intervals,
		"longest_interval_ms": intervals.max() / 1000.0,
		"adaptive": scheduler != null,
		"slow_mode_ticks": slow_ticks,
		"max_pending_ticks": max_pending_ticks,
	}))
