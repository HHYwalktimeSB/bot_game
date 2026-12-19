extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var scene = preload("res://chunk_preview.tscn").instantiate()
	root.add_child(scene)
	scene.set_process(false)
	scene.chunks.set_process(false)
	scene.chunks.refresh(0)
	for t in range(1, 21):
		scene._process(1.0)
		scene.chunks.refresh(t)
	scene.chunks.refresh(90)
	var separated: bool = scene.chunks.active.size() == 268
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	scene._unhandled_key_input(key)
	for t in range(91,111):
		scene._process(1.0)
		scene.chunks.refresh(t)
	scene.chunks.refresh(180)
	var merged: bool = scene.chunks.active.size() == 121
	print("Preview separated: ", separated, ", recalled: ", merged)
	quit(int(not (separated and merged)))
