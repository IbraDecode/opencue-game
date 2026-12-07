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
