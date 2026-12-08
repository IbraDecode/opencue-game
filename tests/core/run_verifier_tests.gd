extends SceneTree
## Suite pengujian verifier replay bukti (MatchRecorder.verify_replay_text).
## Jalankan lewat tools/run-verifier-tests.sh. Exit 0 bila semua lulus.
##
## Kontrak yang dikunci suite ini:
##   replay_hash         = SHA-256(replay_json persis) hex lowercase
##   signature_expected  = HMAC-SHA256(key,
##       "%d|%d|%s|%d" % [match_id, winner, replay_hash,
##       config_version]) hex lowercase
##   winner              = final_state["winner"] level atas snapshot
##       sesi (0 belum selesai, 1/2 pemenang game-over). Verifier
##       bukti menolak winner 0.
##   backend_winner_id   = domain winner untuk tanda tangan bila
##       pemanggil meneruskannya (> 0): ID pemain backend yang
##       diverifikasi server backend, BUKAN slot sesi 1/2. Bila 0,
##       verifier memakai winner slot final_state sebagai fallback
##       kompatibilitas lokal. Kasus 6-8 mengunci semantik ini.
## SHA-256/HMAC dihitung langsung di tes (HashingContext dan
## Crypto.hmac_digest, pola suite run_signature_tests.gd) tanpa
## memanggil kode produksi penanda tangan untuk nilai harapannya.
## Satu pemeriksaan tambahan membandingkan hasilnya dengan
## BackendReporter.sha256_hex()/sign_result() produksi, karena
## tugas verifier adalah membuktikan formula yang sama dengan
## producer reporter -- bukan mendefinisikan formula kedua.
##
## Pilihan fixture sukses (penting, dibaca sebelum menyunting):
## rekaman mini break + tembakan kedua yang belum game-over selalu
## mempunyai winner 0, sehingga menurut kontrak verifier ia tidak
## mungkin menjadi kasus sukses (kasus 5 membuktikan penolakan
## itu). Fixture sukses di sini karena itu adalah REKAMAN PENUTUP
## game-over yang tetap dibuat lewat MatchRecorder:
##   sesi di-reset, snapshot v2 akhir yang sah dimuat lewat
##   load_state_data() (grup solid pemain 1 habis, bola 8 di depan
##   pocket sisi, cue segaris di belakangnya), recorder.begin(sesi)
##   menyalin snapshot itu sebagai initial_state, lalu satu
##   tembakan legal lewat submit_and_record() memasukkan bola 8
##   sehingga sesi selesai dengan winner 1. Isi rekaman, urutan
##   aksi, dan final_state dihasilkan recorder persis seperti
##   rekaman server mana pun; yang dibuat tangan hanya posisi
##   awal skenario akhir ini.
##
## Kasus:
## 1. Sukses: rekaman penutup game-over -> verify ok dengan
##    signature hitung manual (dan tanpa expected_signature, dan
##    dengan expected_signature huruf besar), seluruh bidang
##    hasil cocok (hash, signature_expected, winner, config,
##    shot_count), sha256_hex produksi cocok dengan hitungan tes,
##    dan signature_expected cocok dengan
##    BackendReporter.sign_result produksi.
## 2. Signature untuk winner lain (pesan diubah) -> ok=false
##    alasan tanda tangan, bidang hasil tetap terisi benar.
## 3. Satu speed canonical diubah pada teks rekaman -> hash
##    berubah, signature atas hash baru (signature_expected
##    verifier) berbeda dari signature lama, verify dengan
##    signature lama ok=false.
## 4. Rekaman v1 manual (shots, tanpa physics_config/actions)
##    yang masih dapat diputar replay() -> verify menolaknya
##    untuk bukti dengan alasan v1/version 2.
## 5. Rekaman 1 break saja (winner=0, belum game over) -> verify
##    ok=false dengan alasan belum game over, baik tanpa
##    expected_signature maupun dengan signature manual winner 0
##    yang benar untuk hashnya.
## 6. Winner backend: fixture game-over yang sama (slot final_state
##    = 1) diverifikasi dengan backend_winner_id=1042 dan signature
##    yang dihitung tes memakai 1042 -> ok=true,
##    backend_winner_id=1042, slot_winner_id=1, dan
##    signature_expected sama dengan signature backend itu.
## 7. Signature slot (1) tetapi diverifikasi dengan
##    backend_winner_id=1042 -> ok=false tanda tangan tidak cocok.
## 8. backend_winner_id=0 -> DITOLAK (fallback slot dihapus pada
##    integrasi pemimpin tim sesuai audit arsitek; bukti wajib
##    meneruskan player_id backend dari assignment).
## 9. Manifest config cocok default: config_fingerprint(
##    PhysicsConfig.new()) == CONFIG_MANIFEST[1] (dua-duanya dihitung
##    di tes dari produksi), dan rekaman default terverifikasi ok
##    dengan config_fingerprint itu pada hasil sukses.
## 10. Config dimanipulasi: satu nilai physics_config diubah pada
##    teks rekaman dan signature dihitung ulang dengan benar atas
##    hash teks baru (kunci uji) -> replay() sendiri tetap ok untuk
##    varian utama, tetapi verify GAGAL di gerbang manifest; ini
##    membuktikan manifest adalah gerbang terpisah dari replay.
## 11. config_version diubah ke 99 (signature dihitung ulang untuk
##    tuple itu) -> gagal di gerbang config_version yang ada,
##    bukan crash.

