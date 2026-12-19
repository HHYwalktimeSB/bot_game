extends Node

signal completed(path: String, error: String)
signal progress_changed(message: String)

const VERSION := "23.1.4"
const RELEASE_URL := "https://github.com/llvm/llvm-project/releases/download/llvmorg-" + VERSION + "/"
const ARCHIVE := "clang+llvm-" + VERSION + "-x86_64-pc-windows-msvc.tar.zst"
# Official LLVM release asset digest for the pinned Windows x64 archive.
const SHA256 := "1a3f2f998e230b5791cc4e2bfe11a1f7c07fe42c96ff44f227c9db0bedfaf091"

var active := false
var worker: Thread

static func supported() -> bool:
	return OS.has_feature("windows") and Engine.get_architecture_name() == "x86_64"

func install() -> void:
	if active or not supported():
		return
	var destination := ProjectSettings.globalize_path("user://toolchains/llvm-" + VERSION)
	var clang := destination.path_join("bin/clang.exe")
	if FileAccess.file_exists(clang) and FileAccess.get_file_as_string(destination.path_join(".verified")) == SHA256:
		completed.emit(clang, "")
		return
	active = true
	var staging := destination + "-%d" % Time.get_ticks_usec()
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		_fail("Could not create the LLVM download directory.")
		return
	var archive := staging.path_join(ARCHIVE)
	progress_changed.emit("Downloading LLVM %s from GitHub (264 MB)…" % VERSION)
	if not await _download(RELEASE_URL + ARCHIVE, archive):
		DirAccess.remove_absolute(archive)
		DirAccess.remove_absolute(staging)
		_fail("LLVM download failed. Retry or select an installed LLVM.")
		return
	progress_changed.emit("Verifying and extracting LLVM…")
	worker = Thread.new()
	if worker.start(_extract.bind(archive, staging, destination)) != OK:
		worker = null
		_fail("Could not start the LLVM installer.")
		return
	while worker.is_alive():
		await get_tree().process_frame
	var error: String = worker.wait_to_finish()
	worker = null
	active = false
	completed.emit(clang if error.is_empty() else "", error)

func _download(url: String, target: String) -> bool:
	var request := HTTPRequest.new()
	request.timeout = 1800.0
	request.body_size_limit = 300 * 1024 * 1024
	request.download_file = target
	add_child(request)
	if request.request(url, ["User-Agent: Robot-Test-Yard"]) != OK:
		request.queue_free()
		return false
	var response: Array = await request.request_completed
	request.queue_free()
	return response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200

func _extract(archive: String, staging: String, destination: String) -> String:
	if FileAccess.get_sha256(archive) != SHA256:
		DirAccess.remove_absolute(archive)
		DirAccess.remove_absolute(staging)
		return "LLVM archive failed SHA-256 verification."
	var unpacked := staging.path_join("llvm")
	if DirAccess.make_dir_recursive_absolute(unpacked) != OK:
		return "Could not create the LLVM installation directory."
	var tar := OS.get_environment("SystemRoot").path_join("System32/tar.exe")
	var output: Array = []
	if OS.execute(tar, ["-xf", archive, "-C", unpacked], output, true) != 0:
		return "Could not extract LLVM. " + "".join(output)
	DirAccess.remove_absolute(archive)
	var package := unpacked
	if not FileAccess.file_exists(package.path_join("bin/clang.exe")):
		for directory in DirAccess.get_directories_at(unpacked):
			var candidate := unpacked.path_join(directory)
			if FileAccess.file_exists(candidate.path_join("bin/clang.exe")):
				package = candidate
				break
	var check: String = preload("res://guest_toolchain.gd").check(package.path_join("bin/clang.exe"))
	if not check.is_empty():
		return check
	var marker := FileAccess.open(package.path_join(".verified"), FileAccess.WRITE)
	if marker == null or not marker.store_string(SHA256):
		return "Could not record the verified LLVM installation."
	marker.close()
	if DirAccess.rename_absolute(package, destination) != OK:
		return "Could not move LLVM into the toolchain directory."
	if package != unpacked:
		DirAccess.remove_absolute(unpacked)
	DirAccess.remove_absolute(staging)
	return ""

func _fail(error: String) -> void:
	active = false
	completed.emit("", error)

func _exit_tree() -> void:
	if worker != null:
		worker.wait_to_finish()
