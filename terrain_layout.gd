extends RefCounted

# M2a fixture. Coordinates are global lattice indices, independent of tile order.
# All geometry is submitted before any meshes are constructed.
const RIVER := Rect2(4, -64, 8, 128)
const WATER_Y := -0.55
const LADDER_BASE := Vector3(3.5, -0.875, 0)
const LADDER_EXIT := Vector3(4.6, 1.6, 0)
const SOLIDS := [
	[11, Rect2(4, -1.5, 8, 3), 1.3, 1.6],
	[12, Rect2(1.2, -2, 0.45, 4), -0.5, 0.98],
	[13, Rect2(-6, -6, 3, 2), 2.1, 2.35],
	[14, Rect2(12, -1.5, 2, 3), 0.0, 1.6],
]

static func elevation(x: int, z: int, seed_value: int) -> float:
	return WorldGenerator.elevation(x,z,seed_value)

static func tile(key: Vector2i, seed_value: int) -> PackedFloat64Array:
	var values := PackedFloat64Array()
	for j in 17:
		for i in 17:
			values.append(elevation(key.x * 16 + i, key.y * 16 + j, seed_value))
	return values

static func generate(space: TerrainSpace, seed_value := 42) -> bool:
	for x in [-1, 0]:
		for z in [-1, 0]:
			var key := Vector2i(x,z)
			if not space.add_tile(key, tile(key, seed_value)):
				return false
	for item in SOLIDS:
		if not space.add_wall(item[0], item[1], item[2], item[3]):
			return false
	space.add_water(20, RIVER, WATER_Y)
	return space.add_ladder(30, LADDER_BASE, LADDER_EXIT)

