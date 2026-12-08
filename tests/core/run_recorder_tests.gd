extends SceneTree
## Suite pengujian MatchRecorder (replay JSON satu pertandingan, ADR 0002).
## Jalankan lewat tools/run-recorder-tests.sh. Exit 0 bila semua lulus.
##
## Kasus:
## 1. Rekam pertandingan mini deterministik: break tetap (arah +x,
##    speed 6, offset nol), lalu tembakan lanjutan deterministik
##    lewat submit_and_record saja (tanpa penempatan bola apa pun).
##    Urutan submit sukses yang tercatat harus >= 2. to_json() lalu
##    replay() harus ok dan final_state-nya sama persis sebagai
##    Dictionary dengan snapshot_state_data() sesi asal.
##    (Penyesuaian bentuk v2: rekaman kini version 2 dengan
##    "actions" berisi {"type": "shot", "canonical": ...} dan
##    "physics_config" lengkap, bukan lagi "shots" versi 1.)
## 2. Rekaman kosong tanpa tembakan: replay ok, final == initial.
##    (Penyesuaian bentuk v2: yang kosong adalah "actions".)
## 3. Korupsi satu angka speed pada JSON rekaman: replay ok == false
##    dengan alasan (bukan crash).
##    (Penyesuaian bentuk v2: speed yang diubah adalah canonical
##    tembakan pertama di actions[0].)
## 4. JSON rusak total: replay ok == false dengan alasan parse.
## 5. Ball-in-hand: tembakan tanpa kontak dari rack -> foul ->
##    place_and_record(posisi bebas tetap) -> tembakan sah;
##    replay() ok dan final sama persis.
## 6. Config kustom (rolling_friction=0,02): satu tembakan direkam;
##    replay() ok dan final sama, membuktikan physics_config
##    terekam yang dipakai replay, bukan default.
## 7. Kompatibilitas v1: Dictionary rekaman versi 1 manual (kunci
##    "shots" canonical langsung, tanpa physics_config/actions)
##    ditambah final_state sesi asal; replay() ok.
##
## Penyesuaian deterministik tembakan lanjutan (kasus 1): setelah
## break, tembakan kedua yang dicoba pertama adalah RIGHT speed 3
## offset nol — pasangan yang sama terbukti diterima pada suite
## MatchSession (_test_determinism di run_match_session_tests.gd).
## Bila tembakan lanjutan ditolak sesi (mis. ball-in-hand pending
## dari hasil tembakan sebelumnya menolak semua submit sampai bola
## cue ditempatkan, dan recorder memang tidak menempatkan bola),
## kandidat tetap berikutnya dalam daftar tetap dicoba berurutan;
## penolakan submit_shot tidak me-mutasi sesi dan tidak dicatat
## recorder, sehingga pilihan yang pertama diterima tetap
## deterministik pada build yang sama dan replay memakai
## canonical_shot tercatat, bukan kandidat yang dicoba.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite recorder replay OpenCue (MatchRecorder) ===")
	_test_record_and_replay()
	_test_empty_recording()
	_test_corrupted_speed()
	_test_broken_json()
	_test_ball_in_hand_recording()
	_test_custom_config_recording()
	_test_v1_compat_recording()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## Coba kandidat tembakan tetap berurutan lewat recorder sampai satu
## diterima. Mengembalikan true bila ada kandidat yang diterima.
## Kandidat yang ditolak tidak tercatat dan tidak me-mutasi sesi.
func _submit_first_accepted(recorder: MatchRecorder, candidates: Array) -> bool:
	for params_variant in candidates:
		var params: Dictionary = params_variant
		var res := recorder.submit_and_record(params)
		if bool(res.get("ok", false)):
			return true
	return false


## Rekaman JSON pertandingan mini (break + tembakan kedua yang
## diketahui sah) untuk kasus korupsi. Mengembalikan "" bila setup
## gagal; pemeriksaan pemanggil akan gagal secara eksplisit.
func _make_small_recording_json() -> String:
	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)
	var first := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	if not bool(first.get("ok", false)):
		return ""
	var second_ok := _submit_first_accepted(recorder, [
		{
			"direction": Vector2.RIGHT, "speed": 3.0,
			"strike_offset": Vector2.ZERO,
		},
	])
	if not second_ok:
		return ""
	return recorder.to_json()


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


