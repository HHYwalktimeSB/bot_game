extends RefCounted

const STEP := 32
const RADIUS := 80
const ROAD := 6
# Local X is frontage, local +Z faces the road.
const TYPES := {
	"物流仓库": [Vector3(18, 6, 12), Color("bb7949")],
	"矿场": [Vector3(16, 8, 14), Color("805443")],
	"游客中心": [Vector3(12, 4, 8), Color("819966")],
	"研究实验室": [Vector3(14, 6, 10), Color("89afbd")],
	"数据中心": [Vector3(12, 10, 12), Color("526985")],
	"逃生站": [Vector3(10, 6, 8), Color("ffbf36")]
}

static func generate(world_seed: int) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var lots: Array[Vector2i] = []
	for x in range(-2, 2):
		for z in range(-2, 2):
			lots.append(Vector2i(x, z))
	var buildings: Array[Dictionary] = []
	# Reserve a station entrance one turn away from the central spawn.
	var station := Vector2i(rng.randi_range(-1, 0), [-2, 1][rng.randi() % 2])
	lots.erase(station)
	buildings.append(plan("逃生站", station, 0 if station.y < 0 else 2, 0))
	var kinds := TYPES.keys()
	kinds.pop_back()
	for i in range(lots.size()):
		var lot: Vector2i = lots.pop_at(rng.randi_range(0, lots.size() - 1))
		buildings.append(plan(kinds[i % kinds.size()], lot, rng.randi_range(0, 3), rng.randi_range(0, 2)))
	return buildings

static func plan(kind: String, lot: Vector2i, turns: int, damage: int) -> Dictionary:
	var size: Vector3 = TYPES[kind][0]
	var front := Vector3.BACK.rotated(Vector3.UP, turns * PI / 2).round()
	var center := Vector3(lot.x + 0.5, 0, lot.y + 0.5) * STEP
	var entrance := center + front * STEP / 2
	return {"kind": kind, "size": size, "turns": turns, "damage": damage,
		"entrance": entrance, "origin": entrance - front * (ROAD / 2 + 2 + size.z / 2)}