const KEY_UJI: String = "kunci-uji-loopback"
const MATCH_ID_UJI: int = 7
## ID pemain backend uji untuk kasus 6-8: sengaja jauh dari slot
## sesi 1/2 agar tertukarnya domain winner backend dengan slot
## langsung terlihat sebagai signature yang berbeda.
const BACKEND_WINNER_ID_UJI: int = 1042

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite verifier replay bukti OpenCue (verify_replay_text) ===")
	var penutup := _make_gameover_recording()
	var break_saja := _make_break_recording()
	_test_success(penutup)
	_test_wrong_winner_signature(penutup)
	_test_corrupted_speed(penutup)
	_test_v1_rejected(penutup)
	_test_not_gameover(break_saja)
	_test_backend_winner_success(penutup)
	_test_backend_winner_rejects_slot_signature(penutup)
	_test_backend_winner_fallback_zero(penutup)
	_test_manifest_default_cocok(penutup)
	_test_config_dimanipulasi_manifest(penutup)
	_test_config_version_99(penutup)
	_test_fingerprint_roundtrip_json(penutup)
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## SHA-256 manual tes (HashingContext), sama konstruksinya dengan
## suite signature; "" hanya bila engine gagal memulai hashing.
func _sha256_hex(text: String) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if ctx.update(text.to_utf8_buffer()) != OK:
		return ""
	return ctx.finish().hex_encode().to_lower()


## Signature manual tes: HMAC-SHA256 pesan persis
## "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version].
func _sign(key: String, match_id: int, winner_id: int,
		replay_hash: String, config_version: int) -> String:
	var pesan := "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version]
	var crypto := Crypto.new()
	var digest: PackedByteArray = crypto.hmac_digest(
		HashingContext.HASH_SHA256, key.to_utf8_buffer(), pesan.to_utf8_buffer())
	return digest.hex_encode().to_lower()


## Bidang terbaca dari teks rekaman: ok parse, winner level atas
## final_state, config_version rekaman, jumlah actions, dan
## Dictionary rekaman utuhnya ({} bila gagal parse).
func _record_fields(replay_json: String) -> Dictionary:
	var hasil := {
		"ok": false, "winner": -1, "config_version": -1,
		"shot_count": -1, "record": {},
	}
	var parsed: Variant = JSON.parse_string(replay_json) \
		if replay_json != "" else null
	if not (parsed is Dictionary):
		return hasil
	var record: Dictionary = parsed
	hasil["ok"] = true
	hasil["record"] = record
	hasil["config_version"] = int(record.get("config_version", -1))
	var actions_value: Variant = record.get("actions", null)
	if actions_value is Array:
		hasil["shot_count"] = (actions_value as Array).size()
	var final_value: Variant = record.get("final_state", null)
	if final_value is Dictionary:
		hasil["winner"] = int((final_value as Dictionary).get("winner", -1))
	return hasil


## Rekaman break saja dari rack awal lewat MatchRecorder (pola
## suite recorder): satu tembakan RIGHT speed 6. Untuk kasus 5,
## winner final_state-nya pasti 0.
func _make_break_recording() -> Dictionary:
	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)
	var shot := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var json := recorder.to_json()
	var fields := _record_fields(json)
	return {
		"ok": bool(shot.get("ok", false)) and bool(fields.get("ok", false)),
		"json": json,
		"winner": int(fields.get("winner", -1)),
		"config_version": int(fields.get("config_version", -1)),
		"shot_count": int(fields.get("shot_count", -1)),
		"record": fields.get("record", {}),
	}