## 1. Rekam pertandingan mini deterministik lalu replay.
func _test_record_and_replay() -> void:
	var session := MatchSession.new()
	# Kontrak recorder: pemanggil me-reset sesi lebih dulu, baru begin().
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)

	var successes := 0
	var attempts := 0

	# Tembakan 1: break tetap, tengah, speed 6.
	attempts += 1
	var first := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	if bool(first.get("ok", false)):
		successes += 1

	# Tembakan 2: kandidat pertama adalah tembakan kedua tetap yang
	# terbukti sah di suite sesi (RIGHT speed 3 offset nol).
	attempts += 1
	if _submit_first_accepted(recorder, [
		{
			"direction": Vector2.RIGHT, "speed": 3.0,
			"strike_offset": Vector2.ZERO,
		},
		{
			"direction": Vector2(0.25, 1.0), "speed": 2.0,
			"strike_offset": Vector2(0.2, 0.0),
		},
		{
			"direction": Vector2.LEFT, "speed": 2.0,
			"strike_offset": Vector2.ZERO,
		},
	]):
		successes += 1

	# Tembakan 3: kandidat tetap beragam arah/speed/offset. Bila sesi
	# menolak semua kandidat (mis. ball-in-hand pending yang tidak
	# dilayani recorder), tidak ada yang dicatat dan syarat
	# "tercatat >= 2" tetap dipenuhi dua tembakan sebelumnya.
	attempts += 1
	if _submit_first_accepted(recorder, [
		{
			"direction": Vector2(0.25, 1.0), "speed": 2.0,
			"strike_offset": Vector2(0.2, 0.0),
		},
		{
			"direction": Vector2(-0.5, -1.0), "speed": 2.5,
			"strike_offset": Vector2(0.0, 0.3),
		},
		{
			"direction": Vector2.DOWN, "speed": 1.5,
			"strike_offset": Vector2(-0.3, 0.2),
		},
		{
			"direction": Vector2.RIGHT, "speed": 1.5,
			"strike_offset": Vector2(0.0, -0.4),
		},
	]):
		successes += 1

	var replay_json := recorder.to_json()
	var parsed: Variant = JSON.parse_string(replay_json)
	var shape_ok := parsed is Dictionary
	var recorded_actions: Array = []
	var first_shot: Dictionary = {}
	var first_action_type := ""
	var physics_ok := false
	var config_ok := false
	if shape_ok:
		var record: Dictionary = parsed
		var initial_config := int(
			(record.get("initial_state", {}) as Dictionary)
				.get("config_version", -2))
		config_ok = int(record.get("config_version", -1)) \
				== MatchSession.CONFIG_VERSION \
			and initial_config == MatchSession.CONFIG_VERSION
		var actions_value: Variant = record.get("actions", null)
		if actions_value is Array:
			recorded_actions = actions_value
		var first_value: Variant = \
			recorded_actions[0] if recorded_actions.size() > 0 else null
		if first_value is Dictionary:
			first_action_type = str((first_value as Dictionary).get("type", ""))
			var canon_value: Variant = \
				(first_value as Dictionary).get("canonical", null)
			if canon_value is Dictionary:
				first_shot = canon_value
		var physics_value: Variant = record.get("physics_config", null)
		physics_ok = physics_value is Dictionary \
			and (physics_value as Dictionary).has("rolling_friction")
		shape_ok = str(record.get("format", "")) == "opencue-replay" \
			and int(record.get("version", -1)) == 2 \
			and record.has("physics_config") and record.has("actions") \
			and first_action_type == "shot" \
			and record.has("initial_state") and record.has("final_state") \
			and first_shot.keys().size() == 3 \
			and first_shot.has("direction") and first_shot.has("speed") \
			and first_shot.has("strike_offset") \
			and float(first_shot.get("speed", -1.0)) == 6.0
	var canonical_ok := false
	if first_shot.has("direction") and first_shot.has("strike_offset"):
		var dir_arr: Array = first_shot["direction"]
		var off_arr: Array = first_shot["strike_offset"]
		canonical_ok = dir_arr.size() == 2 and off_arr.size() == 2 \
			and float(dir_arr[0]) == 1.0 and float(dir_arr[1]) == 0.0 \
			and float(off_arr[0]) == 0.0 and float(off_arr[1]) == 0.0

	var replay_result := MatchRecorder.replay(replay_json)
	var replay_ok := bool(replay_result.get("ok", false))
	var replay_final: Dictionary = replay_result.get("final_state", {})
	var origin_final: Dictionary = session.snapshot_state_data()
	var differing := _first_differing_key(origin_final, replay_final)

	_check("1 recorder: >=2 submit sukses tercatat sebagai canonical_shot, replay ok dan final_state sama persis Dictionary dengan sesi asal",
		attempts == 3 and successes >= 2
			and recorded_actions.size() == successes
			and shape_ok and config_ok and physics_ok and canonical_ok
			and replay_ok and str(replay_result.get("reason", "")) != ""
			and replay_final == origin_final and differing == "",
		"successes=%d recorded=%d shape=%s config=%s physics=%s canonical=%s replay_ok=%s reason=%s beda_kunci=%s"
			% [successes, recorded_actions.size(), str(shape_ok),
				str(config_ok), str(physics_ok), str(canonical_ok), str(replay_ok),
				str(replay_result.get("reason", replay_result.get("error", ""))),
				differing])


