extends SceneTree
## Suite pengujian AI shot planner OpenCue Phase 4 (tanpa dependensi GUT).
##
## Jalankan lewat tools/run-ai-tests.sh, atau langsung:
##   godot --headless --path game --script tests/ai/run_ai_tests.gd
## (proyek harus pernah di-import agar global class terdaftar).
## Exit code 0 bila semua lulus, 1 bila ada kegagalan.

var _pass: int = 0
var _fail: int = 0
var _target_id: int = 5


func _init() -> void:
	print("=== Suite AI shot planner OpenCue (Phase 4) ===")
	_test_straight_pot_master()
	_test_determinism()
	_test_candidate_count_master_vs_beginner()
	_test_all_levels_valid()
	_test_level_clamped()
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


## Layout pot langsung: cue -> target -> pocket sudut timur-laut segaris.
## Arah (2,1) ternormalisasi dari target ke pocket sudut (W, H).
func _make_pot_layout() -> Array:
	var cfg := PhysicsConfig.new()
	var pocket: Vector2 = cfg.pocket_positions()[3]
	var dir := Vector2(2.0, 1.0).normalized()
	var target_pos := pocket - dir * 0.50
	var cue_pos := target_pos - dir * 0.45
	return [
		BallState.new(0, cue_pos),
		BallState.new(_target_id, target_pos),
	]


func _apply_choice(balls: Array, choice: Dictionary) -> BallState:
	var cfg := PhysicsConfig.new()
	var sim := BilliardsSimulation.new(cfg)
	for raw in balls:
		var b := raw as BallState
		if b != null:
			sim.balls.append(b.duplicate_state())
	var struck := sim.cue_strike(0, choice["direction"],
		float(choice["speed"]), choice["strike_offset"])
	if not struck:
		return null
	sim.run_until_rest(30.0)
	return sim.get_ball(_target_id)


## 1. Layout pot langsung level 6: target benar & pilihan benar-benar
##    memasukkan bola target pada simulasi klon.
func _test_straight_pot_master() -> void:
	var balls := _make_pot_layout()
	var planner := ShotPlanner.new()
	var choice := planner.choose_shot(balls, [_target_id], 6, 0)
	var target_after := _apply_choice(balls, choice)
	var ok := int(choice.get("target_id", -1)) == _target_id \
		and target_after != null and target_after.pocketed
	_check("pot langsung Master: target benar & bola masuk pocket",
		ok, "choice=%s pocketed=%s" % [str(choice),
			str(target_after.pocketed) if target_after != null else "null"])


## 2. Determinisme: input sama dua kali -> parameter persis sama,
##    dan planner tidak memutasi bola input.
func _test_determinism() -> void:
	var balls := _make_pot_layout()
	var before: Array = []
	for raw in balls:
		var b := raw as BallState
		before.append(b.position)
	var planner := ShotPlanner.new()
	var first := planner.choose_shot(balls, [_target_id], 6, 42)
	var second := planner.choose_shot(balls, [_target_id], 6, 42)
	var same_params: bool = first["direction"] == second["direction"] \
		and float(first["speed"]) == float(second["speed"]) \
		and first["strike_offset"] == second["strike_offset"] \
		and int(first["target_id"]) == int(second["target_id"])
	var unmutated := true
	for i in balls.size():
		var b := balls[i] as BallState
		if b.position != before[i] or b.pocketed or not b.active:
			unmutated = false
	_check("determinisme: dua panggilan identik & input tidak berubah",
		same_params and unmutated,
		"first=%s second=%s" % [str(first), str(second)])


## 3. candidate_count Master >= Pemula pada layout yang sama.
func _test_candidate_count_master_vs_beginner() -> void:
	var balls := _make_pot_layout()
	var planner := ShotPlanner.new()
	var beginner := planner.choose_shot(balls, [_target_id], 1, 0)
	var master := planner.choose_shot(balls, [_target_id], 6, 0)
	_check("candidate_count: Master >= Pemula",
		int(master["candidate_count"]) >= int(beginner["candidate_count"]),
		"Pemula=%d Master=%d" % [int(beginner["candidate_count"]),
			int(master["candidate_count"])])


## 4. Semua parameter hasil valid untuk keenam level.
func _test_all_levels_valid() -> void:
	var balls := _make_pot_layout()
	var cfg := PhysicsConfig.new()
	var pockets := cfg.pocket_positions()
	var names: Array[String] = ["Pemula", "Mudah", "Normal", "Sulit",
		"Pakar", "Master"]
	var planner := ShotPlanner.new()
	var all_ok := true
	var detail := ""
	for level in range(1, 7):
		var choice := planner.choose_shot(balls, [_target_id], level, 7)
		var direction: Vector2 = choice["direction"]
		var offset: Vector2 = choice["strike_offset"]
		var pocket_pos: Vector2 = choice["pocket"]
		var ok := _fin(float(choice["speed"])) \
			and float(choice["speed"]) > 0.0 \
			and _approx(direction.length(), 1.0, 0.0001) \
			and _fin(direction.x) and _fin(direction.y) \
			and offset.length() <= cfg.max_strike_offset + 0.000001 \
			and _fin(offset.x) and _fin(offset.y) \
			and _fin(float(choice["score"])) \
			and int(choice["target_id"]) == _target_id \
			and pockets.has(pocket_pos) \
			and str(choice["level_name"]) == names[level - 1] \
			and int(choice["candidate_count"]) > 0
		if not ok:
			all_ok = false
			detail = "level=%d choice=%s" % [level, str(choice)]
			break
	_check("semua level: parameter valid (speed, arah, offset, nama)",
		all_ok, detail)


## 5. Level di luar 1..6 di-clamp ke ujung rentang.
func _test_level_clamped() -> void:
	var balls := _make_pot_layout()
	var planner := ShotPlanner.new()
	var low := planner.choose_shot(balls, [_target_id], 0, 0)
	var high := planner.choose_shot(balls, [_target_id], 99, 0)
	_check("clamp level: 0 -> Pemula, 99 -> Master",
		str(low["level_name"]) == "Pemula"
			and str(high["level_name"]) == "Master",
		"low=%s high=%s" % [str(low["level_name"]), str(high["level_name"])])
