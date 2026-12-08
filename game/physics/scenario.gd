class_name PhysicsScenario
extends RefCounted
## Skenario fisika standar OpenCue: bangun BilliardsSimulation dari data
## Dictionary, jalankan sampai semua bola rest (atau batas waktu), lalu
## kembalikan hasil ringkas yang deterministik untuk benchmark/regresi.
##
## Format data input:
##   {
##     "name": "draw_shot",            # opsional, nama skenario
##     "max_seconds": 60.0,            # opsional, batas waktu simulasi
##     "config": {"ball_friction": 0.06},  # opsional, override PhysicsConfig
##     "balls": [
##       {"id": 1, "position": Vector2(0.50, 0.635),
##        "velocity": Vector2.ZERO, "spin": Vector3.ZERO},
##       {"id": 2, "position": Vector2(0.90, 0.635)}
##     ],
##     "shots": [
##       {"id": 1, "direction": Vector2.RIGHT, "speed": 2.5,
##        "offset": Vector2(0.0, -0.65)}
##     ]
##   }
## - "balls": id (int) dan position (Vector2) wajib; velocity/spin default nol.
##   Urutan entri "balls" pada input TIDAK berpengaruh: bola selalu
##   dipasang ke simulasi terurut naik menurut id (kanonik, ADR 0002),
##   karena resolusi tabrakan di BilliardsSimulation bersifat sekuensial
##   per urutan array bola.
## - "shots": id bola yang dipukul, direction arah tembakan, speed kecepatan
##   awal sesudah pukulan (m/s), offset titik pukul dalam satuan jari-jari
##   bola (sesuai BilliardsSimulation.cue_strike). Tembakan diterapkan
##   berurutan pada awal simulasi.
## - position/velocity/direction/offset juga menerima Array [x, y] atau
##   Dictionary {"x": ..., "y": ...}, dan spin menerima [x, y, z] /
##   {"x": ..., "y": ..., "z": ...}, agar data dari JSON bisa dipakai.
##
## Format hasil run() (Dictionary):
##   {
##     "name": String,
##     "settled": bool,            # true bila rest sebelum batas waktu
##     "simulation_time": float,   # waktu simulasi akhir (detik)
##     "shots_applied": int,       # tembakan yang berhasil diterapkan
##     "balls": [{"id": int, "position": Vector2, "pocketed": bool,
##                "active": bool}, ...],   # terurut menaik berdasarkan id
##     "event_counts": {"collision": int, "cushion": int, "jaw": int,
##                      "pocket": int, "settled": int, ...},
##     "total_events": int
##   }
##
## run() selalu membangun BilliardsSimulation baru dari data yang sama,
## sehingga pemanggilan berulang dengan data yang sama menghasilkan
## hasil yang identik persis (deterministik).

## Jenis event yang selalu ada pada event_counts, dalam urutan tetap.
const _KNOWN_EVENT_TYPES: Array[String] = [
	"collision", "cushion", "jaw", "pocket", "settled",
]

var scenario_name: String = ""

var _balls_data: Array = []
var _shots_data: Array = []
var _config_overrides: Dictionary = {}
var _max_seconds: float = 60.0


func _init(data: Dictionary = {}) -> void:
	scenario_name = str(data.get("name", ""))
	var balls_value: Variant = data.get("balls", [])
	if balls_value is Array:
		_balls_data = balls_value
	var shots_value: Variant = data.get("shots", [])
	if shots_value is Array:
		_shots_data = shots_value
	var config_value: Variant = data.get("config", {})
	if config_value is Dictionary:
		_config_overrides = config_value
	var max_value := float(data.get("max_seconds", 60.0))
	_max_seconds = max_value if max_value > 0.0 else 60.0


## Jalankan skenario dari Dictionary dan kembalikan hasil ringkas.
static func run_data(data: Dictionary) -> Dictionary:
	return PhysicsScenario.new(data).run()


