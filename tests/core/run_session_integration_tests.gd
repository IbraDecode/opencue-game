extends SceneTree
## Suite integrasi sesi OpenCue (MatchSession jalur kanonik, ADR 0002).
## Jalankan lewat tools/run-session-integration-tests.sh. Exit 0 bila semua lulus.
##
## Kasus:
## 1. Ekuivalensi submit_shot vs begin_shot+step_once+complete_shot.
## 2. complete_shot sebelum settled ditolak, lalu tetap bisa diselesaikan.
## 3. begin_shot kedua saat tembakan aktif ditolak tanpa mutasi/event baru.
## 4. ShotPlanner tidak memutasi snapshot input maupun snapshot sesi.
## 5. config_version hadir dan sama di begin/submit/complete.
##
## Metode API baru dipanggil dinamis (has_method/call) agar
## ketidakhadiran API dilaporkan sebagai GAGAL yang jelas per kasus,
## bukan kesalahan skrip yang menyembunyikan kasus lainnya.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite integrasi sesi OpenCue (MatchSession/ADR 0002) ===")
	var probe := MatchSession.new()
	print("Checkpoint API sesi: begin_shot=%s step_once=%s step_frame=%s complete_shot=%s legal_targets=%s" \
		% [str(probe.has_method("begin_shot")), str(probe.has_method("step_once")),
			str(probe.has_method("step_frame")), str(probe.has_method("complete_shot")),
			str(probe.has_method("legal_targets"))])
	_test_equivalence()
	_test_complete_before_settled_rejected()
	_test_second_begin_rejected()
	_test_planner_does_not_mutate()
	_test_config_version()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _break_params() -> Dictionary:
	return {
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	}


func _ok_of(res: Variant) -> bool:
	if res is Dictionary:
		return bool((res as Dictionary).get("ok", false))
	return false


## Subdict "result" bila ada (bentuk submit_shot lama), selain itu
## hasil itu sendiri (bentuk complete_shot baru dapat berbeda).
func _result_of(res: Variant) -> Dictionary:
	if res is Dictionary:
		var d := res as Dictionary
		var inner: Variant = d.get("result", null)
		if inner is Dictionary:
			return inner as Dictionary
		return d
	return {}


## "" bila dua snapshot identik persis pada posisi+velocity+spin+active
## (+pocketed), selain itu deskripsi beda pertama.
func _snapshot_difference(a: Array, b: Array) -> String:
	if a.size() != b.size():
		return "ukuran snapshot beda: %d vs %d" % [a.size(), b.size()]
	for i in a.size():
		var ba: BallState = a[i]
		var bb: BallState = b[i]
		if ba.id != bb.id or ba.position != bb.position \
				or ba.velocity != bb.velocity or ba.spin != bb.spin \
				or ba.active != bb.active or ba.pocketed != bb.pocketed:
			return "bola id=%d beda: pos %s vs %s, vel %s vs %s, spin %s vs %s, aktif %s vs %s, pocketed %s vs %s" \
				% [ba.id, str(ba.position), str(bb.position), str(ba.velocity),
					str(bb.velocity), str(ba.spin), str(bb.spin),
					str(ba.active), str(bb.active),
					str(ba.pocketed), str(bb.pocketed)]
	return ""


## Salinan nilai per bola untuk perbandingan sebelum/sesudah planner.
func _capture(snapshot: Array) -> Array:
	var out: Array = []
	for value in snapshot:
		var b := value as BallState
		if b == null:
			continue
		out.append({
			"id": b.id,
			"position": b.position,
			"velocity": b.velocity,
			"spin": b.spin,
			"active": b.active,
			"pocketed": b.pocketed,
		})
	return out


