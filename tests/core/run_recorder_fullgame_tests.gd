extends SceneTree
## Suite pengujian MatchRecorder pertandingan PENUH sampai game over.
## Jalankan lewat tools/run-recorder-fullgame-tests.sh. Exit 0 bila semua lulus.
##
## Kasus tunggal (deterministik dalam satu build/proses):
## 1. Buat MatchSession, reset_match(), lalu MatchRecorder.begin(sesi)
##    (kontrak recorder v2), dan loop sampai rules.game_over atau
##    batas 300 tembakan sukses:
##    - Bila has_ball_in_hand_pending(), cue ditempatkan HANYA lewat
##      recorder.place_and_record(pos) dengan pos dari helper uji
##      _place_cue_ball_in_hand(): ambil target legal aktif terdekat
##      dari cue, tempatkan cue pada garis dari target menjauhi
##      pocket terdekat target sejauh 0,35 m (jarak percobaan pertama),
##      clamp ke meja dengan margin satu jari-jari bola (R), dan bila
##      ditolak sesi (overlap/pocket/di luar meja) geser deterministik
##      sepanjang garis yang sama dengan jarak yang menurun
##      (0,35 - 0,015*percobaan) sampai diterima, maksimal 20
##      percobaan place_and_record. Helper ini murni logika uji.
##      Percobaan yang ditolak tidak tercatat recorder dan tidak
##      me-mutasi sesi, jadi hanya penempatan yang diterima yang
##      menjadi aksi "place" rekaman (maksimal satu per episode
##      ball-in-hand).
##    - Lalu ShotPlanner.choose_shot(snapshot_balls,
##      session.legal_targets(), level 6, seed=jumlah tembakan sukses
##      sebelum tembakan ini) diminta, dan hasilnya dikirim lewat
##      recorder.submit_and_record({direction, speed, strike_offset}).
##      Bila submit ditolak sesi, loop berhenti dengan alasan tercatat
##      (tidak diam-diam lanjut) dan pemeriksaan game over gagal
##      secara jujur.
## 2. Pemeriksaan 1: loop berakhir dengan rules.game_over == true
##    dalam batas 300 tembakan sukses. Jumlah tembakan dan winner
##    dicetak pada baris pemeriksaan (LULUS maupun GAGAL). Bila tidak
##    selesai dalam batas, pemeriksaan ini GAGAL dengan stop_reason
##    apa adanya — batas tidak dilonggarkan diam-diam di sini.
## 3. Pemeriksaan 2: setelah game over, recorder.to_json() ->
##    MatchRecorder.replay() harus ok == true dan final_state hasil
##    replay sama persis sebagai Dictionary dengan
##    snapshot_state_data() sesi asal.
## 4. Pemeriksaan 3 (jumlah place dilaporkan jujur): actions rekaman
##    dihitung dari JSON: shot_actions harus sama dengan tembakan
##    sukses loop dan place_actions harus sama dengan penempatan
##    sukses helper. Bila actions berisi >= 1 aksi place, itu
##    dilaporkan; bila pertandingan simulasi ini tidak pernah foul
##    sehingga place == 0, pemeriksaan menerima nilai 0 itu secara
##    eksplisit (sesuai tugas) dan mencetaknya apa adanya — cakupan
##    place tetap ditanggung suite recorder lama
##    (tests/core/run_recorder_tests.gd kasus 5). Jumlah place tidak
##    pernah dipalsukan/dipaksa.
##
## Durasi wall-clock suite hanya dicetak sebagai INFO (Time sejak
## awal kasus sampai selesai replay), bukan assertion milidetik:
## waktu headless tidak deterministik antar mesin.

const MAX_SUCCESSFUL_SHOTS: int = 300
const PLANNER_LEVEL: int = 6
const PLACE_MAX_ATTEMPTS: int = 20
const PLACE_START_DISTANCE: float = 0.35
const PLACE_DISTANCE_STEP: float = 0.015

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite recorder pertandingan penuh OpenCue (MatchRecorder full game) ===")
	_test_full_game_replay()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## Nama kunci utama pertama yang berbeda antara dua Dictionary state
