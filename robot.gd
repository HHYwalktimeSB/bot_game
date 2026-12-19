extends CharacterBody3D

signal debug_stopped(state: Dictionary)
signal backend_stopped

const TRACK_SPACING := 1.3
const WHEEL_RADIUS := 0.16
const GUEST_TICK_SECONDS := 1.0 / 60.0
const DEMO_PROGRAM := "res://bin/drive.wasm"
const COLLECTION_PROGRAM := "res://bin/collect.wasm"
const CollectionWorld := preload("res://collection_world.gd")
const YARD_PROPS := ["Wall", "BarrierLeft", "BarrierRight", "Salvage0", "Salvage1", "Salvage2"]
const ChunkStream = preload("res://chunk_physics.gd")
@export var chunk_stream: ChunkStream
@export var footprint_radius := 1.0
const Runtime = preload("res://yard_runtime.gd")
var runtime: Runtime
var vm: RobotVM
var motion: FlatMotion
var program_path := DEMO_PROGRAM
var starting := false
var spawn_transform: Transform3D
var debugging := false
var debug_frozen := false
var debug_stepping := false
var editor_radio_control := false
var guest_time := 0.0
var motor_speeds := Vector2.ZERO
var collection: CollectionWorld
var collection_layout := 1
var collection_test := false
var collection_test_pending := false
var last_collection_status := 0

@onready var picker: FileDialog = $"../ProgramPicker"
@onready var source_editor: Control = $"../SourceEditor"
@onready var program_label: Label = $"../ProgramPanel/Program"
@onready var status_label: Label = $"../ProgramPanel/Status"
@onready var stop_button: Button = $"../ProgramPanel/Actions/Stop"

func _ready() -> void:
	if chunk_stream:
		chunk_stream.track(self, "robot")
	spawn_transform = global_transform
	if not chunk_stream:
		runtime = get_node_or_null("../Runtime")
	picker.file_selected.connect(select_program)
	$"../ProgramPanel/Actions/Import".pressed.connect(func(): picker.popup_centered_ratio(0.7))
	$"../ProgramPanel/Actions/Run".pressed.connect(run_program)
	$"../ProgramPanel/Actions/Stop".pressed.connect(stop_program)
	$"../ProgramPanel/Actions/Demo".pressed.connect(func():
		select_program(DEMO_PROGRAM)
		run_program()
	)
	$"../ProgramPanel/Collection/First".pressed.connect(run_collection.bind(1))
	$"../ProgramPanel/Collection/Second".pressed.connect(run_collection.bind(2))
	if runtime and runtime.space:
		spawn_transform = runtime.spawn
		program_path = runtime.program
		collection_layout = runtime.layout
		source_editor.robot = self
		if not debug_stopped.is_connected(source_editor._on_stop):
			debug_stopped.connect(source_editor._on_stop)
			backend_stopped.connect(source_editor._reset_debug)
		update_program_label()
		publish_native()
		return
	update_program_label()
	for argument in OS.get_cmdline_user_args():
		if argument in ["--collection-test=1", "--collection-test=2"]:
			collection_test = true
			collection_test_pending = true
			Engine.max_fps = 0
			run_collection.call_deferred(int(argument.get_slice("=", 1)))
			return
	run_program()

func run_collection(layout: int) -> void:
	collection_test_pending = false
	collection_layout = layout
	select_program(COLLECTION_PROGRAM)
	run_program()

func prepare_collection(native := false) -> void:
	if collection != null:
		get_parent().remove_child(collection)
		collection.queue_free()
		collection = null
	var enabled := program_path == COLLECTION_PROGRAM
	for prop in YARD_PROPS:
		var node := get_parent().get_node(prop) as Node3D
		node.visible = not enabled
		if node is StaticBody3D:
			node.collision_layer = 0 if enabled else 1
	if enabled and not native:
		last_collection_status = 0
		collection = CollectionWorld.new()
		get_parent().add_child(collection)
		collection.configure(self, collection_layout)

func select_program(path: String) -> void:
	stop_backend()
	stop_button.disabled = true
	program_path = path
	update_program_label()
	status_label.text = "Ready to run."

func update_program_label() -> void:
	program_label.text = program_path.get_file()
	program_label.tooltip_text = program_path

