extends RefCounted
const P = preload("res://house/panels.gd")

static func door(center:int) -> Rect2i:
	return Rect2i(center-500,0,1000,2200)

static func win(center:int,width:int=2000) -> Rect2i:
	return Rect2i(center-(width>>1),900,width,1400)

static func layout(upper:bool) -> Array:
	var walls := [
		P.wall(P.X,0,0,8000,200,[win(3000,1000) if upper else door(3000),win(6000)]),
		P.wall(P.X,8000,0,8000,200,[win(6000)]),
		P.wall(P.Z,0,0,8000,200,[win(1000,1000)]),
		P.wall(P.Z,8000,0,8000,200,[win(2000),win(6000)]),
		P.wall(P.X,2000,0,2000,100),
		P.wall(P.Z,2000,0,2000,100,[door(1000)])]
	if upper:
		walls.append(P.wall(P.Z,4800,0,8000,100,[door(2000),door(6000)]))
		walls.append(P.wall(P.X,4000,4800,8000,100))
	else:
		walls.append(P.wall(P.Z,3500,4000,8000,100))
		walls.append(P.wall(P.X,4000,3500,8000,100,[door(5500)]))
	return walls