## Bangun simulasi baru dari data skenario, terapkan tembakan, jalankan
## sampai rest (atau _max_seconds), dan kembalikan hasil ringkas.
func run() -> Dictionary:
	var cfg := PhysicsConfig.new()
	_apply_config_overrides(cfg)
	var sim := BilliardsSimulation.new(cfg)
	# Kanonisasi urutan pemasangan bola menurut id naik (ADR 0002:
	# "Urutan bola kanonik menurut id"), terlepas dari urutan entri
	# pada data input. Ini perlu karena BilliardsSimulation
	# menyelesaikan tabrakan bola secara sekuensial per urutan array
	# `balls`-nya, sehingga urutan sisipan yang berbeda dapat mengubah
	# hasil untuk input yang secara fisik sama. Kanonisasi dilakukan
	# di lapis skenario ini (bukan di dalam simulasi); pemakai langsung
	# BilliardsSimulation tetap bertanggung jawab memasang bola dalam
	# urutan kanonik. Entri tak valid dilewati persis seperti sebelumnya.
	var ball_entries: Array = []
	for entry_variant in _balls_data:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if not entry.has("id") or not entry.has("position"):
			continue
		ball_entries.append(entry)
	ball_entries.sort_custom(func(a, b): return int(a.get("id", 0)) < int(b.get("id", 0)))
	for entry_variant in ball_entries:
		var entry: Dictionary = entry_variant
		sim.add_ball(
			int(entry["id"]),
			_to_vector2(entry["position"], Vector2.ZERO),
			_to_vector2(entry.get("velocity", Vector2.ZERO), Vector2.ZERO),
			_to_vector3(entry.get("spin", Vector3.ZERO), Vector3.ZERO)
		)
	var shots_applied := 0
	for shot_variant in _shots_data:
		if not (shot_variant is Dictionary):
			continue
		var shot: Dictionary = shot_variant
		if not shot.has("id"):
			continue
		var struck := sim.cue_strike(
			int(shot["id"]),
			_to_vector2(shot.get("direction", Vector2.RIGHT), Vector2.RIGHT),
			float(shot.get("speed", 0.0)),
			_to_vector2(shot.get("offset", Vector2.ZERO), Vector2.ZERO)
		)
		if struck:
			shots_applied += 1
	var settled := sim.run_until_rest(_max_seconds)

	var balls_out: Array = []
	for b in sim.balls:
		balls_out.append({
			"id": b.id,
			"position": b.position,
			"pocketed": b.pocketed,
			"active": b.active,
		})
	balls_out.sort_custom(func(a, b): return int(a.get("id", 0)) < int(b.get("id", 0)))

	return {
		"name": scenario_name,
		"settled": settled,
		"simulation_time": sim.time,
		"shots_applied": shots_applied,
		"balls": balls_out,
		"event_counts": _count_events(sim),
		"total_events": sim.events.size(),
	}


func _count_events(sim: BilliardsSimulation) -> Dictionary:
	var counts: Dictionary = {}
	for type_name in _KNOWN_EVENT_TYPES:
		counts[type_name] = 0
	for event in sim.events:
		var type_name := str(event.get("type", "unknown"))
		counts[type_name] = int(counts.get(type_name, 0)) + 1
	return counts


func _apply_config_overrides(cfg: PhysicsConfig) -> void:
	if _config_overrides.is_empty():
		return
	var known: Dictionary = {}
	for prop in cfg.get_property_list():
		known[str(prop.get("name", ""))] = true
	for key_variant in _config_overrides.keys():
		var key := str(key_variant)
		if key != "script" and known.has(key):
			cfg.set(key, _config_overrides[key_variant])


func _to_vector2(value: Variant, default: Vector2) -> Vector2:
	if value is Vector2:
		return value
	if value is Array and (value as Array).size() >= 2:
		var arr: Array = value
		return Vector2(float(arr[0]), float(arr[1]))
	if value is Dictionary:
		var dict: Dictionary = value
		return Vector2(float(dict.get("x", default.x)), float(dict.get("y", default.y)))
	return default


func _to_vector3(value: Variant, default: Vector3) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	if value is Dictionary:
		var dict: Dictionary = value
		return Vector3(
			float(dict.get("x", default.x)),
			float(dict.get("y", default.y)),
			float(dict.get("z", default.z))
		)
	return default
