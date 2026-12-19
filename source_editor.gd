extends PanelContainer

const Toolchain = preload("res://guest_toolchain.gd")
const Installer = preload("res://llvm_installer.gd")
const SETTINGS := "user://editor.cfg"
const SDK_HEADERS := [
	"c/robot_devices.h", "c/robot_irq.h", "c/robot_mmio.h", "c/robot_python.h",
	"c/robot_radio.h", "c/robot_serial.h", "c/string.h", "c/crt.c",
	"include/robot_sim/mock_registers.h",
]
const TEMPLATE_PATH := "res://drive.c"

@export_range(0.05, 1.0, 0.05) var editor_time_scale := 0.25

@onready var robot := $"../Robot"
var project := ProjectSettings.globalize_path("user://robot-project")
var source: String
var saved_text := ""
var clang := ""
var editor: CodeEdit
var status: Label
var diagnostics: ItemList
var diagnostic_source := ""
var inspection: TextEdit
var compiler_picker: FileDialog
var radio_control: CheckButton
var world_slowed := false
var installer: Node
var build_buttons: Array[Button] = []
var debug_buttons: Dictionary = {}
var worker: Thread
var source_map: Dictionary = {}
var instructions: Dictionary = {}
var bound_lines: Dictionary = {}
var stop: Dictionary = {}
var step_mode := ""
var step_location: Dictionary = {}
var step_depth := 0
var step_budget := 0
var build_serial := 0
var started := Time.get_ticks_usec()

func _ready() -> void:
	var font := SystemFont.new()
	font.font_names = ["Cascadia Mono", "Consolas", "DejaVu Sans Mono", "monospace"]
	var root := VBoxContainer.new()
	add_child(root)
	var tools := HFlowContainer.new()
	root.add_child(tools)
	_add_button(tools, "Save", _save)
	build_buttons.append(_add_button(tools, "Build & Run", _build.bind(false)))
	build_buttons.append(_add_button(tools, "Debug", _build.bind(true)))
	_add_button(tools, "LLVM…", func():
		radio_control.button_pressed = false
		compiler_picker.popup_centered_ratio(0.7)
	)
	var download := _add_button(tools, "Download LLVM", _download)
	_add_button(tools, "Project Folder", func(): OS.shell_open(project))
	_add_button(tools, "Reload from Disk", _reload)
	_add_button(tools, "Close", hide)
	download.disabled = not Installer.supported()
	download.tooltip_text = "Automatic LLVM installation is available on Windows x64."
	var controls := HFlowContainer.new()
	root.add_child(controls)
	radio_control = CheckButton.new()
	radio_control.text = "Radio Control"
	radio_control.tooltip_text = "Send arrow keys to the robot while this panel stays open. Esc returns to the editor."
	radio_control.focus_mode = Control.FOCUS_NONE
	radio_control.toggled.connect(_set_radio_control)
	controls.add_child(radio_control)
	debug_buttons.pause = _add_button(controls, "Pause", _pause)
	for item in [["Continue", "run"], ["Step Into", "into"], ["Step Over", "over"], ["Step Out", "out"]]:
		debug_buttons[item[1]] = _add_button(controls, item[0], _resume.bind(item[1]))
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(status)
	editor = CodeEdit.new()
	editor.name = "Source"
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.custom_minimum_size.y = 190
	editor.add_theme_font_override("font", font)
	editor.add_theme_color_override("font_color", Color("#e1e8ef"))
	editor.add_theme_color_override("font_readonly_color", Color("#d3dde7"))
	editor.gutters_draw_line_numbers = true
	editor.gutters_draw_breakpoints_gutter = true
	editor.highlight_current_line = true
	editor.indent_automatic = true
	editor.indent_use_spaces = true
	editor.auto_brace_completion_enabled = true
	editor.code_completion_enabled = true
	editor.code_completion_prefixes = [".", ">", ":"]
	editor.add_theme_color_override("executing_line_color", Color(0.38, 0.76, 0.45))
	editor.syntax_highlighter = _highlighter()
	editor.gui_input.connect(_editor_input)
	editor.focus_entered.connect(func(): radio_control.button_pressed = false)
	editor.code_completion_requested.connect(_complete)
	editor.breakpoint_toggled.connect(func(_line: int):
		if robot.debugging and not instructions.is_empty():
			_bind_breakpoints()
	)
	root.add_child(editor)
	diagnostics = ItemList.new()
	diagnostics.custom_minimum_size.y = 85
	diagnostics.item_activated.connect(_jump_to_diagnostic)
	root.add_child(diagnostics)
	inspection = TextEdit.new()
	inspection.editable = false
	inspection.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	inspection.custom_minimum_size.y = 105
	inspection.add_theme_font_override("font", font)
	inspection.hide()
	root.add_child(inspection)

	compiler_picker = FileDialog.new()
	compiler_picker.title = "Select clang from your LLVM installation"
	compiler_picker.access = FileDialog.ACCESS_FILESYSTEM
	compiler_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	compiler_picker.file_selected.connect(_set_compiler)
	add_child(compiler_picker)
	installer = Installer.new()
	installer.completed.connect(_installed)
	installer.progress_changed.connect(func(message: String): status.text = message)
	add_child(installer)
	robot.debug_stopped.connect(_on_stop)
	robot.backend_stopped.connect(_reset_debug)
	visibility_changed.connect(_update_editor_clock)
	$"../ProgramPanel/EditSource".pressed.connect(func():
		visible = not visible
		if visible:
			editor.grab_focus()
	)
	_prepare_project()
	var config := ConfigFile.new()
	if config.load(SETTINGS) == OK:
		_set_compiler(config.get_value("llvm", "clang", ""))
	else:
		status.text = "Select LLVM or download the recommended version to compile."
	_update_controls()

