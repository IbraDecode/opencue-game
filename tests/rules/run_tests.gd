extends SceneTree
## Suite pengujian aturan 8-ball (modul EightBallRules).
## Jalankan lewat tools/run-rules-tests.sh. Exit 0 bila semua lulus.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite aturan 8-ball OpenCue ===")
	_test_open_table_targets()
	_test_assignment_on_legal_pot()
	_test_no_contact_foul()
	_test_wrong_group_foul()
	_test_no_rail_foul()
	_test_rail_ok_switches_turn()
	_test_opponent_ball_pocketed_only()
	_test_win_on_eight()
	_test_early_eight_loss()
	_test_eight_on_break_respot()
	_test_scratch_with_pot()
	_test_on_eight_targets()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _summary(pocketed_ids: Array, first_hit: int, cue_pocketed: bool = false,
		rail_after_contact: bool = false, is_break: bool = false) -> Dictionary:
	return {
		"pocketed_ids": pocketed_ids,
		"first_hit_id": first_hit,
		"cue_pocketed": cue_pocketed,
		"rail_after_contact": rail_after_contact,
		"is_break": is_break,
	}


func _rules_assigned() -> EightBallRules:
	var r := EightBallRules.new()
	r.evaluate_shot(_summary([1], 1))
	return r


func _test_open_table_targets() -> void:
	var r := EightBallRules.new()
	var targets := r.legal_targets()
	var res := r.evaluate_shot(_summary([], 8, false, true))
	_check("meja terbuka: target semua kecuali 8; pukul 8 pertama = foul",
		targets.size() == 14 and not targets.has(8)
		and bool(res["foul"]) and int(res["next_player"]) == 2
		and bool(res["ball_in_hand"]),
		"targets=%s res=%s" % [str(targets), str(res)])


func _test_assignment_on_legal_pot() -> void:
	var r := EightBallRules.new()
	var res := r.evaluate_shot(_summary([3], 3))
	_check("masuk legal di meja terbuka: grup terbentuk & lanjut",
		not bool(res["foul"]) and bool(res["assigned_now"])
		and r.group_of(1) == "solid" and r.group_of(2) == "stripe"
		and int(res["next_player"]) == 1
		and r.legal_targets() == [1, 2, 4, 5, 6, 7],
		"res=%s group1=%s targets=%s" % [str(res), r.group_of(1), str(r.legal_targets())])


func _test_no_contact_foul() -> void:
	var r := EightBallRules.new()
	var res := r.evaluate_shot(_summary([], 0, false, false))
	_check("tidak menyentuh bola: foul + bola di tangan lawan",
		bool(res["foul"]) and int(res["next_player"]) == 2 and bool(res["ball_in_hand"]),
		"res=%s" % str(res))


func _test_wrong_group_foul() -> void:
	var r := _rules_assigned()
	var res := r.evaluate_shot(_summary([], 9, false, true))
	_check("bola pertama salah grup: foul",
		bool(res["foul"]) and int(res["next_player"]) == 2,
		"res=%s" % str(res))


func _test_no_rail_foul() -> void:
	var r := _rules_assigned()
	var res := r.evaluate_shot(_summary([], 2, false, false))
	_check("kontak tanpa rel & tanpa bola masuk: foul",
		bool(res["foul"]) and int(res["next_player"]) == 2,
		"res=%s" % str(res))


func _test_rail_ok_switches_turn() -> void:
	var r := _rules_assigned()
	var res := r.evaluate_shot(_summary([], 2, false, true))
	_check("kontak legal + rel, tanpa masuk: ganti giliran tanpa foul",
		not bool(res["foul"]) and int(res["next_player"]) == 2
		and not bool(res["ball_in_hand"]),
		"res=%s" % str(res))


func _test_opponent_ball_pocketed_only() -> void:
	var r := _rules_assigned()
	var res := r.evaluate_shot(_summary([9], 2, false, false))
	_check("hanya bola lawan masuk: bukan foul, giliran berpindah, bola tetap masuk",
		not bool(res["foul"]) and int(res["next_player"]) == 2
		and bool(r.pocketed.get(9, false)),
		"res=%s" % str(res))


func _test_win_on_eight() -> void:
	var r := _rules_assigned()
	for id in range(1, 8):
		r.pocketed[id] = true
	var res := r.evaluate_shot(_summary([8], 8))
	_check("bola 8 legal setelah grup habis: menang",
		bool(res["game_over"]) and int(res["winner"]) == 1,
		"res=%s" % str(res))


func _test_early_eight_loss() -> void:
	var r := EightBallRules.new()
	var res := r.evaluate_shot(_summary([8], 3))
	_check("bola 8 terlalu awal: kalah",
		bool(res["game_over"]) and int(res["winner"]) == 2,
		"res=%s" % str(res))


func _test_eight_on_break_respot() -> void:
	var r := EightBallRules.new()
	var res := r.evaluate_shot(_summary([8, 2], 2, false, false, true))
	_check("bola 8 saat break tanpa foul: respot, lanjut, grup dari bola lain",
		not bool(res["foul"]) and bool(res["respot_eight"])
		and not bool(res["game_over"]) and not bool(r.pocketed.get(8, true))
		and bool(r.pocketed.get(2, false)) and r.group_of(1) == "solid"
		and int(res["next_player"]) == 1,
		"res=%s" % str(res))


func _test_scratch_with_pot() -> void:
	var r := _rules_assigned()
	var res := r.evaluate_shot(_summary([2], 2, true, true))
	_check("scratch walau ada bola masuk: foul, bola tetap masuk, BIH lawan",
		bool(res["foul"]) and bool(r.pocketed.get(2, false))
		and int(res["next_player"]) == 2 and bool(res["ball_in_hand"]),
		"res=%s" % str(res))


func _test_on_eight_targets() -> void:
	var r := _rules_assigned()
	for id in range(1, 8):
		r.pocketed[id] = true
	_check("grup habis: target legal hanya bola 8",
		r.legal_targets() == [8], "targets=%s" % str(r.legal_targets()))
