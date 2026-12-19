extends SceneTree

const Prototype = preload("res://exploration.gd")
const Scene = preload("res://exploration.tscn")
const Baseline = preload("res://streaming_demo.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var demo: Prototype = Scene.instantiate()
	var reference := Baseline.instantiate()
	var slot := "user://exploration_tests/%d_%d/" % [OS.get_process_id(),Time.get_ticks_usec()]
	demo.visuals = true
	reference.visuals = false
	for scene in [demo,reference]:
		scene.save_slot = slot+scene.name
		root.add_child(scene)
		scene.set_process(false)
	var ok := check_views(demo) and check_camera(demo) and compare_replay(demo,reference) and compare_frames(slot)
	print("M3.20 camera, views and replay ",ok)
	demo.free()
	reference.free()
	quit(0 if ok else 1)

func press(demo: Prototype, key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	demo._unhandled_key_input(event)
	demo.display_frame(1.0)

func check_views(demo: Prototype) -> bool:
	if demo.done or demo.mode != Prototype.View.THIRD: return false
	var camera: Camera3D = demo.get_node("Camera")
	var feet: Vector3 = demo.current[0][0]
	if camera.position.distance_to(feet)<3: return false
	press(demo,KEY_1)
	if demo.views[0].visible or camera.projection != Camera3D.PROJECTION_PERSPECTIVE: return false
	if not camera.position.is_equal_approx(feet+Vector3.UP*1.62): return false
	demo.look(Vector2(130,4500))
	demo.display_frame(0.5)
	var forward := -camera.basis.z
	if not demo.world_move(Vector2.UP).is_equal_approx(Vector2(forward.x,forward.z).normalized()): return false
	if absf(demo.pitch)>1.401 or demo.world_move(Vector2.ONE).length()>1.00001: return false
	var heading := demo.yaw
	press(demo,KEY_3)
	demo.look(Vector2(90,90))
	if demo.yaw!=heading or demo.world_move(Vector2.UP)!=Vector2.UP: return false
	if camera.projection!=Camera3D.PROJECTION_ORTHOGONAL or not demo.views[0].visible: return false
	press(demo,KEY_F3)
	for node in demo.views.values():
		if not node.get_node("Outline").visible: return false
	press(demo,KEY_F3)
	press(demo,KEY_2)
	return demo.views[0].visible and not demo.views[0].get_node("Outline").visible and demo.step==0

func check_camera(demo: Prototype) -> bool:
	var camera: Camera3D = demo.get_node("Camera")
	var feet: Vector3 = demo.current[0][0]
	var eye := feet+Vector3.UP*1.62
	var world := demo.geo.world
	demo.pitch = 0
	demo.yaw = 0
	demo.frame_seconds = 1.0/60
	var wall := Rect2(feet.x-3,feet.z+0.33,6,0.02)
	if not world.add_wall(9000001,wall,0,4): return false
	demo.display_frame(1)
	if absf(demo.arm-0.08)>0.002 or demo.views[0].visible: return false
	for i in range(-90,91,3):
		demo.yaw = deg_to_rad(i)
		demo.display_frame(1)
		if camera.position.z+demo.CAMERA_RADIUS>wall.position.y+0.001: return false
	demo.yaw = 0
	demo.display_frame(1)
	if not world.remove_wall(9000001): return false
	demo.display_frame(1)
	if demo.arm<=0.08 or demo.arm>=1: return false
	for i in 20: demo.display_frame(1)
	if not is_equal_approx(demo.arm,4.2) or not demo.views[0].visible: return false
	# A low obstacle does not occlude a horizontal view, but a downward sweep hits it.
	if not world.add_wall(9000002,Rect2(feet.x-1,feet.z+1,2,2),0,1): return false
	demo.display_frame(1)
	if not is_equal_approx(demo.arm,4.2): return false
	demo.pitch = 0.55
	demo.display_frame(1)
	var corner := Vector3(feet.x,1,feet.z+1)
	if demo.arm>=2 or camera.position.distance_to(corner)<demo.CAMERA_RADIUS: return false
	if not world.remove_wall(9000002): return false
	press(demo,KEY_1)
	return camera.position.is_equal_approx(eye) and world.state().tick==0

func compare_replay(demo: Prototype, reference: Node) -> bool:
	# Issue identical world commands regardless of the active camera.
	for i in 120:
		if i%10==0:
			press(demo,[KEY_1,KEY_2,KEY_3][(i/10)%3])
		var cmd := {"move":Vector2.RIGHT if i<60 else Vector2.LEFT,"jump":i==12,"crouch":i>=95}
		for scene in [reference,demo]:
			scene.geo.world.radio(2,200,250)
			if not scene.geo.advance_world(cmd.duplicate()): return false
		demo.capture()
		demo.display_frame(0.5)
		if demo.geo.world.state()!=reference.geo.world.state() or demo.geo.world.snapshots()!=reference.geo.world.snapshots():
			printerr("Replay mismatch on tick ",i+1)
			return false
	return demo.geo.world.state().tick==120 and demo.geo.world.state().height<1.1

func compare_frames(slot: String) -> bool:
	var expected := {}
	for fps in [30,60,120]:
		var demo: Prototype = Scene.instantiate()
		demo.visuals = true
		demo.save_slot = slot+str(fps)
		root.add_child(demo)
		demo.set_process(false)
		for attempt in 100:
			demo._process(0.0)
			if not demo.warming: break
		press(demo,KEY_SPACE)
		for frame in fps:
			if frame == fps/2: press(demo,KEY_1)
			demo._process(1.0/fps)
		var result := {"player":demo.geo.world.state(),"fleet":demo.geo.world.snapshots()}
		demo.free()
		if result.player.tick!=60 or (not expected.is_empty() and result!=expected):
			printerr("Frame timing mismatch at ",fps)
			return false
		expected = result
	return true

