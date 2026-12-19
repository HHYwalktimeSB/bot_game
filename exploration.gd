extends "res://streaming_demo.gd"

enum View { FIRST, THIRD, OVERHEAD }
const LABELS := ["First person", "Third person", "Overhead"]
var mode := View.THIRD
# Face the two robots south of the starting point.
var yaw := 2.68
var pitch := -0.24
const ARM_LENGTH := 4.2
const CAMERA_RADIUS := 0.2
const CLEARANCE := 0.05
var arm := ARM_LENGTH
var frame_seconds := 0.0
var outlines := false
var saved_mouse := Input.MOUSE_MODE_VISIBLE

func _ready() -> void:
	saved_mouse = Input.mouse_mode
	super()
	if not done:
		select_view(mode)

func _exit_tree() -> void:
	if not headless:
		Input.mouse_mode = saved_mouse

func select_view(next: View) -> void:
	mode = next
	if not headless:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if mode == View.OVERHEAD else Input.MOUSE_MODE_CAPTURED

func look(motion: Vector2) -> void:
	if mode == View.OVERHEAD: return
	yaw = wrapf(yaw-motion.x*0.0025,-PI,PI)
	pitch = clampf(pitch-motion.y*0.0025,-1.4,1.4)

func _unhandled_input(event: InputEvent) -> void:
	if done or mode == View.OVERHEAD: return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		look(event.screen_relative)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_key_input(event: InputEvent) -> void:
	if done or not event.is_pressed() or event.is_echo(): return
	match event.keycode:
		KEY_1: select_view(View.FIRST)
		KEY_2: select_view(View.THIRD)
		KEY_3: select_view(View.OVERHEAD)
		KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		KEY_F3: outlines = not outlines
		_: super(event)

func world_move(local: Vector2) -> Vector2:
	return local.limit_length().rotated(0.0 if mode == View.OVERHEAD else -yaw)

func controls() -> Dictionary:
	var cmd := super()
	cmd.move = world_move(cmd.move)
	return cmd

func _process(delta: float) -> void:
	frame_seconds = delta
	super(delta)

func camera_distance(eye: Vector3, direction: Vector3, height: float) -> float:
	# The simulation already prepares 5 m around the player. Never load a
	# district or advance the simulation from the camera.
	var length := ARM_LENGTH
	if direction.y < 0.0:
		length = minf(length,(height-0.13-CAMERA_RADIUS-CLEARANCE)/-direction.y)
	var hit := geo.world.cast_static_3d(eye,direction*length,CAMERA_RADIUS)
	if hit.is_empty(): return 0.0
	if hit.id:
		length = maxf(0.0,length*hit.time-CLEARANCE)
	# Clamp to safety immediately, smooth only the outward travel.
	return move_toward(minf(arm,length),length,frame_seconds*14.0)

func display_frame(alpha: float) -> void:
	super(alpha)
	var camera: Camera3D = $Camera
	var feet: Vector3 = previous[0][0].lerp(current[0][0],alpha)
	var height := lerpf(previous[0][2],current[0][2],alpha)
	var overhead := mode == View.OVERHEAD
	camera.near = 0.04
	camera.far = 180 if overhead else 70
	$WorldEnvironment.environment.fog_enabled = not overhead
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL if overhead else Camera3D.PROJECTION_PERSPECTIVE
	if overhead:
		camera.rotation = Vector3(deg_to_rad(-70),0,0)
	else:
		camera.rotation = Vector3(pitch,yaw,0)
		camera.position = feet + Vector3.UP * (height-0.13)
		if mode == View.THIRD:
			arm = camera_distance(camera.position,camera.basis.z,height)
			camera.position += camera.basis.z * arm
	if mode != View.THIRD: arm = ARM_LENGTH
	$Reticle.visible = mode == View.FIRST
	for id in views:
		var node: Node3D = views[id]
		if id == 0:
			var fade := 1.0-smoothstep(0.45,0.85,arm)
			node.visible = mode != View.FIRST and fade < 1.0
			var body: MeshInstance3D = node.get_child(0)
			var material: StandardMaterial3D = body.mesh.material
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if fade>0 else BaseMaterial3D.TRANSPARENCY_DISABLED
			material.albedo_color = Color(1,1,1,1.0-fade)
			node.scale.y = height
			node.position.y = feet.y+height*0.5
		var lines := node.get_node_or_null("Outline")
		if outlines and lines == null:
			lines = make_outline(id)
			node.add_child(lines)
		if lines != null: lines.visible = outlines
	$HUD.text = "%s   |   Tick %d   Stamina %.0f%s\n1 First   2 Third   3 Overhead   F3 Hulls   Esc Release   Click Capture\nWASD Move   Shift Run   Ctrl Crouch   Space Jump   E Vault   Arrows Robot   T Slow" % [
		LABELS[mode],step,geo.world.state().stamina,"   x0.1" if terminal else ""]

# Demo presets from Controller::configure. The parent scales unit height.
func make_outline(id: int) -> MeshInstance3D:
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.albedo_color = Color.CYAN
	mat.render_priority = 10
	mesh.surface_begin(Mesh.PRIMITIVE_LINES,mat)
	var radius := 0.32 if id == 0 else 0.8
	for z in ([-1,0,1] if id == 2 else [0]):
		for i in 32:
			var a := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/32)*radius + Vector3.BACK*float(z)
			var b := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/32)*radius + Vector3.BACK*float(z)
			for h in [-0.5,0.5]:
				mesh.surface_add_vertex(a+Vector3.UP*h)
				mesh.surface_add_vertex(b+Vector3.UP*h)
			if i%8 == 0:
				mesh.surface_add_vertex(a+Vector3.UP*0.5)
				mesh.surface_add_vertex(a-Vector3.UP*0.5)
	mesh.surface_end()
	var node := MeshInstance3D.new()
	node.name = "Outline"
	node.mesh = mesh
	return node