## Rekaman penutup game-over lewat MatchRecorder (lihat catatan
## fixture di kepala berkas): snapshot v2 akhir dimuat ke sesi,
## recorder.begin() merekamnya sebagai initial_state, lalu satu
## tembakan draw (0,-1) speed 2 offset y=-0,4 memasukkan bola 8 pemain 1 dari depan
## pocket sisi (1,27; 0) dalam koordinat sim. Semua bola lain
## adalah operan snapshot: solid 1-7 sudah masuk (pocketed),
## stripe 9-15 masih aktif di baris jauh dari garis tembakan.
func _make_gameover_recording() -> Dictionary:
	var session := MatchSession.new()
	session.reset_match()
	var state: Dictionary = session.snapshot_state_data().duplicate(true)
	state["current_player"] = 1
	state["groups_assigned"] = true
	state["group_of"] = {"1": "solid", "2": "stripe"}
	var pocketed_data: Dictionary = {}
	for ball_id in range(1, 16):
		pocketed_data[str(ball_id)] = ball_id <= 7
	state["rules_pocketed"] = pocketed_data
	state["game_over"] = false
	state["winner"] = 0
	state["ball_in_hand_pending"] = false
	state["next_is_break"] = false
	state["shot_index"] = 20
	var balls: Array = state.get("balls", [])
	for i in range(balls.size()):
		if not (balls[i] is Dictionary):
			continue
		var entry: Dictionary = balls[i]
		var bid := int(entry.get("id", -1))
		entry["v"] = [0.0, 0.0]
		entry["s"] = [0.0, 0.0, 0.0]
		match bid:
			0:
				entry["p"] = [1.27, 0.45]
				entry["a"] = true
				entry["pocketed"] = false
			8:
				entry["p"] = [1.27, 0.18]
				entry["a"] = true
				entry["pocketed"] = false
			_:
				if bid >= 1 and bid <= 7:
					entry["a"] = false
					entry["pocketed"] = true
				elif bid >= 9 and bid <= 15:
					entry["p"] = [0.3 + float(bid - 9) * 0.3, 1.05]
					entry["a"] = true
					entry["pocketed"] = false
	state["balls"] = balls
	var loaded_ok := session.load_state_data(state)

	var recorder := MatchRecorder.new()
	recorder.begin(session)
	# Draw (offset y negatif): tanpa draw, topspin alami pukulan
	# membuat cue follow masuk pocket yang sama sesudah kontak
	# (scratch -> foul -> winner lawan, teramati pada pengembangan
	# fixture ini). Dengan draw cue tertarik balik menjauhi pocket.
	var shot := recorder.submit_and_record({
		"direction": Vector2(0.0, -1.0),
		"speed": 2.0,
		"strike_offset": Vector2(0.0, -0.4),
	})
	var shot_result: Dictionary = shot.get("result", {})
	var json := recorder.to_json()
	var fields := _record_fields(json)
	var setup_ok := loaded_ok and bool(shot.get("ok", false)) \
		and bool(shot_result.get("game_over", false)) \
		and int(shot_result.get("winner", 0)) == 1 \
		and int(fields.get("winner", -1)) == 1 \
		and bool(fields.get("ok", false))
	return {
		"ok": setup_ok,
		"loaded_ok": loaded_ok,
		"shot_ok": bool(shot.get("ok", false)),
		"shot_game_over": bool(shot_result.get("game_over", false)),
		"shot_winner": int(shot_result.get("winner", 0)),
		"session_winner": session.winner_id(),
		"json": json,
		"winner": int(fields.get("winner", -1)),
		"config_version": int(fields.get("config_version", -1)),
		"shot_count": int(fields.get("shot_count", -1)),
		"record": fields.get("record", {}),
		"detail": "loaded=%s shot=%s result=%s" % [str(loaded_ok), str(shot), str(shot_result)],
	}


