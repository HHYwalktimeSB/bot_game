extends RefCounted

# Lazy eight-way A*. Every edge sweeps the body, including diagonals.
const CELL := 0.5
const BUDGET := 20
const LIMIT := 4096
const DIRS := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP,
	Vector2i(1,1), Vector2i(-1,1), Vector2i(-1,-1), Vector2i(1,-1)]

var origin: Vector2
var target: Vector2
var frontier: Array[Vector3] = []
var costs := {}
var parents := {}
var closed := {}
var path: Array[Vector2] = []
var retry := 0

func reset() -> void:
	frontier.clear()
	costs.clear()
	parents.clear()
	closed.clear()
	path.clear()
	retry = 0

func enqueue(cell: Vector2i, cost: float) -> void:
	costs[cell] = cost
	var distance := (origin + Vector2(cell)*CELL).distance_to(target)
	var entry := Vector3(cell.x, cell.y, cost + distance*1.2)
	var index := frontier.bsearch_custom(entry, func(a,b): return a.z > b.z)
	frontier.insert(index,entry)

func expand(clear: Callable, approach: Callable) -> void:
	for i in BUDGET:
		if frontier.is_empty() or closed.size() >= LIMIT:
			reset()
			retry = 60
			return
		var entry := frontier.pop_back() as Vector3
		var cell := Vector2i(entry.x,entry.y)
		if closed.has(cell): continue
		closed[cell] = true
		var p := origin + Vector2(cell)*CELL
		if approach.call(p,target-p):
			# Store in reverse order so reached waypoints pop in O(1).
			while cell != Vector2i.ZERO:
				path.append(origin + Vector2(cell)*CELL)
				cell = parents[cell]
			frontier.clear()
			return
		for dir: Vector2i in DIRS:
			var next := cell + dir
			var delta := Vector2(dir)*CELL
			var cost: float = costs[cell] + delta.length()
			if closed.has(next) or cost >= costs.get(next,INF): continue
			if not clear.call(p,delta): continue
			parents[next] = cell
			enqueue(next,cost)

func waypoint(pos: Vector2, goal: Vector2, clear: Callable, approach: Callable) -> Vector2:
	if approach.call(pos,goal-pos):
		if not costs.is_empty() or retry > 0: reset()
		return goal
	if retry > 0 and target.distance_to(goal) > 1.5: reset()
	if retry > 0:
		retry -= 1
		return pos
	# Finish a pending search even if the emitter moves during planning.
	if not path.is_empty() and target.distance_to(goal) > 1.5:
		reset()
	if path.is_empty():
		if frontier.is_empty():
			reset()
			origin = pos
			target = goal
			enqueue(Vector2i.ZERO,0.)
		expand(clear,approach)
	while not path.is_empty() and pos.distance_to(path.back()) < .001:
		path.pop_back()
	if path.is_empty(): return pos
	for i in 8:
		if path.size() <= 1 or not clear.call(pos,path[-2]-pos): break
		path.pop_back()
	return path.back()