## "" bila snapshot masih sama persis dengan tangkapan _capture.
func _capture_difference(captured: Array, snapshot: Array) -> String:
	if captured.size() != snapshot.size():
		return "ukuran beda: tangkapan %d vs snapshot %d" \
			% [captured.size(), snapshot.size()]
	for i in captured.size():
		var c: Dictionary = captured[i]
		var b := snapshot[i] as BallState
		if b == null:
			return "elemen snapshot ke-%d bukan BallState" % i
		if int(c.get("id", -999)) != b.id or c.get("position", Vector2.INF) != b.position \
				or c.get("velocity", Vector2.INF) != b.velocity \
				or c.get("spin", Vector3.INF) != b.spin \
				or bool(c.get("active", false)) != b.active \
				or bool(c.get("pocketed", false)) != b.pocketed:
			return "bola id=%d berubah: pos %s -> %s, vel %s -> %s, spin %s -> %s, aktif %s -> %s, pocketed %s -> %s" \
				% [b.id, str(c.get("position")), str(b.position),
					str(c.get("velocity")), str(b.velocity),
					str(c.get("spin")), str(b.spin),
					str(c.get("active")), str(b.active),
					str(c.get("pocketed")), str(b.pocketed)]
	return ""


## Jalankan step_once() sampai mengembalikan true (settled/selesai).
## Mengembalikan [berhasil, jumlah_step, detail].
func _drive_until_done(session: MatchSession) -> Array:
	if not session.has_method("step_once"):
		return [false, 0, "step_once() belum ada di MatchSession"]
	var steps := 0
	while steps < 100000:
		var ret: Variant = session.call("step_once")
		steps += 1
		if not (ret is bool):
			return [false, steps,
				"step_once() mengembalikan non-bool: %s" % str(ret)]
		if bool(ret):
			return [true, steps, ""]
	return [false, steps, "step_once() tidak pernah true dalam 100000 panggilan"]


## Ukuran event sim lewat sesi.sim (sesuai kontrak suite ini).
func _events_size(session: MatchSession) -> int:
	if session.sim == null:
		return -1
	return session.sim.events.size()


## 1. Ekuivalensi jalur kanonik submit vs begin+step+complete.
func _test_equivalence() -> void:
	var failures: Array[String] = []
	var sesi_a := MatchSession.new()
	var sesi_b := MatchSession.new()
	var res_submit: Variant = null
	var res_complete: Variant = null

	if not sesi_a.has_method("submit_shot"):
		failures.append("submit_shot() tidak ada di MatchSession")
	else:
		res_submit = sesi_a.submit_shot(_break_params())
		if not _ok_of(res_submit):
			failures.append("submit_shot break ditolak: %s" % str(res_submit))

	if not sesi_b.has_method("begin_shot"):
		failures.append("begin_shot() belum ada di MatchSession")
	else:
		var res_begin: Variant = sesi_b.call("begin_shot", _break_params())
		if not _ok_of(res_begin):
			failures.append("begin_shot break ditolak: %s" % str(res_begin))
		else:
			var driven: Array = _drive_until_done(sesi_b)
			if not bool(driven[0]):
				failures.append("step_once sampai selesai gagal: %s" % str(driven[2]))
			if not sesi_b.has_method("complete_shot"):
				failures.append("complete_shot() belum ada di MatchSession")
			else:
				res_complete = sesi_b.call("complete_shot")
				if not _ok_of(res_complete):
					failures.append("complete_shot setelah settled ditolak: %s" % str(res_complete))

	if res_submit is Dictionary and res_complete is Dictionary:
		var diff := _snapshot_difference(
			sesi_a.snapshot_balls(), sesi_b.snapshot_balls())
		if diff != "":
			failures.append("snapshot akhir beda: " + diff)
		var result_a := _result_of(res_submit)
		var result_b := _result_of(res_complete)
		for key in ["foul", "next_player"]:
			if not result_a.has(key):
				failures.append("result submit tidak punya kunci %s" % key)
			elif not result_b.has(key):
				failures.append("result complete tidak punya kunci %s" % key)
			elif result_a[key] != result_b[key]:
				failures.append("result %s beda: submit=%s complete=%s"
					% [key, str(result_a[key]), str(result_b[key])])

	_check("1 ekuivalensi jalur kanonik: submit identik begin+step_once+complete (snapshot & result.foul/next_player)",
		failures.is_empty(), "; ".join(failures))