## (diagnostik tes saja), atau "" bila sama persis per kunci utama.
func _first_differing_key(expected: Dictionary, actual: Dictionary) -> String:
	for key_variant in expected.keys():
		var key := str(key_variant)
		if not actual.has(key_variant) or actual[key_variant] != expected[key_variant]:
			return key
	for key_variant in actual.keys():
		if not expected.has(key_variant):
			return str(key_variant)
	return ""


## Helper uji ball-in-hand: tempatkan cue lewat
## recorder.place_and_record() mengikuti target legal aktif terdekat
## dari cue pada saat ini. Jarak dari target mulai 0,35 m lalu
## menurun 0,015 m per percobaan (20 percobaan: 0,35 ... 0,065),
## sepanjang garis target menjauhi pocket terdekat target, tiap
## kandidat di-clamp ke [R, lebar-R] x [R, tinggi-R].
## Mengembalikan {"ok": bool, "error": String, "attempts": int,
## "target_id": int, "pocket": Vector2, "position": Vector2}.
## Percobaan yang ditolak sesi tidak me-mutasi sesi dan tidak
## tercatat recorder; hanya percobaan yang diterima yang berhenti
## di sini dan menjadi satu aksi place.
func _place_cue_ball_in_hand(session: MatchSession,
		recorder: MatchRecorder) -> Dictionary:
	var balls := session.snapshot_balls()
	var cue_ball: BallState = null
	for raw in balls:
		var b := raw as BallState
		if b != null and b.id == 0:
			cue_ball = b
			break
	if cue_ball == null:
		return {
			"ok": false,
			"error": "snapshot sesi tidak memuat bola cue (id 0).",
			"attempts": 0, "target_id": -1,
			"pocket": Vector2.ZERO, "position": Vector2.ZERO,
		}

	# Target legal aktif terdekat dari posisi cue saat ini (posisi cue
	# tetap terbaca dari snapshot walaupun cue baru saja masuk pocket
	# saat scratch; penempatanlah yang memindahkannya).
	var best_target: BallState = null
	var best_dist := INF
	for legal_variant in session.legal_targets():
		var tid := int(legal_variant)
		var target_ball: BallState = null
		for raw in balls:
			var candidate_ball := raw as BallState
			if candidate_ball != null and candidate_ball.id == tid:
				target_ball = candidate_ball
				break
		if target_ball == null or not target_ball.active \
				or target_ball.pocketed:
			continue
		var dist := cue_ball.position.distance_to(target_ball.position)
		if dist < best_dist:
			best_dist = dist
			best_target = target_ball
	if best_target == null:
		return {
			"ok": false,
			"error": "tidak ada target legal aktif untuk helper ball-in-hand (legal=%s)." % str(session.legal_targets()),
			"attempts": 0, "target_id": -1,
			"pocket": Vector2.ZERO, "position": Vector2.ZERO,
		}

	# Pocket terdekat dari target tersebut.
	var pockets := session.config.pocket_positions()
	var nearest_pocket: Vector2 = pockets[0]
	var nearest_pocket_dist := INF
	for pocket_variant in pockets:
		var pocket_pos: Vector2 = pocket_variant
		var pocket_dist := best_target.position.distance_to(pocket_pos)
		if pocket_dist < nearest_pocket_dist:
			nearest_pocket_dist = pocket_dist
			nearest_pocket = pocket_pos

	# Garis dari target menjauhi pocket-nya: cue ditempatkan di sisi
	# berlawanan pocket relatif terhadap target, sehingga arah
	# tembak cue->target sejajar dengan target->pocket.
	var away_raw := best_target.position - nearest_pocket
	var away_dir: Vector2 = away_raw.normalized() \
		if away_raw.length() >= 0.000001 else Vector2.LEFT

	var r := session.config.ball_radius
	var last_error := ""
	for attempt in range(PLACE_MAX_ATTEMPTS):
		var dist_from_target := PLACE_START_DISTANCE \
			- float(attempt) * PLACE_DISTANCE_STEP
		if dist_from_target <= 0.0:
			break
		var candidate := best_target.position + away_dir * dist_from_target
		candidate.x = clampf(candidate.x, r,
			session.config.table_width - r)
		candidate.y = clampf(candidate.y, r,
			session.config.table_height - r)
		var placed := recorder.place_and_record(candidate)
		if bool(placed.get("ok", false)):
			return {
				"ok": true, "error": "",
				"attempts": attempt + 1,
				"target_id": best_target.id,
				"pocket": nearest_pocket, "position": candidate,
			}
		last_error = str(placed.get("error", "penolakan tanpa pesan"))
	return {
		"ok": false,
		"error": "%d percobaan place_and_record ditolak sesi (target_id=%d pocket=%s); penolakan terakhir: %s"
			% [PLACE_MAX_ATTEMPTS, best_target.id, str(nearest_pocket), last_error],
		"attempts": PLACE_MAX_ATTEMPTS,
		"target_id": best_target.id,
		"pocket": nearest_pocket, "position": Vector2.ZERO,
	}