## 1. Sukses penuh pada rekaman penutup, termasuk kesamaan
## formula dengan producer BackendReporter.
func _test_success(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var manual_sig := _sign(KEY_UJI, MATCH_ID_UJI, winner, manual_hash, config_version)
	var reporter_sig := BackendReporter.sign_result(
		MATCH_ID_UJI, winner, manual_hash, config_version, KEY_UJI)
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, manual_sig, winner)
	var result_tanpa_sig := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, "", winner)
	var result_huruf_besar := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, manual_sig.to_upper(), winner)
	_check("1 verifier sukses: rekaman penutup game-over lewat recorder -> verify ok (dengan signature manual, tanpa expected, dan expected huruf besar), bidang hasil cocok, dan formula sama dengan BackendReporter produksi",
		bool(fixture.get("ok", false)) and json != ""
			and winner == 1 and int(fixture.get("session_winner", 0)) == 1
			and config_version == MatchSession.CONFIG_VERSION
			and int(fixture.get("shot_count", -1)) >= 1
			and manual_hash != ""
			and MatchRecorder.sha256_hex(json) == manual_hash
			and BackendReporter.sha256_hex(json) == manual_hash
			and manual_sig == reporter_sig
			and bool(result.get("ok", false))
			and bool(result_tanpa_sig.get("ok", false))
			and bool(result_huruf_besar.get("ok", false))
			and str(result.get("replay_hash", "")) == manual_hash
			and str(result.get("signature_expected", "")) == manual_sig
			and int(result.get("winner_id", -1)) == winner
			and int(result.get("config_version", -1)) == config_version
			and int(result.get("shot_count", -1)) == int(fixture.get("shot_count", -2))
			and str(result.get("reason", "")) != "",
		"fixture=%s winner=%d config=%d manual_hash=%s manual_sig=%s reporter_sig=%s result=%s tanpa_sig_ok=%s besar_ok=%s"
			% [str(fixture.get("detail", "")), winner, config_version,
				manual_hash, manual_sig, reporter_sig, str(result),
				str(bool(result_tanpa_sig.get("ok", false))),
				str(bool(result_huruf_besar.get("ok", false)))])


## 2. Signature dihitung untuk winner lain -> verifikasi gagal
## tanda tangan, walau replay dan winner rekaman sah.
func _test_wrong_winner_signature(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var sig_benar := _sign(KEY_UJI, MATCH_ID_UJI, winner, manual_hash, config_version)
	var sig_winner_lain := _sign(KEY_UJI, MATCH_ID_UJI, 3 - winner, manual_hash, config_version)
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, sig_winner_lain, winner)
	var reason := str(result.get("reason", "")).to_lower()
	_check("2 verifier tanda tangan winner lain: signature untuk winner berbeda -> ok=false alasan tanda tangan tidak cocok, signature_expected tetap milik winner rekaman",
		bool(fixture.get("ok", false)) and winner >= 1 and winner <= 2
			and sig_winner_lain != "" and sig_winner_lain != sig_benar
			and not bool(result.get("ok", true))
			and reason.contains("tanda tangan")
			and str(result.get("signature_expected", "")) == sig_benar
			and str(result.get("replay_hash", "")) == manual_hash
			and int(result.get("winner_id", -1)) == winner,
		"sig_benar=%s sig_winner_lain=%s result=%s" % [sig_benar, sig_winner_lain, str(result)])