## 2. Rekaman kosong: tanpa tembakan, replay ok dan final == initial.
func _test_empty_recording() -> void:
	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)
	var initial_expected: Dictionary = session.snapshot_state_data()

	var replay_json := recorder.to_json()
	var parsed: Variant = JSON.parse_string(replay_json)
	var actions_empty := false
	if parsed is Dictionary:
		var actions_value: Variant = (parsed as Dictionary).get("actions", null)
		actions_empty = actions_value is Array and (actions_value as Array).is_empty()

	var replay_result := MatchRecorder.replay(replay_json)
	var replay_final: Dictionary = replay_result.get("final_state", {})
	_check("2 recorder kosong: replay ok, actions kosong, final_state sama dengan initial_state sesi",
		actions_empty and bool(replay_result.get("ok", false))
			and replay_final == initial_expected,
		"actions_empty=%s ok=%s reason=%s beda_kunci=%s"
			% [str(actions_empty), str(replay_result.get("ok", false)),
				str(replay_result.get("reason", "")),
				_first_differing_key(initial_expected, replay_final)])


## 3. Korupsi satu angka speed: replay harus ok == false ber-alasan.
func _test_corrupted_speed() -> void:
	var replay_json := _make_small_recording_json()
	var parsed: Variant = JSON.parse_string(replay_json) \
		if replay_json != "" else null
	var corrupted_ok_setup := parsed is Dictionary
	var corrupted_json := ""
	if corrupted_ok_setup:
		var record: Dictionary = parsed
		var actions: Array = record.get("actions", [])
		if actions.size() > 0 and actions[0] is Dictionary:
			var canon_value: Variant = \
				(actions[0] as Dictionary).get("canonical", null)
			if canon_value is Dictionary:
				var first_shot: Dictionary = canon_value
				# Ubah deterministik speed tembakan pertama 6,0 -> 7,0;
				# tetap dalam batas sah, jadi replay berjalan tetapi
				# hasil akhir tidak boleh sama dengan rekaman asal.
				first_shot["speed"] = float(first_shot.get("speed", 6.0)) + 1.0
				corrupted_json = JSON.stringify(record)
			else:
				corrupted_ok_setup = false
		else:
			corrupted_ok_setup = false

	var result := MatchRecorder.replay(corrupted_json) \
		if corrupted_json != "" else {"ok": true, "reason": "setup korupsi gagal"}
	_check("3 recorder korup: satu speed diubah -> replay ok=false dengan alasan (bukan crash)",
		corrupted_ok_setup and corrupted_json != ""
			and not bool(result.get("ok", true))
			and str(result.get("reason", "")) != "",
		"setup=%s result=%s" % [str(corrupted_ok_setup), str(result)])