func _update_editor_clock() -> void:
	if is_visible_in_tree() and not world_slowed:
		$"../TickScheduler".set_simulation_speed(editor_time_scale)
		world_slowed = true
	elif not is_visible_in_tree():
		radio_control.button_pressed = false
		_restore_world_clock()

func _restore_world_clock() -> void:
	if world_slowed:
		$"../TickScheduler".set_simulation_speed(1.0)
		world_slowed = false

func _set_radio_control(enabled: bool) -> void:
	robot.editor_radio_control = enabled
	if enabled:
		var focus := get_viewport().gui_get_focus_owner()
		if focus != null:
			focus.release_focus()

func _input(event: InputEvent) -> void:
	if radio_control == null or not radio_control.button_pressed or compiler_picker.visible:
		return
	if event.is_action_pressed("ui_cancel"):
		radio_control.button_pressed = false
		editor.grab_focus()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		get_viewport().set_input_as_handled()

func _add_button(parent: Control, label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _highlighter() -> CodeHighlighter:
	var result := CodeHighlighter.new()
	result.number_color = Color("#dcab80")
	result.function_color = Color("#9ac8e9")
	result.symbol_color = Color("#bcc9d3")
	result.member_variable_color = Color("#bddba0")
	result.add_color_region("//", "", Color("#81a58b"), true)
	result.add_color_region("/*", "*/", Color("#81a58b"))
	result.add_color_region("\"", "\"", Color("#e3bc8c"))
	result.add_color_region("'", "'", Color("#e3bc8c"))
	result.add_color_region("#", "", Color("#bca1e7"), true)
	for word in "if else for while do switch case default break continue return goto sizeof typedef enum struct union static inline extern const volatile unsigned signed void int char short long float double uint32_t int32_t uint16_t int16_t uint8_t int8_t bool".split(" "):
		result.add_keyword_color(word, Color("#bca1e7"))
	return result

func _prepare_project() -> void:
	source = project.path_join("main.c")
	DirAccess.make_dir_recursive_absolute(project)
	for header in SDK_HEADERS:
		var path := project.path_join("sdk").path_join(header)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var bundled := "res://guest_sdk/".path_join(header)
		if FileAccess.file_exists(bundled):
			DirAccess.copy_absolute(bundled, path)
	if not FileAccess.file_exists(source) and FileAccess.file_exists(TEMPLATE_PATH):
		DirAccess.copy_absolute(TEMPLATE_PATH, source)
	_reload()

func _reload() -> void:
	if not editor.editable:
		return
	if editor.text != saved_text:
		status.text = "Save the current edits before reloading."
		return
	if FileAccess.file_exists(source):
		saved_text = FileAccess.get_file_as_string(source)
		editor.text = saved_text
		editor.clear_breakpointed_lines()
		status.text = "Loaded main.c."

func _save() -> bool:
	if FileAccess.file_exists(source):
		var disk := FileAccess.get_file_as_string(source)
		if disk != saved_text and disk != editor.text:
			if editor.text == saved_text:
				_reload()
			else:
				status.text = "main.c also changed on disk. Resolve both edits in the project folder."
				return false
	if not _write(source, editor.text):
		status.text = "Could not save main.c."
		return false
	saved_text = editor.text
	status.text = "Saved main.c."
	return true

func _write(path: String, contents: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	return file != null and file.store_string(contents)

func _set_compiler(path: String) -> void:
	var error := Toolchain.check(path)
	if not error.is_empty():
		status.text = error
		return
	clang = path
	var config := ConfigFile.new()
	config.set_value("llvm", "clang", clang)
	config.save(SETTINGS)
	var args := PackedStringArray([clang])
	args.append_array(Toolchain.arguments(project))
	args.append_array(["-c", source])
	_write(project.path_join("compile_commands.json"), JSON.stringify([{
		"directory": project, "file": source, "arguments": Array(args),
	}], "\t"))
	status.text = "LLVM selected. Build to check WASM compatibility."

func _download() -> void:
	installer.install()

func _installed(path: String, error: String) -> void:
	if error.is_empty():
		_set_compiler(path)
	else:
		status.text = error

func _editor_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.is_command_or_control_pressed():
		match event.keycode:
			KEY_S: _save()
			KEY_SPACE: _complete()
			KEY_ENTER: _build(event.shift_pressed)
			_: return
		editor.accept_event()

func _build(debug: bool) -> void:
	if worker != null:
		return
	var error := Toolchain.check(clang)
	if not error.is_empty():
		status.text = error + " Use LLVM… or Download LLVM."
		return
	if not FileAccess.file_exists(project.path_join("sdk/c/robot_devices.h")):
		status.text = "Robot SDK missing. Build bot_motor_host and reopen the game."
		return
	if not _save():
		return
	build_serial += 1
	var directory := project.path_join(".build/%d-%d" % [started, build_serial])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		status.text = "Could not create a build directory."
		return
	var snapshot := directory.path_join("main.c")
	if not _write(snapshot, editor.text):
		status.text = "Could not write the build snapshot."
		return
	var wasm := directory.path_join("main.wasm")
	var text := editor.text
	var compiler := clang
	var workspace := project
	status.text = "Building main.c…"
	diagnostics.clear()
	_start_job(func(): return Toolchain.build(compiler, workspace, snapshot, wasm, debug),
		_finish_build.bind(debug, wasm, text, snapshot))

func _start_job(task: Callable, finish: Callable) -> void:
	worker = Thread.new()
	if worker.start(task) != OK:
		worker = null
		status.text = "Could not start the LLVM worker."
		return
	_update_controls()
	while worker.is_alive():
		await get_tree().process_frame
	var result: Variant = worker.wait_to_finish()
	worker = null
	finish.call(result)
	_update_controls()

func _finish_build(result: Dictionary, debug: bool, wasm: String, text: String, snapshot: String) -> void:
	if result.has("error"):
		diagnostic_source = text
		status.text = "Build failed. Select a source diagnostic and press Enter to jump."
		var pattern := RegEx.create_from_string("^(.+):(\\d+):(\\d+):")
		for line in String(result.error).split("\n", false):
			var index := diagnostics.add_item(line.strip_edges())
			var location := pattern.search(line)
			if location and location.get_string(1).replace("\\", "/").nocasecmp_to(snapshot) == 0 and editor.text == text:
				diagnostics.set_item_metadata(index, Vector2i(int(location.get_string(3)) - 1, int(location.get_string(2)) - 1))
		return
	if debug and editor.text != text:
		status.text = "Source changed during the build. Build again to debug this revision."
		return
	robot.select_program(wasm)
	robot.run_program(debug)
	if not debug:
		status.text = "Built main.c. See the trial yard for runtime status."
		return
	var state: Dictionary = robot.debug_request("inspect")
	if not state.get("ok", false):
		status.text = "The VM rejected the debug build. See the trial yard status."
		robot.stop_program()
		return
	source_map = result.lines
	editor.editable = false
	var functions: Dictionary = robot.debug_request("functions")
	for function in range(int(functions.get("count", 0))):
		var code: Dictionary = robot.debug_request("code %d" % function)
		instructions[function] = code.get("instructions", [])
	_bind_breakpoints()
	_on_stop(state)
	if bound_lines.values().any(func(line: int) -> bool: return line >= 0):
		_resume("run")

func _jump_to_diagnostic(index: int) -> void:
	if editor.text != diagnostic_source:
		status.text = "Source changed after this build. Rebuild to refresh diagnostics."
		return
	var location: Variant = diagnostics.get_item_metadata(index)
	if location is Vector2i and location.y >= 0 and location.y < editor.get_line_count():
		editor.set_caret_line(location.y)
		editor.set_caret_column(location.x)
		editor.center_viewport_to_caret()
		editor.grab_focus()

func _complete() -> void:
	if worker != null or not editor.editable or not Toolchain.check(clang).is_empty():
		return
	var line := editor.get_caret_line()
	var column := editor.get_caret_column()
	var text := editor.text
	var snapshot := project.path_join(".completion.c")
	if not _write(snapshot, text):
		return
	var byte_column := editor.get_line(line).left(column).to_utf8_buffer().size() + 1
	var compiler := clang
	var workspace := project
	_start_job(func(): return Toolchain.complete(compiler, workspace, snapshot, line + 1, byte_column),
		_show_completions.bind(text, line, column))

func _show_completions(matches: PackedStringArray, text: String, line: int, column: int) -> void:
	if editor.text != text or editor.get_caret_line() != line or editor.get_caret_column() != column or not editor.has_focus():
		return
	var identifier := RegEx.create_from_string("^[a-zA-Z_][a-zA-Z_0-9]*$")
	var shown := {}
	for item in matches:
		var name := item.get_slice(" : ", 0)
		if identifier.search(name) and not shown.has(name):
			shown[name] = true
			editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, name, name)
	editor.update_code_completion_options(true)

func _bind_breakpoints() -> void:
	var requested := editor.get_breakpointed_lines()
	var candidates: Dictionary = {}
	for function in instructions:
		var previous := -1
		var code: Array = instructions[function]
		for index in code.size():
			var location: Dictionary = source_map.get(int(code[index][0]), {})
			var line := _editor_line(location)
			if line >= 0 and line != previous:
				if not candidates.has(line):
					candidates[line] = PackedStringArray()
				candidates[line].append("%d %d" % [function, index])
			previous = line
	bound_lines.clear()
	var points := PackedStringArray()
	var lines := candidates.keys()
	lines.sort()
	for wanted in requested:
		var index := lines.bsearch(wanted)
		if index == lines.size():
			bound_lines[wanted] = -1
		else:
			var actual: int = lines[index]
			if not bound_lines.values().has(actual):
				points.append_array(candidates[actual])
			bound_lines[wanted] = actual
	var response: Dictionary = robot.debug_request("breakpoints %d %s" % [points.size(), " ".join(points)])
	if not response.get("ok", false):
		bound_lines.clear()
		status.text = "The VM could not bind the requested breakpoints."
	elif not stop.is_empty():
		_show_stop()

func _editor_line(location: Dictionary) -> int:
	if String(location.get("file", "")).get_file() == "main.c":
		return int(location.line) - 1
	return -1

func _location(frame: Dictionary) -> Dictionary:
	var code: Array = instructions.get(int(frame.function), [])
	var index := int(frame.instruction)
	return source_map.get(int(code[index][0]), {}) if index < code.size() else {}

func _on_stop(state: Dictionary) -> void:
	if state.get("finished", false):
		robot.stop_program()
		status.text = "Program finished."
		return
	var paused: Variant = state.get("stop")
	if not paused is Dictionary:
		status.text = "No debugger stop was reported."
		return
	stop = paused
	var frames: Array = stop.get("frames", [])
	if step_budget > 0 and stop.reason == "step" and not frames.is_empty():
		var location := _location(frames[0])
		var deeper := frames.size() > step_depth
		var same_line := location == step_location and frames.size() == step_depth
		if not location.is_empty() and not same_line and (step_mode == "into" or not deeper):
			step_budget = 0
		elif step_budget > 1:
			step_budget -= 1
			if robot.debug_resume(stop.id, step_mode):
				stop = {}
				return
	step_budget = 0
	_show_stop()
	_update_controls()

func _show_stop() -> void:
	editor.clear_executing_lines()
	var frames: Array = stop.get("frames", [])
	var summary := PackedStringArray()
	for frame in frames:
		var location := _location(frame)
		var description := "WASM function %d, instruction %d" % [frame.function, frame.instruction]
		if not location.is_empty():
			description = "%s:%d   (%s)" % [location.file.get_file(), location.line, description]
		summary.append(description)
		summary.append("  VM local slots  " + str(frame.locals))
	if not frames.is_empty():
		var line := _editor_line(_location(frames[0]))
		if line >= 0 and line < editor.get_line_count():
			editor.set_line_as_executing(line, true)
			editor.set_caret_line(line)
			editor.center_viewport_to_caret()
	var bindings := PackedStringArray()
	for requested in bound_lines:
		var actual: int = bound_lines[requested]
		if actual < 0:
			bindings.append("line %d unbound" % (requested + 1))
		elif actual != requested:
			bindings.append("%d → %d" % [requested + 1, actual + 1])
	status.text = "Paused (%s)" % stop.reason
	if not bindings.is_empty():
		status.text += " · Breakpoints " + ", ".join(bindings)
	inspection.text = "\n".join(summary)
	inspection.show()

func _pause() -> void:
	robot.debug_request("pause")

func _resume(mode: String) -> void:
	if stop.is_empty():
		return
	var frames: Array = stop.get("frames", [])
	step_location = _location(frames[0]) if not frames.is_empty() else {}
	step_depth = frames.size()
	step_mode = mode
	step_budget = 200 if mode != "run" else 0
	if robot.debug_resume(stop.id, mode):
		stop.clear()
		editor.clear_executing_lines()
		status.text = "Running with debugger." if mode == "run" else "Stepping…"
		_update_controls()

func _reset_debug() -> void:
	stop.clear()
	instructions.clear()
	source_map.clear()
	bound_lines.clear()
	step_budget = 0
	editor.editable = true
	editor.clear_executing_lines()
	inspection.hide()
	_update_controls()

func _update_controls() -> void:
	for button in build_buttons:
		button.disabled = worker != null
	for mode in debug_buttons:
		debug_buttons[mode].disabled = not robot.debugging or (
			not stop.is_empty() if mode == "pause" else stop.is_empty() or stop.get("reason") == "trap"
		)

func _exit_tree() -> void:
	_restore_world_clock()
	if worker != null:
		worker.wait_to_finish()
