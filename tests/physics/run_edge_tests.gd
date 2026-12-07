extends SceneTree
## Suite pengujian tepi fisika OpenCue (QA, tanpa dependensi GUT).
##
## Jalankan langsung:
##   godot --headless --path game --script tests/physics/run_edge_tests.gd
## (proyek harus pernah di-import agar global class terdaftar).
## Exit code 0 bila semua lulus, 1 bila ada kegagalan.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite pengujian tepi fisika OpenCue ===")
	_test_clamp_strike_offset()
	_test_sidespin_decay_at_rest()
	_test_tiny_speed_settles()
	_test_hard_break_stays_on_table()
	_test_pocket_event_once()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _fin(x: float) -> bool:
	return not is_nan(x) and not is_inf(x)


func _ball_finite(b: BallState) -> bool:
	return (_fin(b.position.x) and _fin(b.position.y)
		and _fin(b.velocity.x) and _fin(b.velocity.y)
		and _fin(b.spin.x) and _fin(b.spin.y) and _fin(b.spin.z))


func _make_sim() -> BilliardsSimulation:
	return BilliardsSimulation.new(PhysicsConfig.new())


func _count_pocket_events(sim: BilliardsSimulation, ball_id: int) -> int:
	var n := 0
	for e in sim.events:
		if str(e.get("type", "")) == "pocket" and int(e.get("ball_id", -999)) == ball_id:
			n += 1
	return n


## 1. Clamp offset cue: strike_offset (5, -5) jauh melampaui batas
##    max_strike_offset (0.75). Spin hasil clamp tidak boleh melebihi
##    batas model 2.5 * 0.75 * speed / R (magnitudo total per komponen,
##    maupun tiap komponen) dan bola tetap bergerak.
func _test_clamp_strike_offset() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := cfg.table_height * 0.5
	var speed := 3.0
	var ball := sim.add_ball(0, Vector2(cfg.table_width * 0.25, cy))
	var struck := sim.cue_strike(0, Vector2.RIGHT, speed, Vector2(5.0, -5.0))
	var spin_mag := ball.spin.length()
	var limit := 2.5 * cfg.max_strike_offset * speed / cfg.ball_radius
	var comp_ok := (absf(ball.spin.x) <= limit + 0.001
		and absf(ball.spin.y) <= limit + 0.001
		and absf(ball.spin.z) <= limit + 0.001)
	var vel_ok := absf(ball.velocity.length() - speed) < 0.0001
	var start_pos := ball.position
	sim.run_for(0.05)
	var moved := ball.position.distance_to(start_pos)
	var still_moving := ball.speed() > 0.5 and moved > 0.05
	_check("clamp offset cue (5,-5): spin terbatas & bola tetap bergerak",
		struck and vel_ok and comp_ok and spin_mag <= limit + 0.001 and still_moving,
		"spin=%s |spin|=%.3f batas=%.3f vel_awal=%.3f bergerak=%.3f"
			% [str(ball.spin), spin_mag, limit, ball.velocity.length(), moved])


## 2. Sidespin (spin vertikal / english) pada bola yang diam meluruh
##    menuju nol oleh gesekan spin kain; bola settle dan tidak terus
##    berputar selamanya.
func _test_sidespin_decay_at_rest() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var start := Vector2(cfg.table_width * 0.5, cfg.table_height * 0.5)
	var ball := sim.add_ball(1, start, Vector2.ZERO, Vector3(0.0, 0.0, 30.0))
	var rested := sim.run_until_rest(10.0)
	# all_settled() berhenti pada ambang spin.z, bukan nol persis;
	# beri waktu tambahan 1 dtk agar peluruhan mencapai nol persis.
	sim.run_for(1.0)
	var drift := ball.position.distance_to(start)
	_check("sidespin bola diam: meluruh ke nol & bola settle",
		rested and ball.active and absf(ball.spin.z) < 0.0001
		and ball.spin.x == 0.0 and ball.spin.y == 0.0
		and ball.velocity == Vector2.ZERO and sim.all_settled()
		and drift < 0.000001,
		"rested=%s spin=%s vel=%s drift=%.6f settled=%s"
			% [str(rested), str(ball.spin), str(ball.velocity), drift, str(sim.all_settled())])