## 4. JSON rusak total: replay ok == false dengan alasan parse.
func _test_broken_json() -> void:
	var result := MatchRecorder.replay("{ini bukan json sama sekali")
	_check("4 recorder JSON rusak total: replay ok=false dengan alasan parse dan final_state Dictionary kosong",
		not bool(result.get("ok", true))
			and str(result.get("reason", "")).to_lower().contains("parse")
			and str(result.get("error", "")).to_lower().contains("parse")
			and result.get("final_state", null) is Dictionary,
		"result=%s" % str(result))


## 5. Ball-in-hand: foul tanpa kontak -> place_and_record -> tembakan sah.
## Cue mulai di seperempat lebar meja, rack di tiga perempat; tembakan
## pertama lurus Vector2.UP menjauhi rack pasti tanpa kontak bola
## objek, sehingga rules menyatakan foul dan ball-in-hand tertunda.
## Posisi penempatan tetap (0,635, 0,635) adalah posisi awal cue yang
## bebas: jauh dari rack, di dalam meja, dan jauh dari pocket.
func _test_ball_in_hand_recording() -> void:
	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)

	var first := recorder.submit_and_record({
		"direction": Vector2.UP,
		"speed": 2.0,
		"strike_offset": Vector2.ZERO,
	})
	var first_result: Dictionary = first.get("result", {})
	var foul_ok := bool(first.get("ok", false)) \
		and bool(first_result.get("foul", false)) \
		and session.has_ball_in_hand_pending()

	var placed_pos := Vector2(0.635, 0.635)
	var placed := recorder.place_and_record(placed_pos)
	var place_ok := bool(placed.get("ok", false)) \
		and not session.has_ball_in_hand_pending()

	var second := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 3.0,
		"strike_offset": Vector2.ZERO,
	})
	var second_ok := bool(second.get("ok", false))

	var replay_json := recorder.to_json()
	var parsed: Variant = JSON.parse_string(replay_json)
	var actions_ok := false
	if parsed is Dictionary:
		var actions_value: Variant = (parsed as Dictionary).get("actions", null)
		if actions_value is Array and (actions_value as Array).size() == 3:
			var acts: Array = actions_value
			if acts[0] is Dictionary and acts[1] is Dictionary \
					and acts[2] is Dictionary:
				var place_action: Dictionary = acts[1]
				var pos_value: Variant = place_action.get("pos", null)
				var pos_ok := false
				if pos_value is Array and (pos_value as Array).size() == 2:
					var pos_arr: Array = pos_value
					pos_ok = absf(float(pos_arr[0]) - placed_pos.x) < 1e-9 \
						and absf(float(pos_arr[1]) - placed_pos.y) < 1e-9
				actions_ok = str((acts[0] as Dictionary).get("type", "")) == "shot" \
					and str(place_action.get("type", "")) == "place" \
					and str((acts[2] as Dictionary).get("type", "")) == "shot" \
					and pos_ok

	var replay_result := MatchRecorder.replay(replay_json)
	var replay_final: Dictionary = replay_result.get("final_state", {})
	var origin_final: Dictionary = session.snapshot_state_data()
	_check("5 recorder ball-in-hand: tembakan tanpa kontak foul -> place_and_record -> tembakan sah, replay ok dan final sama persis",
		foul_ok and place_ok and second_ok and actions_ok
			and bool(replay_result.get("ok", false))
			and replay_final == origin_final,
		"foul=%s place=%s second=%s actions=%s replay=%s reason=%s beda_kunci=%s"
			% [str(foul_ok), str(place_ok), str(second_ok), str(actions_ok),
				str(bool(replay_result.get("ok", false))),
				str(replay_result.get("reason", "")),
				_first_differing_key(origin_final, replay_final)])


