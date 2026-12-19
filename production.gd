extends RefCounted

# One record per station cell. The clock and inventories share one checkpoint.
const DAY := 86400
signal installed(cell: Vector2i)
var seconds := 0.0
var stations := {}
var _path: String
var _cycle: int
var _rise: int
var _set: int
var _solar: int
var _battery: int
var _initial: int
var _cost: int
var _ore: int
var _capacity: int
var _last_save := 0.0
var _last_tick := 0.0
var _dirty := false

func setup(directory: String) -> bool:
	var cfg := ConfigFile.new()
	if cfg.load("res://production.cfg") != OK:
		return false
	_cycle = cfg.get_value("station","cycle_minutes") * 60
	_rise = cfg.get_value("station","sunrise") * 3600
	_set = cfg.get_value("station","sunset") * 3600
	# Watt-seconds keep partial Wh exact across save/load.
	_solar = cfg.get_value("station","solar_w")
	_battery = cfg.get_value("station","battery_wh") * 3600
	_initial = cfg.get_value("station","initial_wh") * 3600
	_cost = cfg.get_value("station","cost_wh") * 3600
	_ore = cfg.get_value("station","ore")
	_capacity = cfg.get_value("station","capacity")
	seconds = cfg.get_value("station","start_hour") * 3600.0
	if _cycle <= 0 or _rise < 0 or _set > DAY or _set <= _rise or _solar < 0 or _cost <= 0 or _battery < _cost or _initial < 0 or _initial > _battery or _capacity <= 0 or _ore < 0:
		return false
	_path = directory.path_join("production.bin")
	if FileAccess.file_exists(_path):
		var file := FileAccess.open(_path, FileAccess.READ)
		var snapshot = file.get_var(false) if file else null
		if not snapshot is Dictionary or snapshot.get("version") != 1 or not snapshot.get("stations") is Dictionary or not snapshot.get("seconds") is float:
			return false
		seconds = snapshot.seconds
		stations = snapshot.stations
		for s in stations.values():
			if not s is Dictionary or not s.has_all(["at","next","energy","ore","parts"]) or s.at > seconds + 0.000001 or s.next <= s.at:
				return false
	_last_save = seconds
	return true

func install(cell: Vector2i) -> void:
	if stations.has(cell):
		return
	var now := floori(seconds + 0.000001)
	stations[cell] = {"at":now,"next":now+_cycle,"energy":_initial,"ore":_ore,"parts":0}
	_dirty = true
	installed.emit(cell)

func tick(_index: int, elapsed: float) -> void:
	if elapsed > _last_tick:
		advance(elapsed-_last_tick)
		_last_tick = elapsed

func advance(delta: float) -> void:
	if delta <= 0 or not is_finite(delta):
		return
	seconds += delta
	_dirty = true
	if seconds - _last_save >= 600:
		var error := checkpoint()
		if error != OK:
			push_error(error_string(error))
			_last_save = seconds

@warning_ignore("integer_division")
func _sun(t: int) -> int:
	return t / DAY * (_set-_rise) + clampi(t % DAY - _rise,0,_set-_rise)

func _charge(s: Dictionary, until: int) -> void:
	s.energy = mini(_battery,s.energy + (_sun(until)-_sun(s.at))*_solar)
	s.at = until

func settle(cell: Vector2i) -> void:
	if not stations.has(cell):
		return
	var s: Dictionary = stations[cell]
	var now := floori(seconds + 0.000001)
	if now <= s.at:
		return
	# Work opportunities stay anchored to installation time. Missed cycles
	# cannot be spent later after an input delivery or output collection.
	while s.next <= now and s.ore > 0 and s.parts < _capacity:
		_charge(s,s.next)
		s.next += _cycle
		if s.energy >= _cost:
			s.energy -= _cost
			s.ore -= 1
			s.parts += 1
		elif _solar == 0:
			break
	if s.next <= now:
		s.next += (1 + (now-s.next)/_cycle)*_cycle
	_charge(s,now)

func inspect(cell: Vector2i) -> Dictionary:
	settle(cell)
	return stations.get(cell,{}).duplicate()

func service(cell: Vector2i) -> Error:
	if not stations.has(cell):
		return ERR_DOES_NOT_EXIST
	settle(cell)
	var s: Dictionary = stations[cell]
	s.collected = s.get("collected",0) + s.parts
	s.parts = 0
	s.ore = _ore
	_dirty = true
	return checkpoint()

func checkpoint() -> Error:
	if not _dirty:
		return OK
	var file := FileAccess.open(_path+".tmp",FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_var({"version":1,"seconds":seconds,"stations":stations})
	file.flush()
	var error := file.get_error()
	file.close()
	if error == OK:
		error = DirAccess.rename_absolute(_path+".tmp",_path)
	if error == OK:
		_dirty = false
		_last_save = seconds
	return error

