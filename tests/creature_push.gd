extends SceneTree

var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1

func move(w: TerrainSpace, p: Vector2, step: Vector2, cmd: Dictionary, ticks: int, height := 0.) -> Vector2:
	for i in ticks:
		var row := {"id":1,"origin":p,"feet":Vector3(p.x+step.x,height,p.y+step.y)}
		cmd.creatures = [row]
		if not w.advance_world(cmd):
			check(false,"rejected")
			break
		p = row.resolved
		var feet: Vector3 = w.state().feet
		if height == 0 and p.distance_to(Vector2(feet.x,feet.z)) < .7209:
			check(false,"overlap")
			break
	return p

func _initialize() -> void:
	var w := TerrainSpace.new()
	check(w.spawn(Vector3.ZERO),"spawn for rounding")
	var distant := {"id":42,"origin":Vector2(-30126,19533),"feet":Vector3(-30126,0,19533),"residual":Vector2(.000634,.000819)}
	check(w.advance_world({"creatures":[distant]}),"64 km diagonal rounding")
	distant.residual = Vector2(.002,0)
	check(not w.advance_world({"creatures":[distant]}),"reject excess residual")
	var right := {"move":Vector2.RIGHT}
	check(w.spawn(Vector3.ZERO),"spawn")
	var p := move(w,Vector2.RIGHT,Vector2.ZERO,right,30)
	check(absf(w.state().feet.x-.279)<.001 and p.x==1 and w.state().stamina==100,"blocked")
	right.shove = true
	p = move(w,p,Vector2.LEFT*.04,right,20)
	check(p.x>2 and w.state().stamina<100,"opposed shove")
	check(w.add_wall(8,Rect2(3,-1,1,2),0,2),"wall")
	p = move(w,p,Vector2.ZERO,right,30)
	check(absf(p.x-2.599)<.001,"pinned")
	var stamina: float = w.state().stamina
	move(w,p,Vector2.ZERO,right,5)
	check(w.state().stamina>=stamina,"no cost when pinned")
	for load in [15,16]:
		check(w.spawn(Vector3.ZERO),"reset")
		p = move(w,Vector2.RIGHT,Vector2.LEFT*.05,{"pack":load},20)
		check((w.state().feet.x<-.5) == (load==15),"load threshold")
	check(w.spawn(Vector3.ZERO),"reset")
	move(w,Vector2.RIGHT,Vector2.ZERO,right,36,3.)
	check(w.state().feet.x>1.8,"different floor")
	check(w.spawn(Vector3(0,1.5,0)),"fall")
	move(w,Vector2.ZERO,Vector2.ZERO,{},40,.01)
	check(absf(w.state().feet.y-.81)<.001,"landing on creature")
	check(w.spawn(Vector3.ZERO),"chain")
	for i in 30:
		var front := {"id":1,"origin":Vector2(.721,0),"feet":Vector3(.721,0,0)}
		var back := {"id":2,"origin":Vector2(1.523,0),"feet":Vector3(1.523,0,0)}
		check(w.advance_world({"move":Vector2.RIGHT,"shove":true,"creatures":[front,back]}),"chain step")
		check(absf(w.state().feet.x)<.001 and back.resolved==back.origin,"no chain")
	# A float-rounded 0.48 m landing must not block traversal at its edge.
	w = TerrainSpace.new()
	check(w.spawn(Vector3(4,0,0)),"tread")
	check(w.add_wall(8,Rect2(0,-1,2,2),0,.48),"tread support")
	var top := move(w,Vector2.LEFT,Vector2.RIGHT*.04,{},40,.48)
	check(top.x>.59,"tread height round trip")
	# A float32 handoff at city coordinates must not eat the contact margin.
	w = TerrainSpace.new()
	check(w.spawn(Vector3(1700,0,2550)),"city")
	var animal := {"id":1,"origin":Vector2(1700,2551)}
	for i in 300:
		animal.feet = Vector3(animal.origin.x,0,animal.origin.y)
		check(w.advance_world({"move":Vector2.DOWN*.6,"shove":true,"creatures":[animal]}),"city step")
		animal.origin = animal.resolved
		if animal.origin.y-w.state().feet.z<.72:
			check(false,"accumulated penetration")
			break
	check(animal.origin.y>2560,"sustained push")
	for heavy in [false,true]:
		for drive in [false,true]:
			w = TerrainSpace.new()
			check(w.add_program(1,FileAccess.get_file_as_bytes("res://bin/drive.wasm"),Vector2.ZERO,false).is_empty(),"program")
			check(w.configure_robot(1,heavy) and w.spawn(Vector3(5,0,0)),"robot")
			if drive: w.radio(1,1000,1000)
			var contact := 2.201 if heavy else 1.201
			p = move(w,Vector2.UP*(contact+.1),Vector2.ZERO if drive else Vector2.DOWN*.04,{},60)
			var z: float = w.snapshots()[0].z
			check(z-p.y>=contact-.001,"robot overlap")
			if drive: check((p.y < -contact-.2)==heavy,"robot strength")
			else: check((z>.5)==(not heavy),"creature strength")
			check(w.snapshots().size()==1 and not w.robot_at(Vector3(p.x,0,p.y),.1),"no ghost")
	print("M5 push failures ",failures)
	quit(1 if failures else 0)
