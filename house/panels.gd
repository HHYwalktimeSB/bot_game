extends RefCounted

# Millimetres. Each wall runs along increasing X or Z.
const X = 0
const Z = 1

static func wall(axis:int, fixed:int, start:int, end:int, thickness:int, holes:Array = []) -> Dictionary:
	return {"axis":axis, "fixed":fixed, "lo":start, "hi":end, "t":thickness, "holes":holes}

static func solve(walls:Array) -> Dictionary:
	var nodes := {}
	for w in walls:
		w.a = w.lo
		w.b = w.hi
		w.cuts = w.holes.duplicate()
		if w.axis != X:
			continue
		for v in walls:
			if v.axis == Z and v.fixed >= w.lo and v.fixed <= w.hi and w.fixed >= v.lo and w.fixed <= v.hi:
				nodes[Vector2i(v.fixed,w.fixed)] = true
	for p in nodes:
		var arms := {}
		for w in walls:
			var u:int = p[w.axis]
			if p[1-w.axis] != w.fixed or u < w.lo or u > w.hi:
				continue
			if u < w.hi:
				arms[w.axis] = w
			if u > w.lo:
				arms[w.axis+2] = w
		var mask := 0
		for arm in arms:
			mask |= 1 << arm
		nodes[p] = mask
		# Through wall wins a tee. X owns corners and crosses.
		var owner := Z if mask in [11,14] else X
		for axis in [X,Z]:
			var other:int = 1-axis
			var half:int = arms.get(other,arms.get(other+2)).t >> 1
			var u:int = p[axis]
			if arms.has(axis) and arms.has(axis+2):
				if axis == owner:
					continue
				if is_same(arms[axis],arms[axis+2]):
					arms[axis].cuts.append(Rect2i(u-half,0,half*2,3000))
					continue
			var inset:int = -half if axis == owner else half
			if arms.has(axis):
				arms[axis].a = u+inset
			if arms.has(axis+2):
				arms[axis+2].b = u-inset
	return nodes

# Compressed U strips. Merge neighbouring strips with identical solid V spans.
static func split(base:Rect2i, holes:Array) -> Array:
	var xs := [base.position.x,base.end.x]
	var cuts := []
	for h in holes:
		var r := base.intersection(h)
		if r.has_area():
			cuts.append(r)
			xs.append(r.position.x)
			xs.append(r.end.x)
	xs.sort()
	cuts.sort_custom(func(a,b): return a.position.y < b.position.y)
	var out := []
	var prev := {}
	for i in range(1,xs.size()):
		var x:int = xs[i-1]
		if x == xs[i]:
			continue
		var y := base.position.y
		var next := {}
		for j in range(cuts.size()+1):
			var stop := base.end.y
			if j < cuts.size():
				var c:Rect2i = cuts[j]
				if x < c.position.x or x >= c.end.x:
					continue
				stop = c.position.y
			if stop > y:
				var key := Vector2i(y,stop)
				if prev.has(key):
					out[prev[key]].end.x = xs[i]
					next[key] = prev[key]
				else:
					next[key] = out.size()
					out.append(Rect2i(x,y,xs[i]-x,stop-y))
			if j < cuts.size():
				y = maxi(y,cuts[j].end.y)
		prev = next
	return out
