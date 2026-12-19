extends SceneTree

const Scheduler := preload("res://tick_scheduler.gd")

class Workload extends Node:
	var step_delay_ms := 0
	var max_delta_error := 0.0

	func _physics_process(delta: float) -> void:
		max_delta_error = maxf(max_delta_error, absf(delta - 1.0 / 60.0))
		if step_delay_ms > 0:
			OS.delay_msec(step_delay_ms)

var failures := 0

func _initialize() -> void:
	run_checks.call_deferred()

func check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		printerr(description)

func wait_real(seconds: float) -> void:
	await create_timer(seconds, true, false, true).timeout

func run_checks() -> void:
	Engine.max_fps = 120
	var scheduler := Scheduler.new()
	var workload := Workload.new()
	var modes: Array[String] = []
	scheduler.mode_changed.connect(func(mode: String): modes.append(mode))
	root.add_child(workload)
	root.add_child(scheduler)
	await wait_real(0.7)
	check(scheduler.mode == "normal", "Healthy load should start at nominal cadence.")
	check(is_equal_approx(scheduler.game_seconds, scheduler.completed_ticks * 1.6),
		"Default game clock should advance 1.6 seconds per tick.")

	OS.delay_msec(420)
	await wait_real(3.0)
	check(modes.has("catching_up"), "A short stall should trigger catch-up.")
	check(not modes.has("slow"), "A short stall should not trigger slowdown.")
	check(scheduler.mode == "normal" and scheduler.pending_ticks <= 1.0,
		"Catch-up should clear debt and restore nominal cadence.")
	print("Short stall modes: ", modes)

	modes.clear()
	workload.step_delay_ms = 24
	await wait_real(4.0)
	check(scheduler.mode == "slow" and scheduler.requested_tick_hz < 30.0,
		"Sustained overload should lower requested throughput.")
	check(scheduler.measured_tick_hz < 30.0, "The overloaded world should advance below 30 Hz.")
	check(scheduler.pending_ticks == 0.0, "Slow mode should not retain an unbounded debt.")
	check(scheduler.average_tick_ms >= 48.0, "Average tick cost should include both substeps.")
	print("Overload: %s, requested %.1f Hz, measured %.1f Hz, average %.1f ms" % [
		scheduler.mode, scheduler.requested_tick_hz, scheduler.measured_tick_hz,
		scheduler.average_tick_ms])

	workload.step_delay_ms = 0
	await wait_real(4.0)
	check(scheduler.mode == "normal", "Nominal cadence should return when capacity recovers.")
	check(workload.max_delta_error < 0.00001, "Every physics substep should remain 1/60 second.")
	check(is_equal_approx(scheduler.game_seconds, scheduler.completed_ticks * 1.6),
		"Adaptive cadence should preserve the game-time advance per tick.")
	root.remove_child(scheduler)
	scheduler.free()

	scheduler = Scheduler.new()
	scheduler.tick_hz = 60
	root.add_child(scheduler)
	await wait_real(0.7)
	check(scheduler.completed_ticks > 0 and
		is_equal_approx(scheduler.game_seconds, scheduler.completed_ticks * 0.8),
		"The 60 Hz setting should advance the same game clock in single substeps.")
	scheduler.set_simulation_speed(0.25)
	await wait_real(0.7)
	check(scheduler.requested_tick_hz == 15.0 and scheduler.mode == "normal",
		"Intentional editor slowdown should set the target without registering overload.")
	scheduler.set_simulation_speed(1.0)
	scheduler.measured_tick_hz = 59.0
	scheduler.average_tick_ms = 900.0 / 59.0
	for sample in 10:
		scheduler._update_cadence(0.5, 29 + sample % 2)
	check(scheduler.mode == "slow", "A steady deficit of one tick per second should accumulate.")
	check(scheduler.requested_tick_hz < 60.0, "Small sustained deficits should reduce the cadence.")
	print("Scheduler integration: ", failures, " failure(s)")
	quit(0 if failures == 0 else 1)
