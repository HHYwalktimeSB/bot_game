extends SceneTree

var failures := 0
const Stream = preload("res://chunk_physics.gd")

func check(ok: bool, title: String) -> void:
	if not ok:
		if failures < 5:
			push_error(title)
		failures += 1

func _initialize() -> void:
	call_deferred("run")

func area(polys: Array) -> float:
	var total := 0.0
	for poly in polys:
		for i in range(1,poly.size()-1):
			total += absf((poly[i]-poly[0]).cross(poly[i+1]-poly[0]))/2
	return total

func run() -> void:
	var demo = preload("res://legacy_stream.tscn").instantiate()
	demo.save_slot = "res://build/city_test"
	root.add_child(demo)
	for i in 15:
		await physics_frame
	var m: Stream = demo.stream
	var home: Dictionary = m.city_layout.districts[m.city_layout.starter]
	check(home.profile.starter and home.profile.tier == "small","starter tier")
	check(demo.actors[0].position.distance_to(Vector3(home.center.x,2,home.center.y))<0.01,"spawn clear")
	var plans := {}
	var totals := {}
	var pieces := {}

	for cell in m.floors:
		var tile: StaticBody3D = m.floors[cell]
		check(tile.has_node("District"),"missing visuals")
		var data: Dictionary = m.active[cell].data
		check(data == m.generate_cell(cell),"determinism")

		for p in data.buildings:
			plans[p.id] = p
			totals[p.id] = totals.get(p.id,0.0)+p.part.get_area()
			pieces[p.id] = pieces.get(p.id,0)+1
			var center: Vector2 = p.part.get_center()
			var ray := PhysicsRayQueryParameters3D.create(Vector3(center.x,30,center.y),Vector3(center.x,-1,center.y))
			var hit := tile.get_world_3d().direct_space_state.intersect_ray(ray)
			check(not hit.is_empty() and hit.collider == tile and absf(hit.position.y-p.size.y)<0.01,"building collision")
	var split := 0
	var driven := false
	demo.set_physics_process(false)
	var actor: CharacterBody3D = demo.actors[0]
	for p in plans.values():
		if not m.available(m.cell_at(p.origin-Vector3(12,0,12))) or not m.available(m.cell_at(p.origin+Vector3(12,0,12))):
			continue
		check(absf(totals[p.id]-p.footprint.get_area())<0.02,"seam area")
		if pieces[p.id]>1:
			split += 1
		if not driven and p.origin.distance_to(actor.position)<90 and p.origin.distance_to(demo.actors[1].position)>30:
			actor.position = p.entrance + Vector3.UP*2
			var dir: Vector3 = (p.origin-p.entrance).normalized()
			m.advance(actor, dir*2400, 1.0/60, 2)
			var dist: float = (actor.position-p.entrance).dot(dir)
			check(absf(dist-3)<0.1,"high speed impact: "+str(dist))
			driven = true
	check(driven and split>0,"coverage")
	print("Demo: ", plans.size()," buildings, ",split," complete split buildings")
	var initial := actor.position
	var cell := m.cell_at(initial)
	var snapshot: Array = m.active[cell].data.buildings.duplicate(true)
	for body in demo.actors:
		m.untrack(body)
	m.refresh(10000000)
	m.refresh(10000066)
	await physics_frame
	check(m.floors.is_empty(),"release")
	m.track(actor,"player")
	for i in 14:
		await physics_frame
	check(m.active[cell].data.buildings == snapshot,"load after release")
	demo.set_physics_process(true)
	m.track(demo.actors[1],"robot")
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_C
	demo._unhandled_key_input(key)
	for i in 16:
		await physics_frame
	var near := m.cell_at(actor.position)
	var far := m.cell_at(demo.actors[1].position)
	check(near != far and m.available(near) and m.available(far),"remote physics")
	check(m.floors[near].has_node("District") and not m.floors[far].has_node("District"),"remote rendering")
	key.keycode = KEY_TAB
	demo._unhandled_key_input(key)
	for i in 3:
		await physics_frame
	check(m.floors[far].has_node("District") and not m.floors[near].has_node("District"),"camera switch")
	key.keycode = KEY_E
	demo._unhandled_key_input(key)
	for i in 3:
		await physics_frame
	check(m.active[far].data.state.has("marked") and m.floors[far].has_node("District"),"persist mark")
	key.keycode = KEY_F
	for site in m.city_layout.districts[0].sites:
		demo._unhandled_key_input(key)
		for tick in 12:
			await physics_frame
		var cell_id := m.cell_at(site.structure.origin)
		check(m.available(cell_id) and m.floors[cell_id].has_node("District"),"facility view")
		var top: Vector3 = site.structure.origin + Vector3.UP*20
		var ray := PhysicsRayQueryParameters3D.create(top,top-Vector3.UP*22)
		var hit := actor.get_world_3d().direct_space_state.intersect_ray(ray)
		check(not hit.is_empty() and absf(hit.position.y-9)<0.01,"facility collider")
	demo.free()
	for s in range(10):
		verify_layout(s)
	print("City failures: ",failures)
	quit(int(failures>0))