## 3. Bola dengan kecepatan rolling sangat kecil (0.004 m/s, di bawah
##    stop_speed 0.005) berhenti tanpa jitter posisi berarti.
func _test_tiny_speed_settles() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var r := cfg.ball_radius
	var v0 := 0.004
	var start := Vector2(cfg.table_width * 0.4, cfg.table_height * 0.5)
	# Rolling murni: spin horizontal konsisten dengan kecepatan translasi.
	var ball := sim.add_ball(1, start, Vector2(v0, 0.0), Vector3(0.0, v0 / r, 0.0))
	var rested := sim.run_until_rest(5.0)
	sim.run_for(0.2)
	var pos_after_rest := ball.position
	var drift_total := ball.position.distance_to(start)
	sim.run_for(0.5)
	var jitter := ball.position.distance_to(pos_after_rest)
	_check("kecepatan sangat kecil 0.004 m/s: berhenti tanpa jitter posisi",
		rested and sim.all_settled() and ball.velocity == Vector2.ZERO
		and drift_total < 0.001 and jitter < 0.0001,
		"rested=%s settled=%s vel=%s drift_total=%.6f jitter=%.6f"
			% [str(rested), str(sim.all_settled()), str(ball.velocity), drift_total, jitter])


## 4. Skenario kacau deterministik: break keras (speed 9) ke rack
##    lengkap 15 bola objek. Setelah rest, semua bola aktif finite dan
##    pusatnya berada di area meja yang diperluas kecil
##    ([-0.07, W+0.07] x [-0.07, H+0.07]) — tidak ada bola kabur.
func _test_hard_break_stays_on_table() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := cfg.table_height * 0.5
	var r := cfg.ball_radius
	var rack: Array = [
		[1], [10, 2], [3, 8, 14], [9, 4, 15, 5], [6, 13, 7, 12, 11],
	]
	sim.add_ball(0, Vector2(cfg.table_width * 0.25, cy))
	var d := 2.0 * r + 0.0015
	var apex_x := cfg.table_width * 0.75
	for row in rack.size():
		var ids: Array = rack[row]
		for k in ids.size():
			var px := apex_x + float(row) * d * 0.8660254
			var py := cy + (float(k) - float(row) * 0.5) * d
			sim.add_ball(int(ids[k]), Vector2(px, py))
	var struck := sim.cue_strike(0, Vector2.RIGHT, 9.0, Vector2.ZERO)
	var rested := sim.run_until_rest(60.0)
	var w := cfg.table_width
	var h := cfg.table_height
	var margin := 0.07
	var finite_ok := true
	var on_table := true
	var worst := ""
	var active_count := 0
	var pocketed_count := 0
	for b in sim.balls:
		if not _ball_finite(b):
			finite_ok = false
			worst = "bola %d tidak finite: pos=%s vel=%s spin=%s" % [b.id, str(b.position), str(b.velocity), str(b.spin)]
		if b.pocketed:
			pocketed_count += 1
		if not b.active:
			continue
		active_count += 1
		if b.position.x < -margin or b.position.x > w + margin \
				or b.position.y < -margin or b.position.y > h + margin:
			on_table = false
			worst = "bola %d di luar meja: pos=%s" % [b.id, str(b.position)]
	_check("break keras speed 9 (15 bola rack): semua bola aktif finite di meja",
		struck and rested and finite_ok and on_table and active_count > 0,
		"struck=%s rested=%s finite=%s di_meja=%s aktif=%d pocketed=%d %s"
			% [str(struck), str(rested), str(finite_ok), str(on_table),
				active_count, pocketed_count, worst])


## 5. Pocket tercatat tepat satu event per bola (tidak ganda).
##    termasuk setelah simulasi dilanjutkan sesudah bola masuk.
func _test_pocket_event_once() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var r := cfg.ball_radius
	var dir := Vector2(-1.0, -1.0).normalized()
	var ball := sim.add_ball(1, Vector2(0.30, 0.30), dir * 0.9,
		Vector3(-dir.y * 0.9 / r, dir.x * 0.9 / r, 0.0))
	sim.run_for(0.8)
	var count_after_pot := _count_pocket_events(sim, 1)
	# Lanjutkan simulasi: bola yang sudah inactive tidak boleh
	# menghasilkan event pocket tambahan.
	sim.run_for(1.0)
	var count_final := _count_pocket_events(sim, 1)
	# Tidak ada ball_id mana pun yang tercatat ganda pada kasus ini.
	var no_duplicate := true
	var seen: Dictionary = {}
	for e in sim.events:
		if str(e.get("type", "")) == "pocket":
			var bid := int(e.get("ball_id", -999))
			seen[bid] = int(seen.get(bid, 0)) + 1
			if int(seen[bid]) > 1:
				no_duplicate = false
	_check("pocket: tepat satu event per bola (tidak ganda)",
		ball.pocketed and not ball.active and count_after_pot == 1
		and count_final == 1 and no_duplicate,
		"pocketed=%s active=%s event_setelah_masuk=%d event_akhir=%d duplikat=%s"
			% [str(ball.pocketed), str(ball.active), count_after_pot, count_final, str(not no_duplicate)])
