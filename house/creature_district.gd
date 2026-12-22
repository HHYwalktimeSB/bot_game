extends "res://house/district.gd"

const Animal = preload("res://house/district_creature.gd")
const ROOM := Vector3(6,3.2,-6)
var animal: Animal
var presentation := preload("res://house/creature_view.gd").new()
var selected := 0
var beacon: Vector3
var beacon_radius := 0.
var active := true
var shout := false
var follow := true
var auto_floor := true

func _ready():
	super()
	if transforms.is_empty(): return
	animal = Animal.new(Vector2(entry.x,entry.z),seed_value)
	if not animal.setup_district(self):
		push_error("Creature district initialization failed")
		get_tree().quit(1)
		return
	add_child(presentation)
	# The test beacon is audible across the selected lots, even at opposite
	# ends of the district. Ordinary shouts keep their local range.
	var extent: Rect2 = plans[0].footprint
	for plan in plans: extent = extent.merge(plan.footprint)
	beacon_radius = extent.size.length()+12.
	select_house(0)
	set_view(1)

func select_house(i: int):
	selected = posmod(i,transforms.size())
	beacon = transforms[selected]*ROOM
	active = true

func select_street():
	var door: Vector3 = transforms[selected]*Animal.PORTAL
	var p := Vector2(door.x,door.z)
	var best := INF
	for road in city.districts[city_id].streets:
		var q := Geometry2D.get_closest_point_to_segment(p,road.a,road.b)
		if p.distance_squared_to(q) < best:
			best = p.distance_squared_to(q)
			beacon = Vector3(q.x,0,q.y)
	active = true

func set_view(n: int):
	super(n)
	if follow and not walking:
		distance = 19.
		pitch = 1.16
		orbit()

func _input(e):
	super(e)
	if e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_LEFT: select_house(selected-1)
			KEY_RIGHT: select_house(selected+1)
			KEY_U: select_house(selected)
			KEY_R: select_street()
			KEY_J:
				beacon = transforms[selected]*Vector3(3,0,3)
				active = true
			KEY_B: active = not active
			KEY_G:
				if walking:
					active = false
					shout = true
			KEY_F:
				follow = not follow
				auto_floor = follow
				if not walking: set_view(1)
			KEY_1,KEY_2,KEY_3: auto_floor = false
			KEY_M:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				get_tree().change_scene_to_file("res://creature_demo.tscn")

func simulate(player: Vector3,present: bool):
	presentation.simulate(animal,player,present,beacon,active,beacon_radius,shout,walking,view)
	shout = false

func _physics_process(dt):
	if animal == null: return
	super(dt)
	simulate(space.state().feet if walking else entry,walking)
	if not walking and follow:
		orbit_center = Vector3(animal.position.x,0,animal.position.y)
		var floor_view := 2 if animal.elevation > 1.65 else 1
		if auto_floor and floor_view != view: set_view(floor_view)
		orbit()
	var lot := animal.building(animal.feet())
	var where := "street" if lot < 0 else "house %d" % (lot+1)
	label.text = "M5 %s   %s   %.2f m   Beacon %d/%d %s   %.1f m\nLeft/Right house   U upstairs   J outside   R street   B toggle\nF follow   1/2/3 floors   Tab walk   G shout   M city" % [
		animal.Mode.keys()[animal.mode],where,animal.elevation,selected+1,plans.size(),
		("on" if active else "off"),animal.feet().distance_to(beacon)]
