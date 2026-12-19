extends Node3D

const DELIVERY_RADIUS := 0.65
const GRIP_TIP := 0.90
const GRIP_REACH := 0.60
const GRIP_LATERAL := 0.23
const TRACK_LIFETIME := 90
const PERIODS := [3, 12, 30, 6, 1]
const SIZES := [16, 145, 183, 22, 22]
const LIDAR_COUNT := 61
const RESOURCE_MAX := 16

var robot: CharacterBody3D
var home: Vector3
var tick := 0
var resources: Array[StaticBody3D] = []
var tracks: Dictionary = {}
var next_track := 1
var held: StaticBody3D
var grip := 0
var reason := 0
var last_action := Vector2i.ZERO
var delivered := 0

func configure(body: CharacterBody3D, layout: int) -> void:
	robot = body
	home = body.position
	var side := 1.0 if layout == 1 else -1.0
	var offset := 0.0 if layout == 1 else 0.5
	make_box(Vector3(0.05 * side, 0.45, -2.6 + offset),
		Vector3(0.90, 0.9, 1.25 + offset), Color.SLATE_GRAY)
	make_box(Vector3(3.5 * side, 0.45, -2.6 + offset),
		Vector3(0.40, 0.9, 1.35), Color.SLATE_GRAY)
	make_resource(Vector3(1.2 * side, 0.25, -5.2 + offset), 1, 2.0)
	make_resource(Vector3(4.5 * side, 0.25, -5.9), 2, 3.0)
	var hidden := make_resource(Vector3(-3.0 * side, 0.25, -6.1), 3, 2.5)
	make_box(hidden.position + Vector3(0, 0.2, 1.5), Vector3(2.5, 0.9, 0.45), Color.SLATE_GRAY)
	var marker := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = DELIVERY_RADIUS
	disc.bottom_radius = DELIVERY_RADIUS
	disc.height = 0.014
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.14, 0.65, 0.42)
	disc.material = material
	marker.mesh = disc
	add_child(marker)
	marker.position = Vector3(home.x, 0.01, home.z)

