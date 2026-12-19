extends Node

signal tick_completed(tick: int, game_seconds: float)
signal mode_changed(current_mode: String)

const PHYSICS_HZ := 60
const SAMPLE_SECONDS := 0.5
const RECOVERY_RATIO := 1.15
const OVERLOAD_WINDOWS := 3

@export_enum("30 Hz:30", "60 Hz:60") var tick_hz: int = 30
@export_range(0.01, 480.0, 0.01, "or_greater") var game_clock_speed := 48.0
@export var adaptive_enabled := true

var completed_ticks := 0
var game_seconds := 0.0
var average_tick_ms := 0.0
var measured_tick_hz := 0.0
var requested_tick_hz := 0.0
var pending_ticks := 0.0
var mode := "normal"

var _speed := 1.0
var _substeps: int
var _step := 0
var _step_started: int
var _tick_work_usec := 0
var _sample_started: int
var _sample_ticks := 0
var _tick_balance := 0.0
var _recovery_windows := 0
var _recovery_deficit := 0.0
var _saved_physics_hz: int
var _saved_time_scale: float
var _saved_jitter_fix: float

func _ready() -> void:
	_saved_physics_hz = Engine.physics_ticks_per_second
	_saved_time_scale = Engine.time_scale
	_saved_jitter_fix = Engine.physics_jitter_fix
	Engine.physics_jitter_fix = 0.0
	@warning_ignore("integer_division")
	_substeps = PHYSICS_HZ / tick_hz
	process_physics_priority = 100
	get_tree().physics_frame.connect(_begin_physics_step)
	# Fixed-FPS runs are driven by synthetic time, as in the collection tests.
	if "--fixed-fps" in OS.get_cmdline_args():
		adaptive_enabled = false
	set_simulation_speed(1.0)

func _exit_tree() -> void:
	Engine.physics_ticks_per_second = _saved_physics_hz
	Engine.time_scale = _saved_time_scale
	Engine.physics_jitter_fix = _saved_jitter_fix

func set_simulation_speed(speed: float) -> void:
	_speed = clampf(speed, 0.05, 1.0)
	_tick_balance = 0.0
	pending_ticks = 0.0
	_reset_recovery()
	_reset_sample(Time.get_ticks_usec())
	_set_mode("normal")
	_request_rate(tick_hz * _speed)

func _begin_physics_step() -> void:
	_step_started = Time.get_ticks_usec()

func _physics_process(_delta: float) -> void:
	_step += 1
	if _step < _substeps:
		_tick_work_usec += Time.get_ticks_usec() - _step_started
		return
	_step = 0
	completed_ticks += 1
	game_seconds += game_clock_speed / tick_hz
	tick_completed.emit(completed_ticks, game_seconds)
	_tick_work_usec += Time.get_ticks_usec() - _step_started
	var tick_ms := _tick_work_usec / 1000.0
	average_tick_ms = tick_ms if completed_ticks == 1 else lerpf(average_tick_ms, tick_ms, 0.05)
	_tick_work_usec = 0

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var elapsed := (now - _sample_started) / 1_000_000.0
	if elapsed < SAMPLE_SECONDS:
		return
	var delivered := completed_ticks - _sample_ticks
	_reset_sample(now)
	measured_tick_hz = delivered / elapsed
	if adaptive_enabled:
		_update_cadence(elapsed, delivered)

func _update_cadence(elapsed: float, delivered: int) -> void:
	var target := tick_hz * _speed
	var estimated_capacity := 900.0 / maxf(average_tick_ms, 0.001)
	if mode == "slow":
		var sustainable := minf(target, estimated_capacity)
		var measurement_tolerance := 1.0 / elapsed
		if measured_tick_hz < requested_tick_hz - measurement_tolerance:
			sustainable = minf(sustainable, measured_tick_hz)
		_request_rate(minf(sustainable, requested_tick_hz + target * 0.1))
		if requested_tick_hz >= target - 0.25:
			_set_mode("normal")
		return

	var deficit := target * elapsed - delivered
	_tick_balance = clampf(_tick_balance + deficit, -1.0, target * SAMPLE_SECONDS)
	pending_ticks = maxf(0.0, _tick_balance)
	var catch_up_threshold := 1.0 if mode == "catching_up" else 2.0
	if pending_ticks <= catch_up_threshold:
		_reset_recovery()
		_set_mode("normal")
		_request_rate(target)
		return

	if mode == "catching_up":
		_recovery_windows += 1
		_recovery_deficit += deficit
		if _recovery_windows >= OVERLOAD_WINDOWS:
			var stalled := _recovery_deficit >= -1.0
			_reset_recovery()
			if stalled:
				_tick_balance = 0.0
				pending_ticks = 0.0
				_set_mode("slow")
				_request_rate(minf(estimated_capacity, measured_tick_hz))
				return
	_set_mode("catching_up")
	_request_rate(target * RECOVERY_RATIO)

func _request_rate(hz: float) -> void:
	var physics_hz := maxi(1, roundi(hz * _substeps))
	requested_tick_hz = float(physics_hz) / _substeps
	# Godot schedules by physics Hz and scales the resulting delta separately.
	# Compensate so CharacterBody3D and the guest always get 1/60 s per substep.
	Engine.physics_ticks_per_second = physics_hz
	Engine.time_scale = float(physics_hz) / PHYSICS_HZ

func _set_mode(next_mode: String) -> void:
	if mode != next_mode:
		mode = next_mode
		mode_changed.emit(mode)

func _reset_sample(now: int) -> void:
	_sample_started = now
	_sample_ticks = completed_ticks

func _reset_recovery() -> void:
	_recovery_windows = 0
	_recovery_deficit = 0.0