func prepare_motion() -> void:
	motion = FlatMotion.new()
	# The yard is flat. Express the boxes in the robot spawn frame.
	var scene := collection if collection != null else get_parent()
	for obstacle in scene.get_children():
		if not obstacle is StaticBody3D or obstacle.name == "Floor":
			continue
		for child in obstacle.get_children():
			if child is CollisionShape3D and child.shape is BoxShape3D:
				var local: Vector3 = spawn_transform.inverse() * child.global_position
				var size := Vector2(child.shape.size.x, child.shape.size.z)
				var rect := Rect2(Vector2(local.x, local.z) - size / 2, size)
				motion.add_wall(obstacle.get_instance_id(), rect)

func run_program(debug := false) -> void:
	stop_backend()
	stop_button.disabled = true
	global_transform = spawn_transform
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	var native := runtime != null and not debug
	prepare_collection(native)
	if not chunk_stream and not native:
		prepare_motion()
	var guest := FileAccess.open(program_path, FileAccess.READ)
	if guest == null or guest.get_length() > 1048576:
		status_label.text = "Cannot read WASM file or file exceeds 1 MiB."
		return
	if native:
		var layout := collection_layout if program_path == COLLECTION_PROGRAM else 0
		var failure := runtime.start(guest.get_buffer(guest.get_length()),program_path,spawn_transform,layout,collection_test)
		if not failure.is_empty():
			status_label.text = failure
			return
		stop_button.disabled = false
		publish_native()
		return
	vm = RobotVM.new()
	var error := vm.start(guest.get_buffer(guest.get_length()), collection != null, debug)
	if not error.is_empty():
		status_label.text = error
		vm = null
		return
	debugging = debug
	debug_frozen = debug
	starting = true
	stop_button.disabled = false
	status_label.text = "Debugging." if debug else "Starting…"

func debug_request(command: String) -> Dictionary:
	if not debugging or vm == null:
		return {"ok": false}
	var response: Variant = JSON.parse_string(vm.request("debug " + command))
	return response if response is Dictionary else {"ok": false}

func debug_resume(id: String, mode: String) -> bool:
	if not debug_request("resume %s %s" % [id, mode]).get("ok", false):
		return false
	debug_stepping = mode != "run"
	debug_frozen = false
	return true

func stop_program() -> void:
	stop_backend()
	stop_button.disabled = true
	status_label.text = "Stopped."

func publish_native() -> void:
	var row := runtime.state
	global_transform = spawn_transform * Transform3D(Basis(Vector3.UP,row.yaw),Vector3(row.x,row.y,row.z))
	runtime.radio_enabled = not picker.visible and (not source_editor.visible or editor_radio_control)
	stop_button.disabled = row.finished or not row.error.is_empty()
	if not row.error.is_empty():
		status_label.text = row.error
	elif row.delivered:
		status_label.text = "Delivered %d resource." % row.delivered
	elif row.finished:
		status_label.text = "Program finished."
	elif not runtime.layout:
		status_label.text = "Running. Arrow keys send radio input."
	else:
		status_label.text = collection_message(row.status, row.track)

func _physics_process(delta: float) -> void:
	if runtime and runtime.space:
		publish_native()
		return
	if collection_test_pending:
		return
	if collection_test and vm == null:
		if collection == null or collection.delivered != 1:
			printerr(status_label.text)
		get_tree().quit(0 if collection != null and collection.delivered == 1 else 1)
		return
	if collection_test and collection != null and collection.tick >= 6900:
		printerr("Collection acceptance test timed out.")
		get_tree().quit(1)
		return
	if vm != null and not debug_frozen:
		guest_time += delta
		while guest_time + 0.000001 >= GUEST_TICK_SECONDS:
			guest_time = maxf(0.0, guest_time - GUEST_TICK_SECONDS)
			var stepping := debug_stepping
			var speeds := read_motor_speeds()
			if vm == null or debug_frozen or stepping:
				motor_speeds = Vector2.ZERO
				if motion:
					motion.advance(true)
				guest_time = 0.0
				break
			motor_speeds = speeds
			if motion:
				motion.command(speeds.x, speeds.y)
				motion.advance()
				global_transform = spawn_transform * Transform3D(
					Basis(Vector3.UP, motion.yaw), Vector3(motion.x, motion.y, motion.z))
	if not chunk_stream:
		return
	var tracks := motor_speeds * (TAU * WHEEL_RADIUS / 60.0)
	var yaw_rate := (tracks.y - tracks.x) / TRACK_SPACING
	var forward := Vector3.FORWARD.rotated(Vector3.UP, rotation.y + yaw_rate * delta * 0.5)
	rotate_y(yaw_rate * delta)
	var travel := forward * (tracks.x + tracks.y) * 0.5
	velocity.x = travel.x
	velocity.z = travel.z
	velocity.y += get_gravity().y * delta
	chunk_stream.advance(self, velocity, delta, footprint_radius)

