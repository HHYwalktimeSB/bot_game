extends SceneTree

const CollectionWorld := preload("res://collection_world.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("run_checks")

func check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		printerr(description)

func physics_ready() -> void:
	await physics_frame
	await physics_frame

func run_checks() -> void:
	var yard := CollectionWorld.new()
	root.add_child(yard)
	var robot := CharacterBody3D.new()
	yard.add_child(robot)
	yard.robot = robot
	await physics_ready()
	var empty := yard.sample().split(" ")
	var range_sample := empty[0].hex_decode()
	var lidar := empty[1].hex_decode()
	check(range_sample[2] == 1 and range_sample.decode_u16(14) == 8000, "Empty range")
	check(lidar[22] == 61 and lidar.slice(23).count(0) == 122, "Empty lidar beam array")
	check(yard.sample().split(" ")[0] == "-", "Read between range refreshes")
	yard.make_box(Vector3(0, 0.4, -4), Vector3(1, 0.8, 0.2), Color.GRAY)
	yard.make_resource(Vector3(0, 0.25, -5), 1, 1.0)
	yard.make_resource(Vector3(3, 0.25, -0.5), 2, 1.0)
	var near_item := yard.make_resource(Vector3(0, 0.25, -1.35), 3, 6.0)
	await physics_ready()
	yard.tick = 30
	var frames := yard.sample().split(" ")
	var seen := frames[2].hex_decode()
	check(seen[22] == 1 and seen[25] == 3, "Recognition filters occluded and off-axis resources")
	var track := seen.decode_u16(23)
	check(track > 0 and frames[3].hex_decode().decode_u16(16) == track, "Grip associates observed track")
	check(frames[0].hex_decode().decode_u16(14) == 1140, "Distance to front surface")
	check(yard.angle_distance(0, 0.5) == 0, "Obstacle beyond range")
	check(yard.angle_distance(PI, 8) == 0, "Opposite sensor direction")
	check(frames[0].hex_decode().decode_u32(6) == 11, "Range sequence follows its sample period")
	yard.apply_action(1, track)
	check(yard.grip == 4 and yard.reason == 5 and yard.resources.has(near_item), "Overweight grasp leaves resource")
	yard.apply_action(0, track)
	near_item.set_meta("mass", 2.0)
	robot.position.x = 0.3
	await physics_ready()
	yard.apply_action(1, track)
	check(yard.grip == 4 and yard.reason == 2, "Misaligned grasp")
	yard.apply_action(0, track)
	robot.position.z = 2
	await physics_ready()
	yard.apply_action(1, track)
	check(yard.grip == 4 and yard.reason == 1, "Out-of-range grasp")
	yard.apply_action(0, track)
	robot.position = Vector3.ZERO
	await physics_ready()
	yard.apply_action(1, track)
	yard.apply_action(1, track)
	check(yard.grip == 2 and yard.held == near_item and not yard.resources.has(near_item), "Atomic and idempotent pickup")
	yard.apply_action(2, track)
	yard.apply_action(2, track)
	check(yard.grip == 3 and yard.delivered == 1 and yard.held == null, "Delivery increments once")
	yard.apply_action(1, track)
	check(yard.grip == 4 and yard.reason == 4, "Previously picked target rejected")
	for body in yard.resources:
		body.queue_free()
	yard.resources.clear()
	yard.tracks.clear()
	# Use an empty quadrant to exercise the full capacity.
	robot.rotation.y = PI
	for i in 19:
		var angle := deg_to_rad(-42.0 + 84.0 * i / 18.0)
		yard.make_resource(Vector3(sin(angle) * 8, 0.25, cos(angle) * 8), 1, 1.0)
	await physics_ready()
	yard.tick = 60
	var truncated := yard.resource_frame()
	check(truncated[3] == 1 and truncated[22] == 16 and truncated.size() == 183, "Candidate batch truncation")
	var first := truncated.decode_u16(23)
	yard.tick = 150
	var renewed := yard.resource_frame()
	check(renewed.decode_u16(23) != first, "Expired tracks get a new identifier")
	if failures == 0:
		print("Collection sensor checks passed.")
	quit(int(failures > 0))
