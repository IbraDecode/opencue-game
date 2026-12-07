extends SceneTree
## Pengukuran biaya rollout ShotPlanner OpenCue (INFO timing, bukan assertion).
##
## Membangun layout standar sederhana (bola cue + 3 bola objek pada
## posisi tetap), lalu untuk level 1 (Pemula), 3 (Normal), dan 6
## (Master) menjalankan ShotPlanner.choose_shot sebanyak 3 kali dengan
## seed berbeda. Per level dicetak candidate_count dan durasi rata-rata
## per panggilan dalam milidetik (Time.get_ticks_usec).
##
## PENTING: tidak ada assertion ketat terhadap milidetik. Waktu
## headless di mesin desktop/CI tidak deterministik dan BUKAN angka
## perangkat mobile. Suite ini hanya gagal bila choose_shot error,
## hasil kosong, atau hasil tidak usable (speed/arah tidak finite,
## candidate_count <= 0). Anggaran kandidat planner tetap keputusan
## desain di shot_planner.gd; suite ini hanya mengukur dan melaporkan.
##
## Jalankan lewat tools/run-ai-timing.sh, atau langsung:
##   godot --headless --path game --script tests/ai/run_timing_tests.gd
## (proyek harus pernah di-import agar global class terdaftar).
## Exit code 0 bila semua pengukuran menghasilkan pilihan usable,
## 1 bila ada kegagalan.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Pengukuran timing rollout ShotPlanner OpenCue (INFO saja) ===")
	print("INFO: angka headless desktop/CI ini BUKAN angka perangkat mobile dan BUKAN assertion milidetik.")
	for level in [1, 3, 6]:
		_measure_level(level)
	print("INFO RINGKASAN AKHIR: durasi di atas adalah rata-rata Time.get_ticks_usec per panggilan choose_shot pada layout cue + 3 bola objek, dalam Godot headless di mesin ini.")
	print("INFO: keterbatasan — lingkungan desktop/CI, bukan perangkat mobile; tidak ada batas milidetik yang ditegakkan karena CI tidak deterministik.")
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(check_name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + check_name)
	else:
		_fail += 1
		print("GAGAL: " + check_name + (" | " + detail if detail != "" else ""))


## Layout standar tetap: cue di head spot seperempat meja, tiga bola
## objek (id 1, 2, 3) di posisi tetap yang terpisah jelas.
func _make_layout() -> Array:
	var cfg := PhysicsConfig.new()
	var cy := cfg.table_height * 0.5
	return [
		BallState.new(0, Vector2(cfg.table_width * 0.25, cy)),
		BallState.new(1, Vector2(cfg.table_width * 0.50, cy)),
		BallState.new(2, Vector2(cfg.table_width * 0.75, cy - 0.28)),
		BallState.new(3, Vector2(cfg.table_width * 0.75, cy + 0.28)),
	]


func _measure_level(level: int) -> void:
	var planner := ShotPlanner.new()
	var total_usec := 0
	var counts: Array[int] = []
	var all_ok := true
	var first_detail := ""
	var seeds: Array[int] = [101, 202, 303]
	for run_idx in 3:
		var balls := _make_layout()
		var seed := seeds[run_idx]
		var started := Time.get_ticks_usec()
		var choice := planner.choose_shot(balls, [1, 2, 3], level, seed)
		var elapsed_usec := Time.get_ticks_usec() - started
		total_usec += elapsed_usec
		var cc := 0
		if not choice.is_empty():
			cc = int(choice.get("candidate_count", 0))
		counts.append(cc)
		var ok := _is_usable(choice)
		if not ok and all_ok:
			first_detail = "choice=%s" % str(choice)
		all_ok = all_ok and ok
		print("INFO: level=%d run=%d seed=%d candidate_count=%d durasi=%.3f ms target_id=%d speed=%.4f" % [
			level, run_idx + 1, seed, cc, float(elapsed_usec) / 1000.0,
			int(choice.get("target_id", -1)) if not choice.is_empty() else -1,
			float(choice.get("speed", 0.0)) if not choice.is_empty() else 0.0,
		])
	var avg_ms := float(total_usec) / 3.0 / 1000.0
	print("INFO RINGKASAN: level=%d candidate_count=%d candidate_counts=%s durasi_rata_rata=%.3f ms/panggilan total=%.3f ms untuk 3 panggilan" % [
		level, counts[0], str(counts), avg_ms, float(total_usec) / 1000.0,
	])
	_check("timing level %d: choose_shot menghasilkan pilihan usable" % level,
		all_ok, first_detail)


## Hanya penilai usable/tidak, BUKAN penilai cepat/lambat.
func _is_usable(choice: Dictionary) -> bool:
	if choice.is_empty():
		return false
	if not choice.has("direction") or not choice.has("speed") \
			or not choice.has("strike_offset") or not choice.has("target_id") \
			or not choice.has("candidate_count"):
		return false
	var direction: Vector2 = choice["direction"]
	var speed := float(choice["speed"])
	var offset: Vector2 = choice["strike_offset"]
	if is_nan(speed) or is_inf(speed) or speed <= 0.0:
		return false
	if is_nan(direction.x) or is_inf(direction.x) \
			or is_nan(direction.y) or is_inf(direction.y) \
			or direction.length() < 0.000001:
		return false
	if is_nan(offset.x) or is_inf(offset.x) \
			or is_nan(offset.y) or is_inf(offset.y):
		return false
	if int(choice["candidate_count"]) <= 0:
		return false
	return true