func read_motor_speeds() -> Vector2:
	if vm == null:
		return Vector2.ZERO
	var input := Vector2.ZERO
	if not picker.visible and (not source_editor.visible or editor_radio_control):
		input = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var forward := -input.y
	var left := roundi(clampf(forward + input.x, -1.0, 1.0) * 1000.0)
	var right := roundi(clampf(forward - input.x, -1.0, 1.0) * 1000.0)
	var command := "tick %d %d" % [left, right]
	if collection != null:
		command = "collect %d %d %s" % [left, right, collection.sample()]
	var response := vm.request(command)
	if debugging and response == "debug_event":
		debug_frozen = true
		motor_speeds = Vector2.ZERO
		guest_time = 0.0
		var state := debug_request("inspect")
		if state.get("ok", false):
			debug_stopped.emit(state)
			return Vector2.ZERO
	var fields := response.split(" ")
	var field_count := 2 if collection == null else 5
	if fields.size() == field_count and fields[0].is_valid_int() and fields[1].is_valid_int():
		if starting:
			starting = false
			status_label.text = "Scanning for resources." if collection != null else "Running. Arrow keys send radio input."
		if collection != null:
			report_collection(int(fields[2]), int(fields[3]), int(fields[4]))
			if "--collection-trace" in OS.get_cmdline_user_args() and collection.tick % 120 == 0:
				print("collection pose tick=%d position=%s yaw=%.2f rpm=%s" %
					[collection.tick, position, rotation.y, fields.slice(0, 2)])
		return Vector2(clampi(int(fields[0]), -150, 150), clampi(int(fields[1]), -150, 150))
	if response == "finished":
		if collection == null:
			status_label.text = "Program finished."
		elif collection_test:
			get_tree().quit(0 if collection.delivered == 1 else 1)
	elif response.begins_with("error "):
		status_label.text = response.trim_prefix("error ")
	else:
		status_label.text = "Motor host stopped responding."
	stop_backend()
	stop_button.disabled = true
	return Vector2.ZERO

func report_collection(action: int, track: int, status: int) -> void:
	var empty := collection.held == null
	var result := collection.apply_action(action, track)
	if empty and collection.held != null and motion:
		motion.remove_wall(collection.held.get_instance_id())
	if status == last_collection_status and result.is_empty():
		return
	last_collection_status = status
	if result.is_empty():
		result = collection_message(status,track)
	if not result.is_empty():
		status_label.text = result
		var sample_kind := 3 if (status & 15) == 2 else (4 if action != 0 else 2)
		var sample_seq := collection.sample_sequence(sample_kind, collection.tick - 1)
		print("collection tick=%d device=%d latest_seq=%d track=%d %s" %
			[collection.tick - 1, sample_kind, sample_seq, track, result])

func collection_message(status: int, track: int) -> String:
	match status & 15:
		1: return "Scanning for resources."
		2: return "Detected resource category %d (track %d)." % [status >> 4, track]
		3: return "Following planned route."
		4: return "Closing gripper."
		5: return "Cargo secured. Planning delivery."
		6: return "Retrying grasp."
		7: return "Delivering cargo."
		8: return "Replanning. No reachable route in current map."
		9: return "Collection stopped without delivery."
		10: return "Search ended. No reachable resource found."
	return "Scanning for resources."

func stop_backend() -> void:
	if runtime and runtime.space:
		runtime.stop()
	starting = false
	debugging = false
	debug_frozen = false
	debug_stepping = false
	guest_time = 0.0
	motor_speeds = Vector2.ZERO
	motion = null
	var had_backend := vm != null
	vm = null
	if had_backend:
		backend_stopped.emit()

func _exit_tree() -> void:
	# Releasing a visual must not terminate the scene-owned VM.
	runtime = null
	stop_backend()
