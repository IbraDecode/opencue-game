extends SceneTree
## Physics Benchmark OpenCue: kumpulan skenario standar untuk regresi.
##
## Setiap skenario dijalankan DUA kali lewat PhysicsScenario dan harus
## identik persis (deterministik), lalu hasil run pertama dibandingkan
## dengan nilai harapan di _expected() di berkas ini:
##   - posisi akhir tiap bola: toleransi 0.01 m (TOLERANSI_POSISI),
##     status pocketed harus sama persis,
##   - jumlah event per tipe dan settled harus sama persis,
##   - waktu simulasi: toleransi 0.01 detik (TOLERANSI_WAKTU).
##
## Proses pengisian nilai harapan (WAJIB dibaca sebelum mengubahnya):
## Nilai-nilai di _expected() diperoleh dari RUN NYATA benchmark ini
## sendiri pada 7 Desember 2026 (Godot 4.7.2.stable.official), BUKAN
## tebakan atau perhitungan tangan. Cara memperolehnya: jalankan
## benchmark dengan nilai harapan nol sementara; detail kegagalan
## "cocok nilai harapan regresi" mencetak posisi aktual tiap bola,
## jumlah event, dan waktu simulasi dari run tersebut, lalu angka
## aktual itulah yang ditulis ke _expected(). Bila model/konstanta
## fisika memang sengaja diubah, periksa dulu selisih hasil benchmark
## sebelum-sesudah secara numerik, catat alasannya di
## docs/04-PHYSICS-ENGINE.md (skill opencue-physics), baru perbarui
## nilai harapan dari run nyata yang baru.
##
## Jalankan (proyek harus pernah di-import agar global class terdaftar).
## Path skrip harus absolut (seperti tools/run-physics-tests.sh) karena
## berkas ini berada di luar folder proyek game/:
##   godot --headless --path game --import --quit
##   godot --headless --path game --script "$PWD/tests/physics/run_benchmark.gd"
## Exit code 0 bila semua lulus, 1 bila ada kegagalan.

const TOLERANSI_POSISI := 0.01 ## meter, toleransi posisi akhir bola
const TOLERANSI_WAKTU := 0.01 ## detik, toleransi waktu simulasi akhir

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Physics Benchmark OpenCue (skenario standar) ===")
	_run_scenario_check("break_rack", _break_rack_data(), _expected("break_rack"))
	_run_scenario_check("draw_shot", _draw_shot_data(), _expected("draw_shot"))
	_run_scenario_check("cut_shot_throw", _cut_shot_data(), _expected("cut_shot_throw"))
	_run_break_reversed_check()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(check_name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + check_name)
	else:
		_fail += 1
		print("GAGAL: " + check_name + (" | " + detail if detail != "" else ""))


## (a) Break rack standar: rack segitiga 15 bola objek (5 baris),
## apex di foot spot (3/4 panjang meja), bola cue di head spot
## (1/4 panjang meja), tembakan break lurus searah +X kecepatan 8 m/s.
func _break_rack_data() -> Dictionary:
	var cfg := PhysicsConfig.new()
	var cy := cfg.table_height * 0.5
	var d := 2.0 * cfg.ball_radius + 0.001
	var apex_x := cfg.table_width * 0.75
	var balls: Array = [{"id": 1, "position": Vector2(cfg.table_width * 0.25, cy)}]
	var next_id := 2
	for row in 5:
		for k in row + 1:
			var px := apex_x + float(row) * d * 0.8660254
			var py := cy + (float(k) - float(row) * 0.5) * d
			balls.append({"id": next_id, "position": Vector2(px, py)})
			next_id += 1
	return {
		"name": "break_rack",
		"max_seconds": 60.0,
		"balls": balls,
		"shots": [{"id": 1, "direction": Vector2.RIGHT, "speed": 8.0,
			"offset": Vector2.ZERO}],
	}


## (b) Draw shot: bola putih dipukul bawah kuat (offset y = -0.65)
## head-on ke bola objek; bola putih harus tertarik mundur.
func _draw_shot_data() -> Dictionary:
	var cfg := PhysicsConfig.new()
	var cy := cfg.table_height * 0.5
	return {
		"name": "draw_shot",
		"max_seconds": 60.0,
		"balls": [
			{"id": 1, "position": Vector2(0.50, cy)},
			{"id": 2, "position": Vector2(0.90, cy)},
		],
		"shots": [{"id": 1, "direction": Vector2.RIGHT, "speed": 2.5,
			"offset": Vector2(0.0, -0.65)}],
	}


