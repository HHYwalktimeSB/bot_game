extends Node3D
const Animal = preload("res://house/stair_creature.gd")

var body := MeshInstance3D.new()
var marker := MeshInstance3D.new()

func _ready():
	var mesh := BoxMesh.new()
	mesh.size = Vector3(.55,.8,.55)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.ORANGE_RED
	mesh.material = mat
	body.mesh = mesh
	add_child(body)
	var orb := SphereMesh.new()
	orb.radius = .16
	orb.height = .32
	var light := StandardMaterial3D.new()
	light.albedo_color = Color.CYAN
	light.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	orb.material = light
	marker.mesh = orb
	add_child(marker)

func simulate(animal: Animal, player: Vector3, present: bool, beacon: Vector3, active: bool, beacon_radius: float, shout: bool, walking: bool, view: int) -> void:
	var visible := present and animal.feet().distance_to(player) <= 7. and animal.sees(player+Vector3.UP*1.1)
	var sounds := []
	if active: sounds.append({"id":1,"point":Vector2(beacon.x,beacon.z),"height":beacon.y,"radius":beacon_radius})
	if shout: sounds.append({"id":0,"point":Vector2(player.x,player.z),"height":player.y,"radius":30.})

	animal.tick(Vector2(player.x,player.z),visible,sounds,Callable(),player.y)
	body.position = animal.feet()+Vector3.UP*.4
	body.visible = walking or view != 1 or animal.elevation < 3.19
	marker.position = beacon+Vector3.UP*.35
	marker.visible = active and (walking or view != 1 or beacon.y < 3.19)


