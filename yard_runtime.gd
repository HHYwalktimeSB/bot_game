extends Node3D
# The scene's simulation owner outlives all robot and resource views.
const STEP := 1.0/60.0
var space: TerrainSpace
var state := {}
var program := ""
var layout := 0
var spawn: Transform3D
var elapsed := 0.0
var testing := false
var views := {}
var radio_enabled := true

func start(bytes: PackedByteArray, path: String, origin: Transform3D, yard: int, test: bool) -> String:
	var next := TerrainSpace.new()
	if not next.load_yard(yard):
		return "Cannot initialize geometry"
	var error := next.add_program(1, bytes, Vector2.ZERO, yard != 0)
	if not error.is_empty():
		return error
	space = next
	program = path
	layout = yard
	spawn = origin
	global_transform = origin
	testing = test
	elapsed = 0
	state = space.snapshots()[0]
	rebuild_views()
	return ""

func stop() -> void:
	space = null
	state = {}
	for view in views.values():
		if is_instance_valid(view):
			view.queue_free()
	views.clear()

func rebuild_views() -> void:
	if not layout:
		return
	for shape in space.yard_shapes():
		if is_instance_valid(views.get(shape.id)) or not shape.visible:
			continue
		var view := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		var rect: Rect2 = shape.rect
		mesh.size = Vector3(rect.size.x,shape.height,rect.size.y)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.95,0.66,0.15) if shape.resource else Color.SLATE_GRAY
		mesh.material = mat
		view.mesh = mesh
		var center := rect.get_center()
		view.position = Vector3(center.x,shape.height/2,center.y)
		add_child(view)
		views[shape.id] = view
	if not is_instance_valid(views.get(0)):
		var marker := MeshInstance3D.new()
		var disk := CylinderMesh.new()
		disk.top_radius = 0.65
		disk.bottom_radius = 0.65
		disk.height = 0.014
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.14,0.65,0.42)
		disk.material = mat
		marker.mesh = disk
		add_child(marker)
		views[0] = marker

func _physics_process(delta: float) -> void:
	if space == null or state.finished or not state.error.is_empty():
		return
	elapsed += delta
	while elapsed + 0.000001 >= STEP:
		elapsed = maxf(0, elapsed - STEP)
		var axes := Input.get_vector("ui_left","ui_right","ui_up","ui_down") if radio_enabled else Vector2.ZERO
		space.radio(1,roundi((-axes.y+axes.x)*1000),roundi((-axes.y-axes.x)*1000))
		space.step_programs()
		var prev := state
		state = space.snapshots()[0]
		if state.held and is_instance_valid(views.get(state.held)):
			views[state.held].queue_free()
			views.erase(state.held)
		if state.action or state.status != prev.status:
			print("collection tick=%d status=%d track=%d grip=%d delivered=%d" %
				[state.tick-1,state.status,state.track,state.grip,state.delivered])
		if testing and (state.finished or state.tick >= 6900 or not state.error.is_empty()):
			get_tree().quit(0 if state.finished and state.delivered == 1 and state.error.is_empty() else 1)
			return
		if state.finished or not state.error.is_empty():
			return
