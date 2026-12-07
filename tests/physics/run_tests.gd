extends SceneTree
## Suite regresi fisika OpenCue Phase 1 (tanpa dependensi GUT).
##
## Jalankan lewat tools/run-physics-tests.sh, atau langsung:
##   godot --headless --path game --script tests/physics/run_tests.gd
## (proyek harus pernah di-import agar global class terdaftar).
## Exit code 0 bila semua lulus, 1 bila ada kegagalan.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite regresi fisika OpenCue (Phase 1) ===")
	_test_rolling_stop_distance()
	_test_skid_to_roll_transition()
	_test_head_on_restitution()
	_test_cut_angle()
	_test_draw_shot()
	_test_cushion_restitution()
	_test_pocket_capture()
	_test_sidespin_cushion_kick()
	_test_energy_loss()
	_test_throw_and_spin_transfer()
	_test_pocket_jaw_bounce()
	_test_determinism_and_overlap()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _approx(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _fin(x: float) -> bool:
	return not is_nan(x) and not is_inf(x)


func _sim_finite(sim: BilliardsSimulation) -> bool:
	for b in sim.balls:
		if not (_fin(b.position.x) and _fin(b.position.y)
				and _fin(b.velocity.x) and _fin(b.velocity.y)
				and _fin(b.spin.x) and _fin(b.spin.y) and _fin(b.spin.z)):
			return false
	return true


func _count_events(sim: BilliardsSimulation, type: String) -> int:
	var n := 0
	for e in sim.events:
		if e.get("type", "") == type:
			n += 1
	return n


func _march_until_event(sim: BilliardsSimulation, type: String) -> bool:
	var guard := 0
	while guard < 30000:
		sim.advance(0.002)
		guard += 1
		if _count_events(sim, type) > 0:
			return true
	return false


func _make_sim() -> BilliardsSimulation:
	return BilliardsSimulation.new(PhysicsConfig.new())


func _center_y(cfg: PhysicsConfig) -> float:
	return cfg.table_height * 0.5


## 1. Jarak berhenti rolling murni: d = v^2 / (2 * mu_r * g).
func _test_rolling_stop_distance() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var v0 := 0.30
	var start := Vector2(0.40, cy)
	var ball := sim.add_ball(1, start, Vector2(v0, 0.0),
		Vector3(0.0, v0 / cfg.ball_radius, 0.0))
	var rested := sim.run_until_rest(20.0)
	var expected := v0 * v0 / (2.0 * cfg.rolling_friction * cfg.gravity)
	var dist := ball.position.x - start.x
	_check("rolling: jarak berhenti sesuai v^2/(2 mu_r g)",
		rested and _approx(dist, expected, 0.02),
		"terukur=%.4f diharapkan=%.4f rested=%s" % [dist, expected, str(rested)])


## 2. Transisi skid->rolling: v_roll = 5/7 v0 (awal tanpa spin),
##    waktu skid t = v0 / ((7/2) mu_s g) (literatur Dr. Dave TP B.5).
func _test_skid_to_roll_transition() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var v0 := 2.0
	var ball := sim.add_ball(1, Vector2(0.35, _center_y(cfg)), Vector2(v0, 0.0))
	var t_skid := v0 / (3.5 * cfg.sliding_friction * cfg.gravity)
	sim.run_for(t_skid + 0.05)
	var expected := (5.0 / 7.0) * v0 - cfg.rolling_friction * cfg.gravity * 0.05
	var slip := ball.slip_velocity(cfg.ball_radius).length()
	_check("skid->rolling: kecepatan menjadi ~5/7 v0 dan slip ~0",
		_approx(ball.velocity.x, expected, 0.06) and slip < 0.05,
		"v=%.4f diharapkan=%.4f slip=%.4f" % [ball.velocity.x, expected, slip])


## 3. Tabrakan head-on massa sama: v_target = (1+e)/2 * v, v_cue = (1-e)/2 * v.
func _test_head_on_restitution() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var r := cfg.ball_radius
	var v0 := 1.5
	var a := sim.add_ball(1, Vector2(0.60, cy), Vector2(v0, 0.0),
		Vector3(0.0, v0 / r, 0.0))
	var b := sim.add_ball(2, Vector2(0.60 + 2.0 * r * 0.99, cy))
	sim.run_for(cfg.substep_dt)
	var e := cfg.ball_restitution
	var exp_b := (1.0 + e) * 0.5 * v0
	var exp_a := (1.0 - e) * 0.5 * v0
	_check("tabrakan head-on: restitusi bola",
		_approx(b.velocity.x, exp_b, 0.01) and _approx(a.velocity.x, exp_a, 0.01)
		and _count_events(sim, "collision") == 1,
		"va=%.4f (exp %.4f) vb=%.4f (exp %.4f)" % [a.velocity.x, exp_a, b.velocity.x, exp_b])


## 4. Cut shot 45 derajat: bola objek bergerak ~45 derajat dari arah
##    datang; arah cue sesudahnya ~90 derajat terhadap bola objek.
func _test_cut_angle() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var r := cfg.ball_radius
	var v0 := 1.6
	var offset := 2.0 * r * sin(deg_to_rad(45.0))
	var cue := sim.add_ball(1, Vector2(0.55, cy - offset), Vector2(v0, 0.0),
		Vector3(0.0, v0 / r, 0.0))
	var obj := sim.add_ball(2, Vector2(0.95, cy))
	sim.run_for(0.24)
	var ang_obj := rad_to_deg(obj.velocity.angle())
	var speedy := obj.speed() > 0.5 and cue.speed() > 0.2
	var perp := false
	if speedy:
		var d := clampf(cue.velocity.normalized().dot(obj.velocity.normalized()), -1.0, 1.0)
		var ang_between := rad_to_deg(acos(d))
		perp = ang_between > 78.0 and ang_between < 102.0
	_check("cut 45 derajat: arah bola objek dan aturan 90 derajat",
		speedy and _approx(ang_obj, 45.0, 6.0) and perp,
		"sudut_obj=%.1f v_obj=%s v_cue=%s" % [ang_obj, str(obj.velocity), str(cue.velocity)])


## 5. Draw shot: pukul bawah kuat -> bola putih tertarik mundur
##    setelah menumbuk bola objek head-on.
func _test_draw_shot() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var cue := sim.add_ball(1, Vector2(0.45, cy))
	var obj := sim.add_ball(2, Vector2(0.85, cy))
	var struck := sim.cue_strike(1, Vector2.RIGHT, 2.2, Vector2(0.0, -0.65))
	# Ukur sesaat setelah tabrakan: bola objek harus meluncur ke depan.
	var guard := 0
	while _count_events(sim, "collision") == 0 and guard < 20000:
		sim.advance(0.002)
		guard += 1
	sim.advance(0.02)
	var obj_launched := obj.velocity.x > 1.0
	var rested := sim.run_until_rest(30.0)
	# Titik tabrakan pusat cue kira-kira 0.85 - 2R = 0.793.
	_check("draw shot: bola putih mundur setelah tabrakan",
		struck and obj_launched and rested and cue.position.x < 0.70,
		"vx_obj=%.2f cue_x=%.3f obj_x=%.3f rested=%s"
			% [obj.velocity.x, cue.position.x, obj.position.x, str(rested)])


## 6. Restitusi cushion: kecepatan normal sesudah = e_c * sebelum.
func _test_cushion_restitution() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var r := cfg.ball_radius
	var v0 := 2.0
	var start_x := 0.35
	var ball := sim.add_ball(1, Vector2(start_x, cy), Vector2(v0, 0.0),
		Vector3(0.0, v0 / r, 0.0))
	var found := _march_until_event(sim, "cushion")
	var d_wall := (cfg.table_width - r) - start_x
	var v_wall := sqrt(maxf(v0 * v0 - 2.0 * cfg.rolling_friction * cfg.gravity * d_wall, 0.0))
	var expected := cfg.cushion_restitution * v_wall
	_check("cushion: restitusi normal pantulan",
		found and ball.velocity.x < 0.0 and _approx(absf(ball.velocity.x), expected, 0.05),
		"|vx|=%.4f diharapkan=%.4f found=%s" % [absf(ball.velocity.x), expected, str(found)])


## 7. Pocket: bola mengarah ke sudut masuk lubang dan tertangkap.
func _test_pocket_capture() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var r := cfg.ball_radius
	var dir := Vector2(-1.0, -1.0).normalized()
	var ball := sim.add_ball(1, Vector2(0.30, 0.30), dir * 0.9,
		Vector3(-dir.y * 0.9 / r, dir.x * 0.9 / r, 0.0))
	sim.run_for(0.8)
	_check("pocket: bola tertangkap lubang sudut",
		ball.pocketed and not ball.active and _count_events(sim, "pocket") == 1,
		"pocketed=%s active=%s pos=%s" % [str(ball.pocketed), str(ball.active), str(ball.position)])


## 8. Sidespin pada cushion: english positif mengubah komponen
##    tangensial pantulan dibanding tanpa spin (model Phase 1).
func _test_sidespin_cushion_kick() -> void:
	var vy_after := _run_sidespin_case(0.0)
	var vy_after_spin := _run_sidespin_case(25.0)
	_check("cushion+sidespin: english mengubah pantulan tangensial",
		vy_after_spin < vy_after - 0.25,
		"vy_tanpa_spin=%.3f vy_dengan_spin=%.3f" % [vy_after, vy_after_spin])


func _run_sidespin_case(omega_z: float) -> float:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var r := cfg.ball_radius
	var vel := Vector2(2.2, 0.2)
	var ball := sim.add_ball(1, Vector2(2.05, 0.80), vel,
		Vector3(-vel.y / r, vel.x / r, omega_z))
	_march_until_event(sim, "cushion")
	return ball.velocity.y


## 9. Energi kinetik turun saat tabrakan inelastis (e < 1).
func _test_energy_loss() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var cy := _center_y(cfg)
	var r := cfg.ball_radius
	var v0 := 1.5
	sim.add_ball(1, Vector2(0.60, cy), Vector2(v0, 0.0), Vector3(0.0, v0 / r, 0.0))
	sim.add_ball(2, Vector2(0.60 + 2.0 * r * 0.99, cy))
	var e_before := sim.kinetic_energy()
	sim.run_for(cfg.substep_dt)
	var e_after := sim.kinetic_energy()
	_check("energi: hilang sebanding restitusi < 1",
		e_after < e_before * 0.98,
		"sebelum=%.5f sesudah=%.5f" % [e_before, e_after])


## Throw antarbola (TP A.14): dengan gesekan bola mu_b > 0, bola objek
## ter-throw menuju arah jalan cue dan menerima spin vertikal.
func _test_throw_and_spin_transfer() -> void:
	var with_f := _run_throw_case(0.06)
	var without := _run_throw_case(0.0)
	var ang_with: float = with_f[0]
	var ang_without: float = without[0]
	var spin_with: float = with_f[1]
	var spin_without: float = without[1]
	_check("throw: gesekan antarbola membelokkan bola objek & transfer spin",
		ang_with < ang_without - 1.0 and spin_with > 3.0 and absf(spin_without) < 0.5,
		"sudut_dengan=%.1f sudut_tanpa=%.1f spin_dengan=%.2f spin_tanpa=%.2f"
			% [ang_with, ang_without, spin_with, spin_without])


func _run_throw_case(ball_friction: float) -> Array:
	var cfg := PhysicsConfig.new()
	cfg.ball_friction = ball_friction
	var sim := BilliardsSimulation.new(cfg)
	var cy := _center_y(cfg)
	var r := cfg.ball_radius
	var v0 := 1.6
	var offset := 2.0 * r * sin(deg_to_rad(45.0))
	sim.add_ball(1, Vector2(0.55, cy - offset), Vector2(v0, 0.0),
		Vector3(0.0, v0 / r, 0.0))
	var obj := sim.add_ball(2, Vector2(0.95, cy))
	var guard := 0
	while _count_events(sim, "collision") == 0 and guard < 20000:
		sim.advance(0.002)
		guard += 1
	sim.advance(0.01)
	return [rad_to_deg(obj.velocity.angle()), obj.spin.z]


## Rahang pocket: bola yang membidik titik ujung rail/rahang memantul
## keluar, bukan tertangkap pocket.
func _test_pocket_jaw_bounce() -> void:
	var cfg := PhysicsConfig.new()
	var sim := _make_sim()
	var r := cfg.ball_radius
	var tip := Vector2(cfg.corner_pocket_mouth * 0.5, 0.0)
	var start := Vector2(0.30, 0.35)
	var dir := (tip - start).normalized()
	var speed := 1.2
	var vel := dir * speed
	var ball := sim.add_ball(1, start, vel, Vector3(-vel.y / r, vel.x / r, 0.0))
	var guard := 0
	while guard < 20000:
		sim.advance(0.002)
		guard += 1
		if _count_events(sim, "cushion") + _count_events(sim, "jaw") > 0 or ball.pocketed:
			break
	sim.advance(0.005)
	var dot := 0.0
	if ball.velocity.length() > 0.001:
		dot = ball.velocity.normalized().dot(dir)
	_check("rahang pocket: bola membidik jaw tip memantul keluar",
		not ball.pocketed and dot < -0.2,
		"pocketed=%s dot=%s vel=%s" % [str(ball.pocketed), str(dot), str(ball.velocity)])


## 10. Determinisme: skenario sama dijalankan dua kali memberi hasil
##     persis sama; bola aktif tidak saling tumpang tindih di akhir.
func _test_determinism_and_overlap() -> void:
	var cfg := PhysicsConfig.new()
	var results: Array = []
	var finite_ok := true
	for run in 2:
		var sim := _make_sim()
		var cy := _center_y(cfg)
		var r := cfg.ball_radius
		sim.add_ball(1, Vector2(0.50, cy))
		var next_id := 2
		var d := 2.0 * r + 0.001
		for row in 3:
			for k in row + 1:
				var px := 1.90 + float(row) * d * 0.8660254
				var py := cy + (float(k) - float(row) * 0.5) * d
				sim.add_ball(next_id, Vector2(px, py))
				next_id += 1
		sim.cue_strike(1, Vector2.RIGHT, 3.0, Vector2(0.0, 0.2))
		sim.run_until_rest(40.0)
		if not _sim_finite(sim):
			finite_ok = false
		var snap: Array = []
		for b in sim.balls:
			snap.append([b.id, b.position, b.pocketed])
		results.append(snap)
		if run == 0:
			var overlap_ok := true
			for i in sim.balls.size():
				for j in range(i + 1, sim.balls.size()):
					var ba := sim.balls[i]
					var bb := sim.balls[j]
					if ba.active and bb.active:
						if ba.position.distance_to(bb.position) < 2.0 * r - 0.0015:
							overlap_ok = false
			_check("non-overlap: bola aktif tidak bertumpuk di akhir skenario",
				overlap_ok, "ditemukan pasangan tumpang tindih")
	var identical := true
	var first: Array = results[0]
	var second: Array = results[1]
	for i in first.size():
		if first[i][1] != second[i][1] or first[i][2] != second[i][2]:
			identical = false
	_check("determinisme: dua run identik & semua state finite",
		identical and finite_ok, "identical=%s finite=%s" % [str(identical), str(finite_ok)])