## 2. complete_shot sebelum settled ditolak; tembakan tetap bisa selesai.
func _test_complete_before_settled_rejected() -> void:
	var failures: Array[String] = []
	var session := MatchSession.new()
	if not session.has_method("begin_shot"):
		failures.append("begin_shot() belum ada di MatchSession")
	elif not session.has_method("complete_shot"):
		failures.append("complete_shot() belum ada di MatchSession")
	else:
		var res_begin: Variant = session.call("begin_shot", _break_params())
		if not _ok_of(res_begin):
			failures.append("begin_shot break ditolak: %s" % str(res_begin))
		else:
			var early: Variant = session.call("complete_shot")
			if _ok_of(early):
				failures.append("complete_shot sebelum settled diterima: %s" % str(early))
			var driven: Array = _drive_until_done(session)
			if not bool(driven[0]):
				failures.append("tembakan tidak bisa diselesaikan step_once setelah complete ditolak: %s" % str(driven[2]))
			else:
				var done: Variant = session.call("complete_shot")
				if not _ok_of(done):
					failures.append("complete_shot setelah settled ditolak: %s" % str(done))

	_check("2 complete_shot sebelum settled ditolak (ok=false), lalu step_once sampai settled & complete ok",
		failures.is_empty(), "; ".join(failures))


## 3. begin_shot kedua saat tembakan aktif ditolak tanpa mutasi/event baru.
func _test_second_begin_rejected() -> void:
	var failures: Array[String] = []
	var session := MatchSession.new()
	if not session.has_method("begin_shot"):
		failures.append("begin_shot() belum ada di MatchSession")
	else:
		var res_begin: Variant = session.call("begin_shot", _break_params())
		if not _ok_of(res_begin):
			failures.append("begin_shot pertama ditolak: %s" % str(res_begin))
		else:
			var before: Array = session.snapshot_balls()
			var events_before := _events_size(session)
			if events_before < 0:
				failures.append("sesi.sim tidak tersedia (events.size tak bisa dibaca)")
			var res_second: Variant = session.call("begin_shot", {
				"direction": Vector2.UP,
				"speed": 3.0,
				"strike_offset": Vector2.ZERO,
			})
			if _ok_of(res_second):
				failures.append("begin_shot kedua saat tembakan aktif diterima: %s" % str(res_second))
			var diff := _snapshot_difference(before, session.snapshot_balls())
			if diff != "":
				failures.append("snapshot berubah oleh begin_shot kedua: " + diff)
			var events_after := _events_size(session)
			if events_before >= 0 and events_after != events_before:
				failures.append("events.size berubah: %d -> %d"
					% [events_before, events_after])

	_check("3 begin_shot kedua saat tembakan aktif ditolak tanpa mutasi snapshot & tanpa event baru",
		failures.is_empty(), "; ".join(failures))