func make_box(center: Vector3, size: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(collision)
	var visual := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	mesh.material = material
	mesh.size = size
	visual.mesh = mesh
	body.add_child(visual)
	add_child(body)
	body.position = center
	return body

func make_resource(center: Vector3, category: int, mass: float) -> StaticBody3D:
	var body := make_box(center, Vector3(0.42, 0.50, 0.42), Color(0.95, 0.66, 0.15))
	body.set_meta("category", category)
	body.set_meta("mass", mass)
	body.set_meta("movable", true)
	resources.append(body)
	return body

func local_offset(point: Vector3) -> Vector3:
	var p := robot.to_local(point)
	return Vector3(-p.z, -p.x, p.y)

func cast_ray(origin: Vector3, end: Vector3) -> Dictionary:
	var ray := PhysicsRayQueryParameters3D.create(origin, end, 1, [robot.get_rid()])
	ray.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(ray)

func visible_target(origin: Vector3, target: StaticBody3D) -> bool:
	return cast_ray(origin, target.global_position).get("collider") == target

func angle_distance(angle: float, distance: float) -> int:
	var origin := robot.to_global(Vector3(0, 0.34, 0))
	var direction := -robot.global_basis.z * cos(angle) - robot.global_basis.x * sin(angle)
	var hit := cast_ray(origin, origin + direction * distance)
	if hit.is_empty():
		return 0
	if hit.normal == Vector3.ZERO:
		return -1
	return maxi(1, roundi(origin.distance_to(hit.position) * 1000.0))

func frame(kind: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(SIZES[kind - 1])
	bytes[0] = 1
	bytes[1] = kind
	bytes.encode_u16(4, bytes.size())
	bytes.encode_u32(6, sample_sequence(kind, tick))
	bytes.encode_u32(10, tick)
	return bytes

func sample_sequence(kind: int, at_tick: int) -> int:
	@warning_ignore("integer_division")
	var sequence: int = at_tick / int(PERIODS[kind - 1]) + 1
	return sequence

func encode_pose(bytes: PackedByteArray) -> void:
	bytes.encode_s16(14, roundi((home.z - robot.position.z) * 1000))
	bytes.encode_s16(16, roundi((home.x - robot.position.x) * 1000))
	bytes.encode_s16(18, roundi(cos(robot.rotation.y) * 10000))
	bytes.encode_s16(20, roundi(sin(robot.rotation.y) * 10000))

func resource_frame() -> PackedByteArray:
	var bytes := frame(3)
	encode_pose(bytes)
	for body in tracks.keys():
		if tick - tracks[body].seen >= TRACK_LIFETIME:
			tracks.erase(body)
	var candidates: Array[Dictionary] = []
	var origin := robot.to_global(Vector3(0, 0.48, 0))
	for body in resources:
		var offset := local_offset(body.global_position)
		if offset.length_squared() > 100 or offset.x <= 0 or absf(offset.y) > offset.x:
			continue
		if not visible_target(origin, body):
			continue
		if not tracks.has(body):
			tracks[body] = {"id": next_track, "seen": tick}
			next_track = next_track % 65535 + 1
		tracks[body].seen = tick
		candidates.append({"body": body, "offset": offset, "d2": offset.length_squared(),
			"id": tracks[body].id})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.d2 < b.d2 or (a.d2 == b.d2 and a.id < b.id))
	bytes[3] = int(candidates.size() > RESOURCE_MAX)
	bytes[22] = mini(candidates.size(), RESOURCE_MAX)
	for i in bytes[22]:
		var candidate := candidates[i]
		var base := 23 + 10 * i
		var offset: Vector3 = candidate.offset
		bytes.encode_u16(base, candidate.id)
		bytes[base + 2] = candidate.body.get_meta("category")
		bytes[base + 3] = 100
		bytes.encode_s16(base + 4, roundi(offset.x * 1000))
		bytes.encode_s16(base + 6, roundi(offset.y * 1000))
		bytes.encode_s16(base + 8, roundi(offset.z * 1000))
	return bytes

func contact_result(body: StaticBody3D) -> int:
	var p := local_offset(body.global_position)
	if p.x < GRIP_TIP or Vector2(p.x - GRIP_TIP, p.y).length() > GRIP_REACH:
		return 1
	if absf(p.y) > GRIP_LATERAL:
		return 2
	if not visible_target(robot.to_global(Vector3(0, 0.30, -GRIP_TIP)), body):
		return 3
	return 0

func grip_frame() -> PackedByteArray:
	var bytes := frame(4)
	bytes[14] = grip
	bytes[15] = reason
	var closest := INF
	for body in resources:
		if contact_result(body):
			continue
		var p := local_offset(body.global_position)
		if p.length_squared() >= closest:
			continue
		closest = p.length_squared()
		bytes[3] = 1
		var track_id: int = tracks[body].id if tracks.has(body) and tick - tracks[body].seen < TRACK_LIFETIME else 0
		bytes.encode_u16(16, track_id)
		bytes.encode_s16(18, roundi((p.x - GRIP_TIP) * 1000))
		bytes.encode_s16(20, roundi(p.y * 1000))
	return bytes

func sample() -> String:
	var frames := PackedStringArray(["-", "-", "-", "-", "-"])
	if tick % PERIODS[0] == 0:
		var range_sample := frame(1)
		var mm := angle_distance(0.0, 8.0)
		range_sample[2] = 3 if mm < 0 else int(mm == 0)
		range_sample.encode_u16(14, 8000 if mm == 0 else maxi(mm, 0))
		frames[0] = range_sample.hex_encode()
	if tick % PERIODS[1] == 0:
		var lidar := frame(2)
		encode_pose(lidar)
		lidar[22] = LIDAR_COUNT
		for i in LIDAR_COUNT:
			lidar.encode_u16(23 + 2 * i, maxi(0, angle_distance(deg_to_rad(-90 + 3 * i), 12.0)))
		frames[1] = lidar.hex_encode()
	if tick % PERIODS[2] == 0:
		frames[2] = resource_frame().hex_encode()
	if tick % PERIODS[3] == 0:
		frames[3] = grip_frame().hex_encode()
	var pose := frame(5)
	encode_pose(pose)
	frames[4] = pose.hex_encode()
	tick += 1
	return " ".join(frames)

func apply_action(action: int, track: int) -> String:
	var command := Vector2i(action, track)
	if command == last_action:
		return ""
	last_action = command
	if action == 1 and held == null:
		reason = 4
		for body in resources:
			if not tracks.has(body) or tracks[body].id != track or tick - tracks[body].seen >= TRACK_LIFETIME:
				continue
			reason = contact_result(body)
			if reason == 0 and (body.get_meta("mass") > 5.0 or not body.get_meta("movable")):
				reason = 5
			if reason == 0:
				held = body
				resources.erase(body)
				tracks.erase(body)
				body.collision_layer = 0
				body.hide()
				grip = 2
				return "Grabbed track %d. Returning to delivery." % track
			break
		grip = 4
		return "Grab failed for track %d (reason %d)." % [track, reason]
	if action == 2 and held != null:
		if Vector2(robot.position.x - home.x, robot.position.z - home.z).length() > DELIVERY_RADIUS:
			return "Delivery rejected. Robot is outside the delivery zone."
		held.queue_free()
		held = null
		grip = 3
		delivered += 1
		return "Delivered %d resource." % delivered
	return ""