## (c) Cut shot dengan throw: kontak 45 derajat (garis pusat bola
## menyimpang 2R*sin(45 derajat) dari garis tembakan). Gesekan
## antarbola bawaan PhysicsConfig (ball_friction = 0.06, model throw
## TP A.14) membelokkan bola objek dari arah normal murni, sehingga
## posisi akhir kedua bola adalah penanda regresi model throw.
func _cut_shot_data() -> Dictionary:
	var cfg := PhysicsConfig.new()
	var cy := cfg.table_height * 0.5
	var offset_y := 2.0 * cfg.ball_radius * sin(deg_to_rad(45.0))
	return {
		"name": "cut_shot_throw",
		"max_seconds": 60.0,
		"balls": [
			{"id": 1, "position": Vector2(0.60, cy - offset_y)},
			{"id": 2, "position": Vector2(1.05, cy)},
		],
		"shots": [{"id": 1, "direction": Vector2.RIGHT, "speed": 2.0,
			"offset": Vector2.ZERO}],
	}


## Nilai harapan regresi per skenario. Format:
##   {"settled": bool, "simulation_time": float, "shots_applied": int,
##    "event_counts": {"collision": int, ...},
##    "balls": {id: [x, y, pocketed], ...}}
## Lihat penjelasan proses pengisiannya di komentar kepala berkas.
func _expected(key: String) -> Dictionary:
	# Nilai di bawah adalah hasil run nyata pertama benchmark ini
	# (7 Desember 2026, Godot 4.7.2.stable.official; posisi dibulatkan
	# ke 6 desimal sesuai keluaran run, waktu ke 4 desimal).
	var all: Dictionary = {
		"break_rack": {
			"settled": true,
			"simulation_time": 6.2708,
			"shots_applied": 1,
			"event_counts": {"collision": 36, "cushion": 13, "jaw": 0, "pocket": 0, "settled": 19},
			"balls": {
				1: [1.657229, 0.637989, false],
				2: [0.987671, 0.566687, false],
				3: [2.106779, 0.446698, false],
				4: [2.003349, 0.752372, false],
				5: [1.827102, 0.194097, false],
				6: [2.184687, 0.611996, false],
				7: [1.588961, 0.646581, false],
				8: [2.074421, 0.055927, false],
				9: [2.179188, 0.447449, false],
				10: [2.384107, 1.161442, false],
				11: [1.935021, 0.881411, false],
				12: [1.950945, 0.571592, false],
				13: [2.497435, 0.073258, false],
				14: [2.204786, 0.313646, false],
				15: [2.054216, 0.780249, false],
				16: [1.696271, 1.159288, false],
			},
		},
		"draw_shot": {
			"settled": true,
			"simulation_time": 6.6896,
			"shots_applied": 1,
			"event_counts": {"collision": 2, "cushion": 2, "jaw": 0, "pocket": 0, "settled": 2},
			"balls": {
				1: [0.367056, 0.635000, false],
				2: [0.861855, 0.635000, false],
			},
		},
		"cut_shot_throw": {
			"settled": true,
			"simulation_time": 4.7958,
			"shots_applied": 1,
			"event_counts": {"collision": 1, "cushion": 3, "jaw": 0, "pocket": 0, "settled": 2},
			"balls": {
				1: [2.274345, 0.328097, false],
				2: [2.093955, 0.871935, false],
			},
		},
	}
	return all.get(key, {})


func _run_scenario_check(check_name: String, data: Dictionary, expected: Dictionary) -> void:
	var scenario := PhysicsScenario.new(data)
	var first := scenario.run()
	var second := scenario.run()
	print("INFO: %s settled=%s waktu=%.4f tembakan=%d event=%s total_event=%d" % [
		check_name, str(first.get("settled", false)),
		float(first.get("simulation_time", 0.0)), int(first.get("shots_applied", 0)),
		str(first.get("event_counts", {})), int(first.get("total_events", 0)),
	])
	_check(check_name + ": deterministik (dua run identik persis)",
		_results_identical(first, second),
		"dua run dari data skenario yang sama berbeda")
	var problems := _compare_expected(first, expected)
	_check(check_name + ": cocok nilai harapan regresi",
		problems.is_empty(), _join_problems(problems))


## Invarian urutan input (ADR 0002): skenario break yang sama, tetapi
## dengan urutan entri bola dibalik secara deterministik (id 16 dulu,
## id 1 terakhir), harus menghasilkan posisi akhir tiap bola, jumlah
## event, dan waktu simulasi yang IDENTIK persis dengan urutan normal.
## Ini menguji kanonisasi urutan bola menurut id naik di PhysicsScenario:
## tanpa kanonisasi itu, resolusi tabrakan sekuensial per urutan array
## di BilliardsSimulation membuat hasil bergantung urutan sisipan.
func _run_break_reversed_check() -> void:
	var normal := PhysicsScenario.new(_break_rack_data()).run()
	var reversed_data := _break_rack_data()
	var reversed_balls: Array = []
	reversed_balls.assign(reversed_data.get("balls", []))
	reversed_balls.reverse()
	reversed_data["balls"] = reversed_balls
	var reversed_result := PhysicsScenario.new(reversed_data).run()
	print("INFO: break_rack urutan entri dibalik settled=%s waktu=%.4f tembakan=%d event=%s total_event=%d" % [
		str(reversed_result.get("settled", false)),
		float(reversed_result.get("simulation_time", 0.0)), int(reversed_result.get("shots_applied", 0)),
		str(reversed_result.get("event_counts", {})), int(reversed_result.get("total_events", 0)),
	])
	_check("break_rack: urutan entri bola dibalik identik dengan urutan normal",
		_results_identical(normal, reversed_result),
		"posisi akhir/jumlah event/waktu simulasi berbeda antara urutan normal dan terbalik")


