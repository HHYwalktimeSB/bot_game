extends RefCounted

const FLAGS := [
	"--target=wasm32-unknown-unknown", "-std=c11", "-O1",
	"-ffreestanding", "-fno-builtin", "-fno-jump-tables", "-nostdlib",
	"-mno-bulk-memory", "-mno-sign-ext", "-Xclang", "-disable-red-zone",
]
const LINK := [
	"-Wl,--no-entry", "-Wl,--export=robot_main_v1", "-Wl,--export-if-defined=robot_irq_v1",
	"-Wl,-z,stack-size=4096", "-Wl,--initial-memory=65536",
]

static func sibling(clang: String, name: String) -> String:
	return clang.get_base_dir().path_join(name + (".exe" if OS.has_feature("windows") else ""))

static func arguments(project: String, debug := true) -> PackedStringArray:
	var args := PackedStringArray(FLAGS)
	if debug:
		args.append_array(["-g", "-gdwarf-4"])
	args.append("-I" + project.path_join("sdk/c"))
	args.append("-I" + project.path_join("sdk/include"))
	args.append_array(["-iquote", project])
	return args

static func check(clang: String) -> String:
	if not FileAccess.file_exists(clang):
		return "Select an LLVM installation containing clang."
	for name in ["wasm-ld", "llvm-objdump"]:
		if not FileAccess.file_exists(sibling(clang, name)):
			return "LLVM installation is missing " + name + "."
	return ""

static func build(clang: String, project: String, source: String, wasm: String, debug: bool) -> Dictionary:
	var args := arguments(project, debug)
	if not debug:
		args.append("-Wl,--strip-all")
	args.append_array(PackedStringArray(LINK))
	args.append_array([source, "-o", wasm])
	var output: Array = []
	if OS.execute(clang, args, output, true) != 0:
		return {"error": "Clang could not build the program.\n" + "".join(output)}
	var error := RobotVM.new().start(FileAccess.get_file_as_bytes(wasm), false, false)
	if not error.is_empty():
		return {"error": "The VM rejected this build.\n" + error}
	if not debug:
		return {}
	output.clear()
	if OS.execute(sibling(clang, "llvm-objdump"), ["-d", "-l", wasm], output, true) != 0:
		return {"error": "".join(output)}
	var lines := source_lines("".join(output))
	if lines.values().all(func(location: Dictionary) -> bool: return location.file.get_file() != source.get_file()):
		return {"error": "LLVM did not produce a source map for the program."}
	return {"lines": lines}

static func complete(clang: String, project: String, source: String, line: int, column: int) -> PackedStringArray:
	var args := arguments(project)
	args.append_array(["-fsyntax-only", "-Xclang", "-code-completion-at=%s:%d:%d" % [source, line, column], source])
	var output: Array = []
	OS.execute(clang, args, output, true)
	var matches := PackedStringArray()
	for entry in "".join(output).split("\n"):
		if entry.begins_with("COMPLETION: "):
			matches.append(entry.trim_prefix("COMPLETION: ").strip_edges())
	return matches

static func source_lines(disassembly: String) -> Dictionary:
	var source_pattern := RegEx.create_from_string("^; (.+?):(\\d+)(?::\\d+)?$")
	var instruction_pattern := RegEx.create_from_string("^\\s*([0-9a-fA-F]+):\\s+[0-9a-fA-F]{2}\\b")
	var locations := {}
	var location := {}
	for entry in disassembly.split("\n"):
		var text := entry.strip_edges()
		if text.ends_with(">:") or (text.begins_with("; ") and text.ends_with("():")):
			location = {}
		var source := source_pattern.search(text)
		if source:
			location = {"file": source.get_string(1).replace("\\", "/"), "line": int(source.get_string(2))}
		var instruction := instruction_pattern.search(entry)
		if instruction and not location.is_empty() and location.line > 0:
			locations[instruction.get_string(1).hex_to_int()] = location
	return locations