## 3. Speed canonical diubah pada teks rekaman (parse-ubah-
## stringify, pola suite signature): hash berubah sehingga
## signature lama tidak cocok; verify dengan signature lama
## harus ok=false apa pun tahap yang lebih dulu mendeteksinya.
func _test_corrupted_speed(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var hash_asal := _sha256_hex(json)
	var sig_lama := _sign(KEY_UJI, MATCH_ID_UJI, winner, hash_asal, config_version)
	var corrupted_json := ""
	var corrupted_ok := false
	var record_value: Variant = fixture.get("record", null)
	if record_value is Dictionary:
		var record: Dictionary = (record_value as Dictionary).duplicate(true)
		var actions_value: Variant = record.get("actions", null)
		if actions_value is Array and (actions_value as Array).size() > 0 \
				and (actions_value as Array)[0] is Dictionary:
			var first_action: Dictionary = (actions_value as Array)[0]
			var canon_value: Variant = first_action.get("canonical", null)
			if canon_value is Dictionary:
				var canon: Dictionary = canon_value
				canon["speed"] = float(canon.get("speed", 2.0)) + 1.0
				corrupted_json = JSON.stringify(record)
				corrupted_ok = corrupted_json != "" and corrupted_json != json
	var hash_baru := _sha256_hex(corrupted_json) if corrupted_ok else ""
	var sig_atas_hash_baru := _sign(
		KEY_UJI, MATCH_ID_UJI, winner, hash_baru, config_version) \
		if corrupted_ok else ""
	var result := MatchRecorder.verify_replay_text(
		corrupted_json, MATCH_ID_UJI, KEY_UJI, sig_lama, winner) \
		if corrupted_ok else {"ok": true, "reason": "setup korup gagal"}
	var reason := str(result.get("reason", "")).to_lower()
	_check("3 verifier speed dikorupsi: satu speed diubah pada teks -> hash berubah, signature_expected atas hash baru berbeda dari signature lama, dan verify dengan signature lama ok=false",
		bool(fixture.get("ok", false)) and corrupted_ok
			and hash_baru != "" and hash_baru != hash_asal
			and sig_atas_hash_baru != "" and sig_atas_hash_baru != sig_lama
			and not bool(result.get("ok", true))
			and reason != ""
			and str(result.get("replay_hash", "")) == hash_baru
			and str(result.get("signature_expected", "")) == sig_atas_hash_baru,
		"hash_asal=%s hash_baru=%s sig_lama=%s sig_baru=%s result=%s"
			% [hash_asal, hash_baru, sig_lama, sig_atas_hash_baru, str(result)])


## 4. Rekaman v1 manual: replay() lama tetap memutarnya, tetapi
## verifier bukti wajib menolaknya dengan alasan versi.
func _test_v1_rejected(fixture: Dictionary) -> void:
	var v1_json := ""
	var setup_ok := bool(fixture.get("ok", false))
	var record_value: Variant = fixture.get("record", null)
	if record_value is Dictionary:
		var record: Dictionary = record_value
		var actions_value: Variant = record.get("actions", null)
		if actions_value is Array and (actions_value as Array).size() > 0 \
				and (actions_value as Array)[0] is Dictionary:
			var canon_value: Variant = \
				((actions_value as Array)[0] as Dictionary).get("canonical", null)
			if canon_value is Dictionary:
				var v1_record := {
					"format": "opencue-replay",
					"version": 1,
					"config_version": int(fixture.get("config_version", -1)),
					"initial_state": record.get("initial_state", {}),
					"shots": [(canon_value as Dictionary).duplicate(true)],
					"final_state": record.get("final_state", {}),
				}
				v1_json = JSON.stringify(v1_record, "", true, true)
			else:
				setup_ok = false
		else:
			setup_ok = false
	else:
		setup_ok = false
	var replay_v1 := MatchRecorder.replay(v1_json) \
		if v1_json != "" else {"ok": false, "reason": "setup v1 gagal"}
	var result := MatchRecorder.verify_replay_text(
		v1_json, MATCH_ID_UJI, KEY_UJI, "", 1) \
		if v1_json != "" else {"ok": true, "reason": "setup v1 gagal"}
	var reason := str(result.get("reason", "")).to_lower()
	_check("4 verifier menolak v1 untuk bukti: rekaman v1 manual yang masih ok di replay() -> verify ok=false alasan v1/version 2",
		setup_ok and v1_json != ""
			and bool(replay_v1.get("ok", false))
			and not bool(result.get("ok", true))
			and reason.contains("v1") and reason.contains("version 2")
			and int(result.get("config_version", -1)) \
				== int(fixture.get("config_version", -2))
			and int(result.get("shot_count", -1)) == 0,
		"replay_v1=%s result=%s" % [str(replay_v1.get("ok", false)), str(result)])


## 5. Rekaman belum game-over (1 break, winner=0): replay() sah,
## tetapi verifier bukti menolaknya apa pun expected_signature.
func _test_not_gameover(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var sig_winner0 := _sign(KEY_UJI, MATCH_ID_UJI, 1, manual_hash, config_version)
	var replay_mentah := MatchRecorder.replay(json) \
		if json != "" else {"ok": false}
	var result_tanpa_sig := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, "", 1)
	var result_dengan_sig := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, sig_winner0, 1)
	var reason_tanpa := str(result_tanpa_sig.get("reason", "")).to_lower()
	var reason_dengan := str(result_dengan_sig.get("reason", "")).to_lower()
	_check("5 verifier belum game over: rekaman 1 break (winner=0) yang sah untuk replay -> verify ok=false alasan belum game over, dengan dan tanpa signature backend yang benar",
		bool(fixture.get("ok", false)) and json != ""
			and int(fixture.get("winner", -1)) == 0
			and bool(replay_mentah.get("ok", false))
			and not bool(result_tanpa_sig.get("ok", true))
			and not bool(result_dengan_sig.get("ok", true))
			and reason_tanpa.contains("belum game over")
			and reason_dengan.contains("belum game over")
			and int(result_tanpa_sig.get("winner_id", -1)) == 0
			and int(result_tanpa_sig.get("shot_count", -1)) == 1
			and str(result_tanpa_sig.get("replay_hash", "")) == manual_hash
			and str(result_dengan_sig.get("signature_expected", "")) == sig_winner0,
		"replay_ok=%s tanpa=%s dengan=%s"
			% [str(bool(replay_mentah.get("ok", false))), str(result_tanpa_sig), str(result_dengan_sig)])


