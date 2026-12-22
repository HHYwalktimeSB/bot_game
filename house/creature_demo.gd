extends "res://house/preview.gd"

const Animal = preload("res://house/stair_creature.gd")
const UPSTAIRS := Vector3(6,3.2,-6)
var animal := Animal.new(Vector2(3,2),42)
var parts := []
var presentation := preload("res://house/creature_view.gd").new()
var beacon := UPSTAIRS
var active := true
var shout := false
var initialized := false

func register_box(pos: Vector3, size: Vector3):
	super(pos,size)
	parts.append(AABB(pos-size*.5,size))

func _ready():
	super()
	initialized = animal.setup(parts)
	if not initialized:
		push_error("M5 house setup failed")
		return
	add_child(presentation)
	set_view(1)

func _input(e):
	super(e)
	if e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_U, KEY_J:
				beacon = UPSTAIRS if e.keycode == KEY_U else entry
				active = true
			KEY_B: active = not active
			KEY_G: shout = walking
			KEY_H: get_tree().change_scene_to_file("res://creature_demo.tscn")

func simulate(player: Vector3, present: bool) -> void:
	presentation.simulate(animal,player,present,beacon,active,24.,shout,walking,view)
	shout = false

func _physics_process(dt):
	if not initialized: return
	super(dt)
	simulate(space.state().feet if walking else entry,walking)
	var location := "off" if not active else ("upstairs" if beacon == UPSTAIRS else "entrance")
	label.text = "M5 %s   %.2f m   Beacon: %s\nU upstairs / J entrance / B toggle   G shout   Tab walk   1/2/3 floors   H city" % [animal.Mode.keys()[animal.mode],animal.elevation,location]