## Satu-satunya kasus: pertandingan penuh deterministik lewat
## ShotPlanner level 6 untuk kedua pemain sampai game over (atau
## batas 300 tembakan sukses / alasan berhenti pertama), lalu
## replay penuh dari to_json() dibandingkan persis dengan sesi asal.
func _test_full_game_replay() -> void:
	var started_ms := Time.get_ticks_msec()

	var session := MatchSession.new()
	# Kontrak recorder: pemanggil me-reset sesi lebih dulu, baru begin().
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)
	var planner := ShotPlanner.new()

	var successful_shots := 0
	var successful_places := 0
	var stop_reason := ""

	while successful_shots < MAX_SUCCESSFUL_SHOTS \
			and not session.rules.game_over:
		if session.has_ball_in_hand_pending():
			var place_info := _place_cue_ball_in_hand(session, recorder)
			if not bool(place_info.get("ok", false)):
				stop_reason = "place_and_record gagal pada akan tembakan sukses ke-%d: %s" \
					% [successful_shots + 1, str(place_info.get("error", "tanpa pesan"))]
				break
			successful_places += 1
			print("INFO place sukses #%d: target_id=%d percobaan=%d pos=%s pocket_target=%s" % [
				successful_places,
				int(place_info.get("target_id", -1)),
				int(place_info.get("attempts", 0)),
				str(place_info.get("position", Vector2.ZERO)),
				str(place_info.get("pocket", Vector2.ZERO)),
			])

		var choice: Dictionary = planner.choose_shot(
			session.snapshot_balls(), session.legal_targets(),
			PLANNER_LEVEL, successful_shots)
		if choice.is_empty() or not choice.has("direction") \
				or not choice.has("speed") \
				or not choice.has("strike_offset"):
			stop_reason = "ShotPlanner.choose_shot kosong/tidak lengkap pada akan tembakan sukses ke-%d (seed=%d): %s" \
				% [successful_shots + 1, successful_shots, str(choice)]
			break

		var result := recorder.submit_and_record({
			"direction": choice["direction"],
			"speed": choice["speed"],
			"strike_offset": choice["strike_offset"],
		})
		if not bool(result.get("ok", false)):
			stop_reason = "submit_and_record ditolak sesi pada akan tembakan sukses ke-%d (seed=%d): %s | direction=%s speed=%s strike_offset=%s" \
				% [successful_shots + 1, successful_shots,
					str(result.get("error", "penolakan tanpa pesan")),
					str(choice.get("direction", Vector2.ZERO)),
					str(choice.get("speed", 0.0)),
					str(choice.get("strike_offset", Vector2.ZERO))]
			break

		successful_shots += 1
		var shot_result: Dictionary = result.get("result", {})
		print("INFO tembakan %d sukses: target_id=%d foul=%s game_over=%s winner=%d ball_in_hand=%s" % [
			successful_shots,
			int(choice.get("target_id", -1)),
			str(bool(shot_result.get("foul", false))),
			str(bool(shot_result.get("game_over", false))),
			int(shot_result.get("winner", 0)),
			str(bool(shot_result.get("ball_in_hand", false))),
		])

	if stop_reason == "" and not session.rules.game_over:
		stop_reason = "batas %d tembakan sukses tercapai tanpa game_over" \
			% MAX_SUCCESSFUL_SHOTS

	var game_over := session.rules.game_over
	var winner := session.rules.winner_player
	var origin_final: Dictionary = session.snapshot_state_data()
	var replay_json := recorder.to_json()

	# Hitung aksi dari JSON rekaman apa adanya (tidak dari variabel
	# loop) agar pemeriksaan place membuktikan isi rekaman.
	var parsed: Variant = JSON.parse_string(replay_json)
	var parsed_ok := parsed is Dictionary
	var shot_actions := 0
	var place_actions := 0
	var unknown_actions := 0
	var total_actions := 0
	if parsed_ok:
		var actions_value: Variant = (parsed as Dictionary).get("actions", null)
		parsed_ok = actions_value is Array
		if parsed_ok:
			var actions: Array = actions_value
			total_actions = actions.size()
			for action_variant in actions:
				if action_variant is Dictionary:
					var action_type := str((action_variant as Dictionary).get("type", ""))
					if action_type == "shot":
						shot_actions += 1
					elif action_type == "place":
						place_actions += 1
					else:
						unknown_actions += 1
				else:
					unknown_actions += 1

	var replay_result := MatchRecorder.replay(replay_json)
	var replay_ok := bool(replay_result.get("ok", false))
	var replay_final: Dictionary = replay_result.get("final_state", {})
	var differing := _first_differing_key(origin_final, replay_final)
	var elapsed_ms := Time.get_ticks_msec() - started_ms

	print("INFO pertandingan penuh selesai: tembakan_sukses=%d winner=%d place=%d shot_actions=%d total_actions=%d unknown_actions=%d game_over=%s stop_reason='%s' durasi_ms=%d" % [
		successful_shots, winner, place_actions, shot_actions,
		total_actions, unknown_actions, str(game_over), stop_reason,
		elapsed_ms,
	])

	_check("1 pertandingan penuh: loop berakhir game_over=true dalam <=%d tembakan sukses (tembakan=%d winner=%d place=%d)" % [MAX_SUCCESSFUL_SHOTS, successful_shots, winner, place_actions],
		stop_reason == "" and game_over
			and successful_shots <= MAX_SUCCESSFUL_SHOTS,
		"game_over=%s winner=%d tembakan_sukses=%d stop_reason=%s"
			% [str(game_over), winner, successful_shots, stop_reason])

	_check("2 replay pertandingan penuh: to_json -> replay() ok=true dan final_state sama persis Dictionary dengan snapshot_state_data() sesi asal (tembakan=%d winner=%d place=%d)" % [successful_shots, winner, place_actions],
		replay_ok and replay_final == origin_final and differing == "",
		"replay_ok=%s reason=%s beda_kunci=%s tembakan=%d winner=%d place=%d"
			% [str(replay_ok),
				str(replay_result.get("reason", replay_result.get("error", ""))),
				differing, successful_shots, winner, place_actions])

	# Sesuai tugas: place>=1 lulus karena ada aksi place; place==0
	# (tidak pernah foul pada simulasi ini) juga diterima tetapi
	# wajib dilaporkan apa adanya di nama/detail pemeriksaan ini
	# dan baris INFO di atas — tidak dipalsukan menjadi >=1. Yang
	# ditegakkan di cabang mana pun: hitungan JSON rekaman konsisten
	# dengan tembakan/penempatan sukses loop dan tanpa aksi asing.
	_check("3 aksi place dilaporkan jujur dari rekaman: place=%d shot_actions=%d (place>=1 terisi, atau place=0 diterima sesuai tugas dan dicetak apa adanya)" % [place_actions, shot_actions],
		parsed_ok and unknown_actions == 0
			and total_actions == shot_actions + place_actions
			and shot_actions == successful_shots
			and place_actions == successful_places
			and (place_actions >= 1 or place_actions == 0),
		"parsed_ok=%s place=%d shot_actions=%d total=%d unknown=%d tembakan_sukses=%d place_sukses_helper=%d"
			% [str(parsed_ok), place_actions, shot_actions,
				total_actions, unknown_actions, successful_shots,
				successful_places])