## 6. Winner backend: fixture game-over yang sama dengan kasus
## sukses lama (winner slot final_state = 1) diverifikasi dengan
## backend_winner_id=1042 dan expected_signature yang dihitung tes
## memakai 1042 (bukan 1) -> ok=true. Ini membuktikan verifier kini
## memakai domain winner backend (yang diverifikasi server backend)
## untuk tuple tanda tangan, bukan slot sesi.
func _test_backend_winner_success(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var slot_winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var sig_backend := _sign(
		KEY_UJI, MATCH_ID_UJI, BACKEND_WINNER_ID_UJI, manual_hash, config_version)
	var sig_slot := _sign(
		KEY_UJI, MATCH_ID_UJI, slot_winner, manual_hash, config_version)
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, sig_backend, BACKEND_WINNER_ID_UJI)
	_check("6 verifier winner backend: fixture yang sama (slot=1) dengan backend_winner_id=1042 dan signature berlabel 1042 -> ok=true, backend_winner_id=1042, slot_winner_id=1, signature_expected=signature backend",
		bool(fixture.get("ok", false)) and json != ""
			and slot_winner == 1
			and manual_hash != ""
			and sig_backend != "" and sig_backend != sig_slot
			and bool(result.get("ok", false))
			and int(result.get("backend_winner_id", -1)) == BACKEND_WINNER_ID_UJI
			and int(result.get("slot_winner_id", -1)) == 1
			and int(result.get("winner_id", -1)) == 1
			and str(result.get("signature_expected", "")) == sig_backend
			and str(result.get("replay_hash", "")) == manual_hash,
		"sig_backend=%s sig_slot=%s result=%s"
			% [sig_backend, sig_slot, str(result)])


## 7. Signature yang dihitung dengan winner slot (1) tetapi
## diverifikasi dengan backend_winner_id=1042 -> ok=false tanda
## tangan tidak cocok; signature_expected verifier tetap milik
## domain backend.
func _test_backend_winner_rejects_slot_signature(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var slot_winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var sig_backend := _sign(
		KEY_UJI, MATCH_ID_UJI, BACKEND_WINNER_ID_UJI, manual_hash, config_version)
	var sig_slot := _sign(
		KEY_UJI, MATCH_ID_UJI, slot_winner, manual_hash, config_version)
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, sig_slot, BACKEND_WINNER_ID_UJI)
	var reason := str(result.get("reason", "")).to_lower()
	_check("7 verifier winner backend menolak signature slot: signature berlabel slot 1 diverifikasi dengan backend_winner_id=1042 -> ok=false tanda tangan tidak cocok",
		bool(fixture.get("ok", false)) and json != ""
			and slot_winner == 1
			and sig_slot != "" and sig_backend != ""
			and sig_slot != sig_backend
			and not bool(result.get("ok", true))
			and reason.contains("tanda tangan")
			and reason.contains("tidak cocok")
			and str(result.get("signature_expected", "")) == sig_backend
			and str(result.get("replay_hash", "")) == manual_hash
			and int(result.get("winner_id", -1)) == 1,
		"sig_slot=%s sig_backend=%s result=%s"
			% [sig_slot, sig_backend, str(result)])


## 8. Tanpa backend_winner_id eksplisit -> verify DITOLAK (fallback
## diam-diam ke winner slot dihapus pada integrasi pemimpin tim
## sesuai audit arsitek; pemanggil bukti wajib meneruskan
## player_id backend dari assignment).
func _test_backend_winner_fallback_zero(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var slot_winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var manual_hash := _sha256_hex(json)
	var sig_slot := _sign(
		KEY_UJI, MATCH_ID_UJI, slot_winner, manual_hash, config_version)
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, sig_slot, 0)
	var reason := str(result.get("reason", "")).to_lower()
	_check("8 verifier tanpa backend_winner_id: ditolak eksplisit (fallback slot dihapus), alasan menyebut backend_winner_id wajib",
		bool(fixture.get("ok", false)) and json != ""
			and slot_winner == 1
			and manual_hash != "" and sig_slot != ""
			and not bool(result.get("ok", true))
			and reason.contains("backend_winner_id")
			and int(result.get("winner_id", -1)) == 1
			and str(result.get("replay_hash", "")) == manual_hash,
		"sig_slot=%s result=%s" % [sig_slot, str(result)])