func _compare_expected(result: Dictionary, expected: Dictionary) -> Array:
	var problems: Array = []
	if bool(result.get("settled", false)) != bool(expected.get("settled", true)):
		problems.append("settled=%s (harapan %s)" % [
			str(result.get("settled", false)), str(expected.get("settled", true))])
	if int(result.get("shots_applied", 0)) != int(expected.get("shots_applied", 1)):
		problems.append("shots_applied=%d (harapan %d)" % [
			int(result.get("shots_applied", 0)), int(expected.get("shots_applied", 1))])
	var time_actual := float(result.get("simulation_time", 0.0))
	var time_expected := float(expected.get("simulation_time", 0.0))
	if absf(time_actual - time_expected) > TOLERANSI_WAKTU:
		problems.append("waktu=%.4f (harapan %.4f)" % [time_actual, time_expected])

	var by_id := _balls_by_id(result)
	var expected_balls: Dictionary = expected.get("balls", {})
	if by_id.size() != expected_balls.size():
		problems.append("jumlah bola=%d (harapan %d)" % [by_id.size(), expected_balls.size()])
	for id_variant in expected_balls.keys():
		var ball_id := int(id_variant)
		var exp: Array = expected_balls[id_variant]
		var exp_pos := Vector2(float(exp[0]), float(exp[1]))
		var exp_pocketed := bool(exp[2])
		if not by_id.has(ball_id):
			problems.append("bola %d tidak ada pada hasil" % ball_id)
			continue
		var ball: Dictionary = by_id[ball_id]
		var actual_pos: Vector2 = ball["position"]
		if is_nan(actual_pos.x) or is_nan(actual_pos.y) or is_inf(actual_pos.x) or is_inf(actual_pos.y):
			problems.append("bola %d posisi tidak finite: %s" % [ball_id, str(actual_pos)])
			continue
		var dist := actual_pos.distance_to(exp_pos)
		if dist > TOLERANSI_POSISI or bool(ball.get("pocketed", false)) != exp_pocketed:
			problems.append("bola %d posisi=%s pocketed=%s (harapan posisi=%s pocketed=%s jarak=%.4f)" % [
				ball_id, str(actual_pos), str(ball.get("pocketed", false)),
				str(exp_pos), str(exp_pocketed), dist])

	var expected_counts: Dictionary = expected.get("event_counts", {})
	var actual_counts: Dictionary = result.get("event_counts", {})
	for type_variant in expected_counts.keys():
		var type_name := str(type_variant)
		if int(actual_counts.get(type_name, 0)) != int(expected_counts[type_variant]):
			problems.append("event %s=%d (harapan %d)" % [
				type_name, int(actual_counts.get(type_name, 0)),
				int(expected_counts[type_variant])])
	return problems


func _balls_by_id(result: Dictionary) -> Dictionary:
	var by_id: Dictionary = {}
	for ball_variant in result.get("balls", []):
		var ball: Dictionary = ball_variant
		by_id[int(ball.get("id", -1))] = ball
	return by_id


func _results_identical(a: Dictionary, b: Dictionary) -> bool:
	if bool(a.get("settled", false)) != bool(b.get("settled", false)):
		return false
	if float(a.get("simulation_time", 0.0)) != float(b.get("simulation_time", 0.0)):
		return false
	if int(a.get("shots_applied", 0)) != int(b.get("shots_applied", 0)):
		return false
	if int(a.get("total_events", 0)) != int(b.get("total_events", 0)):
		return false
	if a.get("event_counts", {}) != b.get("event_counts", {}):
		return false
	var balls_a: Array = a.get("balls", [])
	var balls_b: Array = b.get("balls", [])
	if balls_a.size() != balls_b.size():
		return false
	for i in balls_a.size():
		var ba: Dictionary = balls_a[i]
		var bb: Dictionary = balls_b[i]
		if int(ba.get("id", -1)) != int(bb.get("id", -1)):
			return false
		if ba.get("position") != bb.get("position"):
			return false
		if bool(ba.get("pocketed", false)) != bool(bb.get("pocketed", false)):
			return false
		if bool(ba.get("active", false)) != bool(bb.get("active", false)):
			return false
	return true


func _join_problems(problems: Array) -> String:
	var text := ""
	for problem in problems:
		if text != "":
			text += "; "
		text += str(problem)
	return text