## 4. Planner tidak memutasi snapshot input maupun sesi. Bila kelas
## ShotPlanner belum ada: GAGAL eksplisit BELUM TERVERIFIKASI.
func _test_planner_does_not_mutate() -> void:
	var failures: Array[String] = []
	var session := MatchSession.new()
	var res_submit: Variant = session.submit_shot(_break_params()) \
		if session.has_method("submit_shot") else null
	if not _ok_of(res_submit):
		failures.append("setup break via submit_shot gagal: %s" % str(res_submit))
		_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
			false, "; ".join(failures))
		return

	var snapshot: Array = session.snapshot_balls()
	var capture_snapshot := _capture(snapshot)
	var capture_session := _capture(session.snapshot_balls())

	var planner_path := "res://ai/shot_planner.gd"
	if not ResourceLoader.exists(planner_path):
		_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
			false, "BELUM TERVERIFIKASI: berkas res://ai/shot_planner.gd belum ada, kelas ShotPlanner tidak tersedia")
		return
	var script_res: Resource = load(planner_path)
	if script_res == null:
		_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
			false, "BELUM TERVERIFIKASI: res://ai/shot_planner.gd tidak dapat dimuat")
		return
	var planner_obj: Variant = script_res.call("new")
	if planner_obj == null or not (planner_obj is Object):
		failures.append("ShotPlanner tidak dapat dibuat dari %s" % planner_path)
		_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
			false, "; ".join(failures))
		return
	var planner := planner_obj as Object
	if not planner.has_method("choose_shot"):
		failures.append("ShotPlanner tidak punya choose_shot()")
		_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
			false, "; ".join(failures))
		return

	var legal: Array = []
	if session.has_method("legal_targets"):
		var legal_raw: Variant = session.call("legal_targets")
		if legal_raw is Array:
			legal = legal_raw as Array
		else:
			failures.append("legal_targets() sesi mengembalikan non-Array: %s" % str(legal_raw))
	else:
		failures.append("getter legal_targets() sesi belum ada di MatchSession")
		if session.rules != null:
			legal = session.rules.legal_targets()

	var choice: Variant = planner.call("choose_shot", snapshot, legal, 3, 7)
	if not (choice is Dictionary) or (choice as Dictionary).is_empty():
		failures.append("choose_shot tidak mengembalikan Dictionary berisi: %s" % str(choice))

	var diff_snapshot := _capture_difference(capture_snapshot, snapshot)
	if diff_snapshot != "":
		failures.append("snapshot input planner berubah: " + diff_snapshot)
	var diff_session := _capture_difference(
		capture_session, session.snapshot_balls())
	if diff_session != "":
		failures.append("snapshot sesi berubah oleh planner: " + diff_session)

	_check("4 planner tidak memutasi snapshot sesi (setelah break, level 3, seed 7)",
		failures.is_empty(), "; ".join(failures))


## 5. config_version hadir dan sama di begin/submit/complete.
func _test_config_version() -> void:
	var failures: Array[String] = []
	var values: Dictionary = {}

	var sesi_submit := MatchSession.new()
	if not sesi_submit.has_method("submit_shot"):
		failures.append("submit_shot() tidak ada di MatchSession")
	else:
		var res_submit: Variant = sesi_submit.submit_shot(_break_params())
		if res_submit is Dictionary and (res_submit as Dictionary).has("config_version"):
			values["submit"] = (res_submit as Dictionary)["config_version"]
		else:
			failures.append("config_version hilang di hasil submit_shot: %s" % str(res_submit))

	var sesi_begin := MatchSession.new()
	if not sesi_begin.has_method("begin_shot"):
		failures.append("begin_shot() belum ada di MatchSession")
	else:
		var res_begin: Variant = sesi_begin.call("begin_shot", _break_params())
		if res_begin is Dictionary and (res_begin as Dictionary).has("config_version"):
			values["begin"] = (res_begin as Dictionary)["config_version"]
		else:
			failures.append("config_version hilang di hasil begin_shot: %s" % str(res_begin))
		if _ok_of(res_begin):
			var driven: Array = _drive_until_done(sesi_begin)
			if not bool(driven[0]):
				failures.append("step_once sampai selesai gagal: %s" % str(driven[2]))
			elif not sesi_begin.has_method("complete_shot"):
				failures.append("complete_shot() belum ada di MatchSession")
			else:
				var res_complete: Variant = sesi_begin.call("complete_shot")
				if res_complete is Dictionary and (res_complete as Dictionary).has("config_version"):
					values["complete"] = (res_complete as Dictionary)["config_version"]
				else:
					failures.append("config_version hilang di hasil complete_shot: %s" % str(res_complete))

	if values.size() == 3:
		if values["begin"] != values["submit"] or values["complete"] != values["submit"]:
			failures.append("config_version beda: begin=%s submit=%s complete=%s"
				% [str(values["begin"]), str(values["submit"]), str(values["complete"])])

	_check("5 config_version hadir dan sama di hasil begin_shot, submit_shot, complete_shot",
		failures.is_empty(), "; ".join(failures))
