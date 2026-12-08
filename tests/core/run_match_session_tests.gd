extends SceneTree
## Suite pengujian MatchSession (seam Phase 5 server-authoritative).
## Jalankan lewat tools/run-core-tests.sh. Exit 0 bila semua lulus.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite sesi pertandingan OpenCue (MatchSession) ===")
	_test_rack_layout()
	_test_break_accepted()
	_test_rejections_without_mutation()
	_test_determinism()
	_test_place_cue_ball()
	_test_animation_path_equivalence()
	_test_complete_before_settled_rejected()
	_test_begin_second_while_active_rejected()
	_test_config_version_and_frozen_config()
	_test_step_frame_path()
	_test_snapshot_state_v2()
	_test_canonical_quantization()
	_test_load_state_rejected_while_active()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _ball_by_id(snapshot: Array, ball_id: int) -> BallState:
	for value in snapshot:
		var b: BallState = value
		if b.id == ball_id:
			return b
	return null


## "" bila dua snapshot identik persis, selain itu deskripsi beda pertama.
func _snapshot_difference(a: Array, b: Array) -> String:
	if a.size() != b.size():
		return "ukuran snapshot beda: %d vs %d" % [a.size(), b.size()]
	for i in a.size():
		var ba: BallState = a[i]
		var bb: BallState = b[i]
		if ba.id != bb.id or ba.position != bb.position \
				or ba.velocity != bb.velocity or ba.spin != bb.spin \
				or ba.active != bb.active or ba.pocketed != bb.pocketed:
			return "bola id=%d beda: pos %s vs %s, vel %s vs %s, spin %s vs %s, aktif %s vs %s" \
				% [ba.id, str(ba.position), str(bb.position), str(ba.velocity),
					str(bb.velocity), str(ba.spin), str(bb.spin),
					str(ba.active), str(bb.active)]
	return ""


func _expect_shot_rejected(session: MatchSession, params: Dictionary, name: String) -> void:
	var before := session.snapshot_balls()
	var player_before := session.rules.current_player
	var res := session.submit_shot(params)
	var after := session.snapshot_balls()
	var diff := _snapshot_difference(before, after)
	_check(name,
		not bool(res.get("ok", true)) and str(res.get("error", "")) != ""
			and diff == "" and session.rules.current_player == player_before,
		"res=%s diff=%s pemain %d->%d" \
			% [str(res), diff, player_before, session.rules.current_player])


func _test_rack_layout() -> void:
	var cfg := PhysicsConfig.new()
	var positions := RackLayout.break_positions(cfg)
	var ids := RackLayout.rack_ids()
	var cue_pos: Vector2 = positions.get(0, Vector2.INF)
	var apex_pos: Vector2 = positions.get(1, Vector2.INF)
	var expected_ids: Array = [1, 10, 2, 3, 8, 14, 9, 4, 15, 5, 6, 13, 7, 12, 11]
	_check("RackLayout: 16 posisi, cue seperempat lebar, apex 0,75 lebar, urutan ID rack existing",
		positions.size() == 16 and ids == expected_ids
			and cue_pos == Vector2(cfg.table_width * 0.25, cfg.table_height * 0.5)
			and apex_pos == Vector2(cfg.table_width * 0.75, cfg.table_height * 0.5),
		"size=%d ids=%s cue=%s apex=%s" \
			% [positions.size(), str(ids), str(cue_pos), str(apex_pos)])