func verify_layout(s: int) -> void:
	var m := Stream.new()
	check(m.configure_world(s,"res://build/city_test"),"setup")
	var layout := m.city_layout
	for i in layout.districts.size():
		var city: Dictionary = layout.districts[i]
		var n := ceili(city.radius/32.0)
		if i == 0:
			check(city.sites.size()==2,"large city facilities")
		for site in city.sites:
			for x in range(site.lots.position.x,site.lots.end.x):
				for y in range(site.lots.position.y,site.lots.end.y):
					check(layout.lot_plan(i,Vector2i(x,y)).is_empty(),"reserved lot reused")
			for street in city.streets:
				check(layout.clip(street,site.pad).is_empty(),"street crosses site")
			for highway in layout.highways:
				check(layout.clip(highway,site.area).is_empty(),"highway crosses site")
			var r: Rect2 = site.area
			for mid in [Vector2(r.position.x,r.get_center().y),Vector2(r.end.x,r.get_center().y),Vector2(r.get_center().x,r.position.y),Vector2(r.get_center().x,r.end.y)]:
				check(on_street(city,mid),"missing perimeter street")
			var total := 0.0
			var lo := m.cell_at(Vector3(r.position.x,0,r.position.y))
			var hi := m.cell_at(Vector3(r.end.x,0,r.end.y))
			for x in range(lo.x,hi.x+1):
				for y in range(lo.y,hi.y+1):
					var data := m.generate_cell(Vector2i(x,y))
					for p in data.buildings:
						if p.id == site.structure.id:
							total += p.part.get_area()
			check(absf(total-site.structure.footprint.get_area())<0.02,"facility seam")
		var count := 0
		for x in range(-n,n):
			for z in range(-n,n):
				var p := layout.lot_plan(i,Vector2i(x,z))
				if p.is_empty():
					continue
				count += 1
				var lot := Rect2(city.center+Vector2(x,z)*32,Vector2.ONE*32)
				check(lot.grow(-3).encloses(p.footprint),"lot boundary")
				for road in layout.highways:
					check(layout.clip(road,p.footprint).is_empty(),"highway blocked")
		check(count>0,"empty town")
	for road in layout.highways:
		var start: Vector2 = road.a
		var end: Vector2 = road.b
		var mid := (start+end)/2
		check(not m.generate_cell(m.cell_at(Vector3(mid.x,0,mid.y))).highways.is_empty(),"stream highway")
		for point in [start,end]:
			var connected := false
			for district in layout.districts:
				var distance: float = district.center.distance_to(point)
				if distance <= district.radius and distance > district.radius-47 and on_street(district,point):
					connected = true
			check(connected,"perimeter connection")
		var rect := Rect2(start,Vector2.ZERO).expand(end).grow(road.width)
		var lo := m.cell_at(Vector3(rect.position.x,0,rect.position.y))
		var hi := m.cell_at(Vector3(rect.end.x,0,rect.end.y))
		var actual := 0.0
		for x in range(lo.x,hi.x+1):
			for z in range(lo.y,hi.y+1):
				actual += area(layout.clip(road,m.bounds(Vector2i(x,z))))
		check(absf(actual-start.distance_to(end)*road.width)<2.0,"highway area")
	m.free()


func on_street(city: Dictionary, point: Vector2) -> bool:
	for street in city.streets:
		if Geometry2D.get_closest_point_to_segment(point,street.a,street.b).distance_to(point)<0.01:
			return true
	return false

