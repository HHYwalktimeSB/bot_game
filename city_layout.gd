extends RefCounted

const Layout = preload("res://wasteland_layout.gd")
var starter: int
var highways := []
var districts := []
var generator: WorldGenerator
const KINDS := ["物流仓库","游客中心","研究实验室","数据中心","机场","矿场"]

func decorate(plan: Dictionary) -> Dictionary:
	if not plan.is_empty():
		plan.kind = KINDS[plan.kind_index]
		plan.erase("kind_index")
	return plan

func setup(world: Dictionary, world_seed: int, cfg: ConfigFile, source: WorldGenerator) -> bool:
	generator = source
	starter = world.starter
	var width := float(cfg.get_value("city","highway_width_m",10.0))
	for edge in world.roads:
		highways.append(road(world.links[edge][0], world.links[edge][1], width))
	for i in world.cities.size():
		var city: Dictionary = world.cities[i]
		var sites := generator.sites(i)
		for site in sites:
			var lots: Rect2i = site.lots
			site.structure = decorate(site.structure)
			site.kind = site.structure.kind
			site.area = Rect2(city.pos+Vector2(lots.position)*Layout.STEP,Vector2(lots.size)*Layout.STEP)
			var pad: Rect2 = site.area.grow(-5)
			site.pad = pad
			site.strip = Rect2(pad.position+Vector2(3,3),Vector2(pad.size.x-6,pad.size.y*0.44))
		var streets := []
		for segment in generator.streets(i):
			streets.append(road(segment[0],segment[1],Layout.ROAD))
		districts.append({"profile":city,"sites":sites,"center":city.pos,"radius":city.radius,
			"streets":streets,"primary":KINDS[posmod(world_seed+i,4)]})
	return true

func road(a: Vector2, b: Vector2, width: float) -> Dictionary:
	var normal := (b-a).normalized().orthogonal() * width / 2
	return {"a":a,"b":b,"width":width,"polygon":PackedVector2Array([a+normal,b+normal,b-normal,a-normal])}

func clip(segment: Dictionary, rect: Rect2) -> Array:
	var end := rect.end
	return Geometry2D.intersect_polygons(segment.polygon, PackedVector2Array([
		rect.position, Vector2(end.x,rect.position.y), end, Vector2(rect.position.x,end.y)]))

func lot_plan(i: int, lot: Vector2i) -> Dictionary:
	return decorate(generator.lot(i,lot))

func populate(data: Dictionary) -> void:
	var rect: Rect2 = data.bounds
	data.highways = []
	data.streets = []
	data.buildings = []
	data.sites = []
	for edge in data.roads:
		data.highways.append_array(clip(highways[edge.y-1],rect))
	for i in data.cities:
		var city: Dictionary = districts[i]
		for site in city.sites:
			if rect.intersects(site.pad):
				data.sites.append(site)
		for street in city.streets:
			data.streets.append_array(clip(street,rect))
	for plan in generator.buildings(rect):
		plan.part = rect.intersection(plan.footprint)
		data.buildings.append(decorate(plan))

func attach_colliders(tile: StaticBody3D, data: Dictionary) -> void:
	for plan in data.buildings:
		var part: Rect2 = plan.part
		var center := part.get_center()
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(part.size.x,plan.size.y,part.size.y)
		collision.shape = shape
		collision.position = Vector3(center.x,shape.size.y/2,center.y)-tile.global_position
		collision.set_meta("building_id",plan.id)
		tile.add_child(collision)


# Opt-in district. Keep the city's road-facing lot transform and exclude reserved
# sites and footprints narrower than the 9 m eaves.
func residential_plans(city_id:int, count:int) -> Array:
	var district:Dictionary = districts[city_id]
	var radius:float = district.radius
	var center:Vector2 = district.center
	var plans := []
	for plan in generator.buildings(Rect2(center-Vector2.ONE*radius,Vector2.ONE*radius*2)):
		if plan.id.x != city_id or plan.kind_index >= 4 or minf(plan.size.x,plan.size.z)<9:
			continue
		var offset:Vector2 = plan.footprint.get_center()-center
		plan.distance_sq = offset.length_squared()
		plan.kind = "住宅"
		plan.erase("kind_index")
		plan.size = Vector3(8.2,8.4,8.2)
		plan.footprint = Rect2(Vector2(plan.origin.x,plan.origin.z)-Vector2.ONE*4.1,Vector2.ONE*8.2)
		plans.append(plan)
	plans.sort_custom(func(a,b): return a.distance_sq < b.distance_sq)
	return plans.slice(0,count)
