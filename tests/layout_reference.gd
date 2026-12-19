extends SceneTree
const Stream = preload("res://chunk_physics.gd")

func _initialize():
	var ok := true
	for seed_value in [42, -17, 913]:
		var m := Stream.new()
		if not m.configure_world(seed_value, "res://build/layout-regression"):
			quit(1)
			return
		var rows := PackedStringArray()
		var cells := {Vector2i.ZERO:true,Vector2i(124,124):true,Vector2i(62,62):true}
		rows.append("config %s %d" % [FileAccess.get_sha256("res://world.cfg"),m._world.starter])
		for city in m._world.cities:
			rows.append("city %s %s %.2f" % [city.tier,city.pos,city.radius])
			var home := m.cell_at(Vector3(city.pos.x,0,city.pos.y))
			for x in range(-1,2):
				for z in range(-1,2):
					cells[home+Vector2i(x,z)] = true
		for edge in m._world.roads:
			rows.append("edge %s %s" % [edge,m._world.links[edge]])
		for district in m.city_layout.districts:
			for site in district.sites:
				rows.append("site %s %s" % [site.kind,site.structure.footprint])
		for cell in cells:
			var data := m.generate_cell(cell)
			for b in data.buildings:
				rows.append("lot %s %s %s %s %s %d %d" % [cell,b.id,b.kind,b.footprint,b.size,b.turns,b.damage])
		rows.sort()
		var file := "res://tests/layout_%d.txt" % seed_value
		var snapshot := "\n".join(rows)+"\n"
		if "--record-reference" in OS.get_cmdline_user_args():
			FileAccess.open(file,FileAccess.WRITE).store_string(snapshot)
		elif FileAccess.get_file_as_string(file) != snapshot:
			printerr("generator mismatch ",seed_value)
			FileAccess.open("res://build/layout_%d.txt" % seed_value,FileAccess.WRITE).store_string(snapshot)
			ok = false
		m.free()
	print("Layout fixtures ",ok)
	quit(0 if ok else 1)