## 6. Config kustom: rolling_friction=0,02 harus terekam dan dipakai
## replay. Bila replay memakai PhysicsConfig default (0,01), hasil
## akhir tembakan break ini akan berbeda dan replay harus gagal;
## replay ok dengan final sama membuktikan config terekam dipakai.
func _test_custom_config_recording() -> void:
	var cfg := PhysicsConfig.new()
	cfg.rolling_friction = 0.02
	var session := MatchSession.new(cfg)
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)

	var first := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var shot_ok := bool(first.get("ok", false))

	var replay_json := recorder.to_json()
	var parsed: Variant = JSON.parse_string(replay_json)
	var config_ok := false
	var fields_ok := false
	if parsed is Dictionary:
		var pcfg_value: Variant = (parsed as Dictionary).get("physics_config", null)
		if pcfg_value is Dictionary:
			var pcfg: Dictionary = pcfg_value
			config_ok = pcfg.has("rolling_friction") \
				and absf(float(pcfg.get("rolling_friction", -1.0)) - 0.02) < 1e-12
			fields_ok = pcfg.size() == 23
			for field_variant in [
					"gravity", "table_width", "table_height", "ball_radius",
					"ball_mass", "sliding_friction", "rolling_friction",
					"ball_restitution", "ball_friction",
					"cushion_restitution", "cushion_friction",
					"cushion_spin_retention", "spin_decay", "stop_speed",
					"slip_threshold", "max_strike_offset", "substep_dt",
					"pocket_capture_radius", "corner_pocket_mouth",
					"side_pocket_mouth", "corner_jaw_angle_deg",
					"side_jaw_angle_deg", "jaw_length"]:
				var field := str(field_variant)
				if not pcfg.has(field) \
						or (typeof(pcfg[field]) != TYPE_FLOAT \
							and typeof(pcfg[field]) != TYPE_INT):
					fields_ok = false

	var replay_result := MatchRecorder.replay(replay_json)
	var replay_final: Dictionary = replay_result.get("final_state", {})
	var origin_final: Dictionary = session.snapshot_state_data()
	_check("6 recorder config kustom: rolling_friction=0,02 terekam lengkap (23 field) dan dipakai replay, final sama persis",
		shot_ok and config_ok and fields_ok
			and bool(replay_result.get("ok", false))
			and replay_final == origin_final,
		"shot=%s config=%s fields=%s replay=%s reason=%s beda_kunci=%s"
			% [str(shot_ok), str(config_ok), str(fields_ok),
				str(bool(replay_result.get("ok", false))),
				str(replay_result.get("reason", "")),
				_first_differing_key(origin_final, replay_final)])


## 7. Kompatibilitas v1: Dictionary rekaman versi 1 dibangun manual
## dari sesi saat ini — kunci "shots" berisi canonical_shot langsung
## dari hasil submit, tanpa physics_config maupun actions — lalu
## replay() harus ok dan final sama dengan sesi asal.
func _test_v1_compat_recording() -> void:
	var session := MatchSession.new()
	session.reset_match()
	var initial_state: Dictionary = session.snapshot_state_data()
	var recorder := MatchRecorder.new()
	recorder.begin(session)

	var first := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var shot_ok := bool(first.get("ok", false))
	var canonical_value: Variant = first.get("canonical_shot", null)
	var canonical_ok := canonical_value is Dictionary

	var v1_record: Dictionary = {}
	if canonical_ok:
		v1_record = {
			"format": "opencue-replay",
			"version": 1,
			"config_version": MatchSession.CONFIG_VERSION,
			"initial_state": initial_state,
			"shots": [(canonical_value as Dictionary).duplicate(true)],
			"final_state": session.snapshot_state_data(),
		}
	var shape_ok := canonical_ok and v1_record.has("shots") \
		and not v1_record.has("physics_config") \
		and not v1_record.has("actions")
	var v1_json := JSON.stringify(v1_record, "", true, true) \
		if canonical_ok else ""

	var replay_result := MatchRecorder.replay(v1_json) \
		if v1_json != "" else {"ok": false, "reason": "setup v1 gagal", "final_state": {}}
	var replay_final: Dictionary = replay_result.get("final_state", {})
	var origin_final: Dictionary = session.snapshot_state_data()
	_check("7 recorder kompatibilitas v1: rekaman manual shots tanpa physics_config tetap dapat diputar replay() ok dan final sama",
		shot_ok and shape_ok and bool(replay_result.get("ok", false))
			and replay_final == origin_final,
		"shot=%s shape=%s replay=%s reason=%s beda_kunci=%s"
			% [str(shot_ok), str(shape_ok),
				str(bool(replay_result.get("ok", false))),
				str(replay_result.get("reason", "")),
				_first_differing_key(origin_final, replay_final)])