func _test_break_accepted() -> void:
	var session := MatchSession.new()
	var before := session.snapshot_balls()
	var res := session.submit_shot({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var ok := bool(res.get("ok", false))
	var cue_moved := false
	var moved_objects := 0
	if ok:
		var after := session.snapshot_balls()
		var cue_before := _ball_by_id(before, 0)
		var cue_after := _ball_by_id(after, 0)
		if cue_before != null and cue_after != null:
			cue_moved = cue_after.position.distance_to(cue_before.position) > 0.1
		for value in after:
			var now: BallState = value
			if now.id == 0:
				continue
			var orig := _ball_by_id(before, now.id)
			if orig != null and (now.active != orig.active \
					or now.position.distance_to(orig.position) > 0.000001):
				moved_objects += 1
	var player_valid := session.rules.current_player == 1 \
		or session.rules.current_player == 2
	_check("break sah (speed 6, arah +x, offset tengah) diterima dan bola bergerak",
		ok and cue_moved and moved_objects >= 1
			and bool(res.get("is_break", false)) and player_valid
			and res.has("result") and res.has("shot_events"),
		"res=%s cue_moved=%s moved_objects=%d pemain=%d" \
			% [str(res), str(cue_moved), moved_objects, session.rules.current_player])


func _test_rejections_without_mutation() -> void:
	var session := MatchSession.new()
	_expect_shot_rejected(session, {
		"direction": Vector2.RIGHT,
		"speed": 99.0,
		"strike_offset": Vector2.ZERO,
	}, "speed 99 ditolak dan semua posisi bola persis tidak berubah")
	_expect_shot_rejected(session, {
		"direction": Vector2.RIGHT,
		"speed": 3.0,
		"strike_offset": Vector2(2.0, 0.0),
	}, "strike offset magnitudo 2,0 ditolak tanpa mutasi")
	_expect_shot_rejected(session, {
		"direction": Vector2.ZERO,
		"speed": 3.0,
		"strike_offset": Vector2.ZERO,
	}, "direction nol ditolak tanpa mutasi")
	_expect_shot_rejected(session, {
		"direction": Vector2.RIGHT,
		"speed": NAN,
		"strike_offset": Vector2.ZERO,
	}, "speed NaN ditolak tanpa mutasi")


func _test_determinism() -> void:
	var snapshots: Array = []
	var outcomes: Array = []
	var players: Array = []
	for _trial in 2:
		var session := MatchSession.new()
		var first := session.submit_shot({
			"direction": Vector2.RIGHT,
			"speed": 6.0,
			"strike_offset": Vector2.ZERO,
		})
		var second := session.submit_shot({
			"direction": Vector2.RIGHT,
			"speed": 3.0,
			"strike_offset": Vector2.ZERO,
		})
		outcomes.append([bool(first.get("ok", false)), bool(second.get("ok", false)),
			str(second.get("error", ""))])
		players.append(session.rules.current_player)
		snapshots.append(session.snapshot_balls())
	var diff := _snapshot_difference(snapshots[0], snapshots[1])
	_check("determinisme sesi: dua MatchSession, urutan tembakan sama, snapshot akhir identik persis",
		outcomes == [[true, true, ""], [true, true, ""]]
			and players[0] == players[1] and diff == "",
		"outcomes=%s pemain=%s diff=%s" % [str(outcomes), str(players), diff])


func _test_place_cue_ball() -> void:
	var cfg := PhysicsConfig.new()
	var corner_pocket: Vector2 = cfg.pocket_positions()[0]
	var valid_pos := Vector2(cfg.table_width * 0.25, cfg.table_height * 0.25)

	# Tanpa ball-in-hand sama sekali: keduanya harus ditolak.
	var fresh := MatchSession.new()
	var fresh_before := fresh.snapshot_balls()
	var fresh_pocket := fresh.place_cue_ball(corner_pocket)
	var diff_fresh_pocket := _snapshot_difference(fresh_before, fresh.snapshot_balls())
	_check("place_cue_ball tanpa ball-in-hand di pusat pocket sudut ditolak tanpa mutasi",
		not bool(fresh_pocket.get("ok", true)) and diff_fresh_pocket == "",
		"res=%s diff=%s" % [str(fresh_pocket), diff_fresh_pocket])
	var fresh_valid := fresh.place_cue_ball(valid_pos)
	var diff_fresh_valid := _snapshot_difference(
		fresh_before, fresh.snapshot_balls())
	_check("place_cue_ball tanpa ball-in-hand di posisi valid juga ditolak tanpa mutasi",
		not bool(fresh_valid.get("ok", true)) and diff_fresh_valid == "",
		"res=%s diff=%s" % [str(fresh_valid), diff_fresh_valid])

	# Skenario ball-in-hand nyata: dari rack, tembak lurus ke utara
	# (arah kosong, x cue tetap jauh dari rack) sehingga tidak ada
	# bola objek yang terkena -> foul -> bola di tangan lawan.
	var session := MatchSession.new()
	var shot := session.submit_shot({
		"direction": Vector2.UP,
		"speed": 3.0,
		"strike_offset": Vector2.ZERO,
	})
	var shot_ok := bool(shot.get("ok", false))
	var result: Dictionary = shot.get("result", {})
	var ball_in_hand := bool(result.get("ball_in_hand", false))
	_check("tembakan tanpa kontak bola objek menghasilkan ball-in-hand",
		shot_ok and ball_in_hand and session.has_ball_in_hand_pending(),
		"shot=%s pending=%s" % [str(shot), str(session.has_ball_in_hand_pending())])

	var bypass_before := session.snapshot_balls()
	var bypass := session.submit_shot({
		"direction": Vector2.RIGHT, "speed": 2.0, "strike_offset": Vector2.ZERO,
	})
	_check("submit saat ball-in-hand pending ditolak tanpa mutasi",
		not bool(bypass.get("ok", true))
			and _snapshot_difference(bypass_before, session.snapshot_balls()) == ""
			and session.has_ball_in_hand_pending(),
		"res=%s" % str(bypass))

	var before_place := session.snapshot_balls()
	var pocket_res := session.place_cue_ball(corner_pocket)
	var diff_pocket := _snapshot_difference(before_place, session.snapshot_balls())
	_check("place_cue_ball di pusat pocket sudut saat ball-in-hand ditolak tanpa mutasi",
		not bool(pocket_res.get("ok", true)) and diff_pocket == ""
			and session.has_ball_in_hand_pending(),
		"res=%s diff=%s" % [str(pocket_res), diff_pocket])

	var valid_res := session.place_cue_ball(valid_pos)
	var cue_after := _ball_by_id(session.snapshot_balls(), 0)
	var cue_ok := cue_after != null and cue_after.active \
		and cue_after.position == valid_pos \
		and cue_after.velocity == Vector2.ZERO and cue_after.spin == Vector3.ZERO
	_check("place_cue_ball di posisi bebas yang valid diterima",
		bool(valid_res.get("ok", false)) and cue_ok
			and not session.has_ball_in_hand_pending(),
		"res=%s cue=%s" % [str(valid_res), str(cue_after.position) if cue_after != null else "null"])

	var again := session.place_cue_ball(
		Vector2(cfg.table_width * 0.25, cfg.table_height * 0.75))
	_check("place_cue_ball kedua setelah penempatan diterima ditolak (flag sudah mati)",
		not bool(again.get("ok", true)), "res=%s" % str(again))


## Majukan tembakan aktif sesi lewat step_once() sampai settled
## (batas aman 40000 substep; rem MAX_SHOT_SECONDS sesi = 28800
## substep pada konfigurasi bawaan). Mengembalikan settled.
func _step_once_until_settled(session: MatchSession) -> bool:
	for _i in 40000:
		if session.step_once():
			return true
	return false


func _test_animation_path_equivalence() -> void:
	var params := {
		"direction": Vector2.RIGHT, "speed": 6.0, "strike_offset": Vector2.ZERO,
	}
	var session_a := MatchSession.new()
	var res_a := session_a.submit_shot(params)
	var session_b := MatchSession.new()
	var begun := session_b.begin_shot(params)
	var stepped := false
	if bool(begun.get("ok", false)):
		stepped = _step_once_until_settled(session_b)
	var res_b: Dictionary = session_b.complete_shot() if stepped else {"ok": false}
	var result_a: Dictionary = res_a.get("result", {})
	var result_b: Dictionary = res_b.get("result", {})
	var diff := _snapshot_difference(
		session_a.snapshot_balls(), session_b.snapshot_balls())
	var rules_same := result_a.has("foul") and result_b.has("foul") \
		and bool(result_a.get("foul")) == bool(result_b.get("foul")) \
		and int(result_a.get("next_player", -1)) \
			== int(result_b.get("next_player", -2)) \
		and bool(result_a.get("game_over", true)) \
			== bool(result_b.get("game_over", false))
	_check("ekuivalensi jalur: submit_shot vs begin_shot+step_once+complete_shot snapshot identik persis dan rules (foul/next_player/game_over) setara",
		bool(res_a.get("ok", false)) and bool(begun.get("ok", false))
			and stepped and bool(res_b.get("ok", false))
			and bool(begun.get("is_break", false))
			and bool(res_b.get("is_break", false))
			and diff == "" and rules_same,
		"res_a=%s begun=%s stepped=%s res_b=%s diff=%s rules_same=%s" \
			% [str(res_a.get("ok")), str(begun), str(stepped), str(res_b.get("ok")), diff, str(rules_same)])


func _test_complete_before_settled_rejected() -> void:
	var session := MatchSession.new()
	var begun := session.begin_shot({
		"direction": Vector2.RIGHT, "speed": 6.0, "strike_offset": Vector2.ZERO,
	})
	var before := session.snapshot_balls()
	var player_before := session.rules.current_player
	var res := session.complete_shot()
	var diff := _snapshot_difference(before, session.snapshot_balls())
	_check("complete_shot saat bola masih bergerak ditolak tanpa evaluasi/mutasi",
		bool(begun.get("ok", false))
			and not bool(res.get("ok", true))
			and str(res.get("error", "")) \
				== "Bola masih bergerak; selesaikan tembakan dulu."
			and diff == "" and session.rules.current_player == player_before,
		"begun=%s res=%s diff=%s pemain=%d->%d" \
			% [str(begun), str(res), diff, player_before, session.rules.current_player])


func _test_begin_second_while_active_rejected() -> void:
	var session := MatchSession.new()
	var begun := session.begin_shot({
		"direction": Vector2.RIGHT, "speed": 6.0, "strike_offset": Vector2.ZERO,
	})
	var before := session.snapshot_balls()
	var events_before := session.sim.events.size()
	var second := session.begin_shot({
		"direction": Vector2.UP, "speed": 3.0, "strike_offset": Vector2.ZERO,
	})
	var diff := _snapshot_difference(before, session.snapshot_balls())
	_check("begin_shot kedua saat tembakan aktif ditolak tanpa mutasi snapshot/event",
		bool(begun.get("ok", false))
			and not bool(second.get("ok", true))
			and str(second.get("error", "")) != ""
			and diff == "" and session.sim.events.size() == events_before,
		"second=%s diff=%s events=%d->%d" \
			% [str(second), diff, events_before, session.sim.events.size()])


func _test_config_version_and_frozen_config() -> void:
	var params := {
		"direction": Vector2.RIGHT, "speed": 6.0, "strike_offset": Vector2.ZERO,
	}
	var session_a := MatchSession.new()
	var res_a := session_a.submit_shot(params)
	var session_b := MatchSession.new()
	var begun := session_b.begin_shot(params)
	var stepped := false
	if bool(begun.get("ok", false)):
		stepped = _step_once_until_settled(session_b)
	var res_b: Dictionary = session_b.complete_shot() if stepped else {"ok": false}
	_check("hasil begin/submit/complete memuat config_version == MatchSession.CONFIG_VERSION",
		int(res_a.get("config_version", -1)) == MatchSession.CONFIG_VERSION
			and int(begun.get("config_version", -1)) == MatchSession.CONFIG_VERSION
			and int(res_b.get("config_version", -1)) == MatchSession.CONFIG_VERSION
			and stepped,
		"submit=%s begin=%s complete=%s versi=%d" \
			% [str(res_a.get("config_version")), str(begun.get("config_version")),
				str(res_b.get("config_version")), MatchSession.CONFIG_VERSION])

	# Config beku: mutasi objek config asal SETELAH _init tidak boleh
	# mengubah config sesi maupun config yang dipakai sim sesi.
	var cfg := PhysicsConfig.new()
	var width_before := cfg.table_width
	var dt_before := cfg.substep_dt
	var frozen := MatchSession.new(cfg)
	cfg.table_width = 99.0
	cfg.substep_dt = 99.0
	_check("config sesi dibekukan di _init: mutasi config asal sesudahnya tidak mengubah sesi/sim",
		frozen.config != cfg and frozen.config.table_width == width_before
			and frozen.config.substep_dt == dt_before
			and frozen.sim.config == frozen.config,
		"width=%s dt=%s sama_objek=%s sim_config_sama=%s" \
			% [str(frozen.config.table_width), str(frozen.config.substep_dt),
				str(frozen.config == cfg), str(frozen.sim.config == frozen.config)])

	# Getter UI pada sesi baru + perilaku tanpa tembakan aktif.
	var fresh := MatchSession.new()
	var inactive_complete := fresh.complete_shot()
	_check("getter UI sesi baru benar dan step_once/step_frame/complete tanpa tembakan aktif aman",
		fresh.current_player_id() == 1
			and fresh.legal_targets().size() == 14
			and not fresh.legal_targets().has(8)
			and fresh.group_of_player_id(1) == ""
			and fresh.group_of_player_id(2) == ""
			and not fresh.groups_are_assigned()
			and not fresh.is_game_over() and fresh.winner_id() == 0
			and fresh.step_once() and fresh.step_frame(1.0 / 60.0)
			and not bool(inactive_complete.get("ok", true))
			and str(inactive_complete.get("error", "")) != "",
		"pemain=%d legal=%s grup1=%s terassign=%s over=%s winner=%d inactive=%s" \
			% [fresh.current_player_id(), str(fresh.legal_targets()),
				fresh.group_of_player_id(1), str(fresh.groups_are_assigned()),
				str(fresh.is_game_over()), fresh.winner_id(), str(inactive_complete)])


func _test_step_frame_path() -> void:
	var params := {
		"direction": Vector2.RIGHT, "speed": 6.0, "strike_offset": Vector2.ZERO,
	}
	# Referensi: jalur kanonik step_once pada sesi tersendiri.
	var reference := MatchSession.new()
	var ref_begun := reference.begin_shot(params)
	var ref_stepped := false
	if bool(ref_begun.get("ok", false)):
		ref_stepped = _step_once_until_settled(reference)
	var ref_done: Dictionary = reference.complete_shot() \
		if ref_stepped else {"ok": false}
	# Sesi step_frame: delta 1/60 berulang sampai settled.
	var session := MatchSession.new()
	var begun := session.begin_shot(params)
	var settled := false
	if bool(begun.get("ok", false)):
		for _i in 20000:
			settled = session.step_frame(1.0 / 60.0)
			if settled:
				break
	var completed: Dictionary = session.complete_shot() \
		if settled else {"ok": false}
	var diff := _snapshot_difference(
		reference.snapshot_balls(), session.snapshot_balls())
	_check("step_frame delta 1/60 sampai settled lalu complete berhasil dan snapshot sama dengan jalur step_once",
		bool(ref_begun.get("ok", false)) and ref_stepped
			and bool(ref_done.get("ok", false))
			and bool(begun.get("ok", false)) and settled
			and bool(completed.get("ok", false)) and diff == "",
		"ref_done=%s settled=%s completed=%s diff=%s" \
			% [str(ref_done.get("ok")), str(settled), str(completed.get("ok")), diff])


## Hardening Phase 5: snapshot_state_data() v2 harus round-trip
## persis sebagai Dictionary (state baru dari break yang sama),
## dan load_state_data() harus menolak config_version yang salah
## dan rules_pocketed yang kurang kunci tanpa mutasi snapshot.
func _test_snapshot_state_v2() -> void:
	var source := MatchSession.new()
	var shot := source.submit_shot({
		"direction": Vector2.RIGHT, "speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var state: Dictionary = source.snapshot_state_data()
	var shape_ok := bool(shot.get("ok", false)) and shot.has("canonical_shot") \
		and state.size() == 12 and int(state.get("version", -1)) == 2 \
		and int(state.get("config_version", -1)) == MatchSession.CONFIG_VERSION \
		and int(state.get("shot_index", -1)) == 1 \
		and (state.get("group_of", {}) as Dictionary).size() == 2 \
		and (state.get("rules_pocketed", {}) as Dictionary).size() == 15 \
		and (state.get("balls", []) as Array).size() == 16
	var target := MatchSession.new()
	var loaded := target.load_state_data(state)
	var second: Dictionary = target.snapshot_state_data()
	_check("snapshot_state_data v2 round-trip: submit break -> snapshot -> sesi baru load -> snapshot kedua sama persis sebagai Dictionary",
		shape_ok and loaded and second == state,
		"loaded=%s shape_ok=%s" % [str(loaded), str(shape_ok)])

	var before: Dictionary = target.snapshot_state_data()
	var bad_config: Dictionary = state.duplicate(true)
	bad_config["config_version"] = MatchSession.CONFIG_VERSION + 999
	var bad_pocketed: Dictionary = state.duplicate(true)
	var bad_rp: Dictionary = bad_pocketed["rules_pocketed"]
	bad_rp.erase("15")
	var rejected_config := not target.load_state_data(bad_config)
	var rejected_pocketed := not target.load_state_data(bad_pocketed)
	_check("load_state_data menolak config_version salah dan rules_pocketed kurang kunci tanpa mutasi snapshot",
		rejected_config and rejected_pocketed \
			and target.snapshot_state_data() == before,
		"rejected_config=%s rejected_pocketed=%s" \
			% [str(rejected_config), str(rejected_pocketed)])


## Hardening Phase 5: parameter tembakan dikuantisasi ke grid tetap
## di begin_shot (speed 6,0049 -> 6,0; komponen offset 0,734 ->
## 0,73), nilai terkuantisasi itulah yang dipukul, dan hasil
## begin_shot maupun complete_shot membawa canonical_shot yang sama.
func _test_canonical_quantization() -> void:
	var session := MatchSession.new()
	var begun := session.begin_shot({
		"direction": Vector2.RIGHT, "speed": 6.0049,
		"strike_offset": Vector2(0.734, 0.0),
	})
	var stepped := false
	if bool(begun.get("ok", false)):
		stepped = _step_once_until_settled(session)
	var completed: Dictionary = session.complete_shot() \
		if stepped else {"ok": false}
	var canonical_begin: Dictionary = begun.get("canonical_shot", {})
	var canonical_done: Dictionary = completed.get("canonical_shot", {})
	var begin_dir: Array = canonical_begin.get("direction", [])
	var begin_off: Array = canonical_begin.get("strike_offset", [])
	var done_off: Array = canonical_done.get("strike_offset", [])
	var values_ok := begin_dir.size() == 2 and begin_off.size() == 2 \
		and done_off.size() == 2 \
		and float(canonical_begin.get("speed", -1.0)) == 6.0 \
		and float(begin_dir[0]) == 1.0 and float(begin_dir[1]) == 0.0 \
		and float(begin_off[0]) == 0.73 and float(begin_off[1]) == 0.0 \
		and float(canonical_done.get("speed", -1.0)) == 6.0 \
		and float(done_off[0]) == 0.73 and float(done_off[1]) == 0.0
	_check("kuantisasi kanonik: speed 6,0049 -> 6,0 dan offset 0,734 -> 0,73 sama di begin_shot dan complete_shot",
		bool(begun.get("ok", false)) and stepped \
			and bool(completed.get("ok", false)) and values_ok,
		"begun=%s completed_ok=%s" \
			% [str(begun.get("canonical_shot")), str(completed.get("ok"))])


## Hardening Phase 5: load_state_data() di tengah tembakan aktif
## harus ditolak tanpa mengubah snapshot sesi yang sedang menembak.
func _test_load_state_rejected_while_active() -> void:
	var session := MatchSession.new()
	var begun := session.begin_shot({
		"direction": Vector2.RIGHT, "speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var active_state: Dictionary = session.snapshot_state_data()
	var other := MatchSession.new()
	var fresh_state: Dictionary = other.snapshot_state_data()
	var rejected := not session.load_state_data(fresh_state)
	_check("load_state_data saat tembakan aktif ditolak tanpa mutasi snapshot sesi",
		bool(begun.get("ok", false)) and rejected \
			and session.snapshot_state_data() == active_state,
		"begun_ok=%s rejected=%s" \
			% [str(begun.get("ok")), str(rejected)])