## 12. Sidik jari round-trip JSON: physics_config yang diparsing dari
## teks rekaman lalu direkonstruksi harus menghasilkan sidik yang
## sama dengan manifest[1] (menutup celah representasi kedua yang
## dicatat audit arsitek untuk kasus default dalam satu build).
func _test_fingerprint_roundtrip_json(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var ok := false
	var detail := "json kosong"
	var parsed: Variant = JSON.parse_string(json)
	if parsed is Dictionary:
		var record: Dictionary = parsed
		var conv := MatchRecorder._physics_config_from_data(
			record.get("physics_config", null))
		if bool(conv[0]):
			var fp := MatchRecorder.config_fingerprint(conv[1])
			var manifest := str(MatchRecorder.CONFIG_MANIFEST.get(1, ""))
			ok = fp != "" and fp == manifest
			detail = "fp_prefix=%s manifest_prefix=%s" % [fp.left(12), manifest.left(12)]
		else:
			detail = "konversi gagal field=%s" % str(conv[2])
	_check("12 sidik jari round-trip JSON: config hasil parse teks rekaman == manifest[1]", ok, detail)


## 9. Manifest config cocok default: sidik jari PhysicsConfig
## default produksi harus sama dengan entri manifest yang
## dibaktikan untuk config_version 1, dan hasil sukses verifier
## harus memuat sidik jari yang sama itu. Kedua nilai dihitung di
## tes dari kode produksi (bukan hardcode hex di tes), sehingga
## mengubah default PhysicsConfig tanpa memperbarui manifest
## (atau sebaliknya) langsung menggagalkan kasus ini.
func _test_manifest_default_cocok(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var config_version := int(fixture.get("config_version", -1))
	var fingerprint_default := MatchRecorder.config_fingerprint(
		PhysicsConfig.new())
	var manifest_1 := str(MatchRecorder.CONFIG_MANIFEST.get(1, ""))
	var result := MatchRecorder.verify_replay_text(
		json, MATCH_ID_UJI, KEY_UJI, "", 1)
	_check("9 manifest config cocok default: config_fingerprint(PhysicsConfig.new()) == CONFIG_MANIFEST[1] dan rekaman default terverifikasi ok dengan config_fingerprint itu pada hasil sukses",
		bool(fixture.get("ok", false)) and json != ""
			and config_version == 1 and MatchSession.CONFIG_VERSION == 1
			and fingerprint_default != ""
			and fingerprint_default.length() == 64
			and manifest_1 != "" and manifest_1 == fingerprint_default
			and bool(result.get("ok", false))
			and str(result.get("config_fingerprint", "")) == fingerprint_default,
		"fingerprint_default=%s manifest_1=%s result=%s"
			% [fingerprint_default, manifest_1, str(result)])


## 10. Config dimanipulasi tetapi signature dihitung ulang dengan
## benar atas hash teks baru (tetap kunci uji): replay() sendiri
## tetap ok atas teks manipulan, sehingga penolakan verifier hanya
## dapat datang dari gerbang manifest -- bukan dari replay dan
## bukan dari tanda tangan (signature_expected hasil harus sama
## dengan signature benar yang diserahkan).
## Pilihan field: contoh rolling_friction 0.01 -> 0.02 dicoba pada
## fixture ini saat pengembangan dan mengubah final_state "balls"
## pada replay, sehingga ia tidak dapat membuktikan pemisahan
## gerbang itu. spin_decay 10 -> 20 adalah varian utama di sini:
## replay atas teksnya tetap ok persis (ditegaskan di bawah),
## sedangkan sidik jarinya berbeda dari manifest.
func _test_config_dimanipulasi_manifest(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var winner := int(fixture.get("winner", -1))
	var config_version := int(fixture.get("config_version", -1))
	var hash_asal := _sha256_hex(json)
	var fingerprint_default := MatchRecorder.config_fingerprint(
		PhysicsConfig.new())
	var manifest_1 := str(MatchRecorder.CONFIG_MANIFEST.get(1, ""))
	var manipulated_json := ""
	var spin_asal := -1.0
	var spin_baru := -1.0
	var record_value: Variant = fixture.get("record", null)
	if record_value is Dictionary:
		var record: Dictionary = (record_value as Dictionary).duplicate(true)
		var cfg_value: Variant = record.get("physics_config", null)
		if cfg_value is Dictionary:
			var cfg: Dictionary = (cfg_value as Dictionary).duplicate(true)
			spin_asal = float(cfg.get("spin_decay", -1.0))
			cfg["spin_decay"] = 20.0
			spin_baru = float(cfg.get("spin_decay", -1.0))
			record["physics_config"] = cfg
			manipulated_json = JSON.stringify(record, "", true, true)
	var hash_baru := _sha256_hex(manipulated_json) \
		if manipulated_json != "" else ""
	var sig_benar := ""
	if manipulated_json != "" and hash_baru != "":
		sig_benar = _sign(KEY_UJI, MATCH_ID_UJI, winner, hash_baru,
			config_version)
	var replay_result := MatchRecorder.replay(manipulated_json) \
		if manipulated_json != "" else {"ok": false, "reason": "setup manipulasi gagal"}
	var result := MatchRecorder.verify_replay_text(
		manipulated_json, MATCH_ID_UJI, KEY_UJI, sig_benar, winner) \
		if manipulated_json != "" else {"ok": true, "reason": "setup manipulasi gagal"}
	var reason := str(result.get("reason", "")).to_lower()
	var fingerprint_hasil := str(result.get("config_fingerprint", ""))
	_check("10 config dimanipulasi ditolak manifest: spin_decay diubah dan signature dihitung ulang dengan benar -> replay() sendiri ok, verify GAGAL alasan tidak cocok manifest (sidik jari beda) dengan config_fingerprint hasil yang berbeda dari manifest/default",
		bool(fixture.get("ok", false)) and json != ""
			and manipulated_json != "" and manipulated_json != json
			and spin_asal == 10.0 and spin_baru == 20.0
			and hash_asal != "" and hash_baru != ""
			and hash_baru != hash_asal
			and sig_benar != ""
			and manifest_1 == fingerprint_default and manifest_1 != ""
			and bool(replay_result.get("ok", false))
			and not bool(result.get("ok", true))
			and reason.contains("tidak cocok manifest")
			and reason.contains("sidik jari beda")
			and str(result.get("signature_expected", "")) == sig_benar
			and str(result.get("replay_hash", "")) == hash_baru
			and fingerprint_hasil != ""
			and fingerprint_hasil != manifest_1
			and fingerprint_hasil != fingerprint_default,
		"hash_asal=%s hash_baru=%s sig_benar=%s replay_ok=%s fingerprint_hasil=%s manifest=%s result=%s"
			% [hash_asal, hash_baru, sig_benar,
				str(bool(replay_result.get("ok", false))),
				fingerprint_hasil, manifest_1, str(result)])


## 11. config_version diubah ke 99 dengan signature yang dihitung
## ulang untuk tuple 99 yang sama: penolakan harus datang dari
## gerbang config_version yang sudah ada (sebelum gerbang
## manifest), tanpa crash, dan config_fingerprint hasil tetap
## kosong karena tahap manifest belum tercapai.
func _test_config_version_99(fixture: Dictionary) -> void:
	var json := str(fixture.get("json", ""))
	var winner := int(fixture.get("winner", -1))
	var json99 := ""
	var record_value: Variant = fixture.get("record", null)
	if record_value is Dictionary:
		var record: Dictionary = (record_value as Dictionary).duplicate(true)
		record["config_version"] = 99
		json99 = JSON.stringify(record, "", true, true)
	var hash_baru := _sha256_hex(json99) if json99 != "" else ""
	var sig99 := ""
	if json99 != "" and hash_baru != "":
		sig99 = _sign(KEY_UJI, MATCH_ID_UJI, winner, hash_baru, 99)
	var result := MatchRecorder.verify_replay_text(
		json99, MATCH_ID_UJI, KEY_UJI, sig99, winner) \
		if json99 != "" else {"ok": true, "reason": "setup config_version 99 gagal"}
	var reason := str(result.get("reason", "")).to_lower()
	_check("11 config_version 99: config_version diubah ke 99 dengan signature dihitung ulang untuk tuple itu -> verify GAGAL di gerbang config_version (bukan crash), config_fingerprint hasil kosong",
		bool(fixture.get("ok", false)) and json != ""
			and json99 != "" and json99 != json
			and hash_baru != "" and sig99 != ""
			and not bool(result.get("ok", true))
			and reason.contains("config_version")
			and reason.contains("tidak cocok")
			and int(result.get("config_version", -1)) == 99
			and str(result.get("config_fingerprint", "<tidak ada>")) == "",
		"hash_baru=%s sig99=%s result=%s" % [hash_baru, sig99, str(result)])
