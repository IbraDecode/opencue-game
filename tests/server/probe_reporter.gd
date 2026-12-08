extends Node
## Probe REPORTER hasil server ke backend (jalur internal).
##
## Yang diuji probe ini: BackendReporter (game/server/backend_reporter.gd)
## + endpoint internal backend POST /internal/matches/{id}/result.
## Probe TIDAK menguji giliran server_main.gd: wiring server_main
## (env -> reporter -> laporan saat game over sesi) terverifikasi
## lewat loopback + kajian kode pemimpin, bukan lewat probe ini.
##
## Alur: buat MatchSession + MatchRecorder lokal, reset sesi, begin
## recorder, submit satu break sah lewat recorder, serialisasi
## to_json -> replay_hash via BackendReporter.sha256_hex, lalu
## BackendReporter.sign_result(match_id, winner_id, hash,
## MatchSession.CONFIG_VERSION, token) + report_result_async(
## match_id, winner_id, hash, signature, config_version,
## replay_json) dan await sinyalnya. Backend kini menyimpan
## replay_json itu; probe hanya mencetak panjangnya (replay_len),
## tidak pernah isi rekaman maupun token.
##
## Backend kini adalah gerbang dua fase: respons report yang sukses
## hanya merekam hasil (ok == true, data.status ==
## "pending_verification", data.replay_hash == hash probe; Elo
## backend belum diterapkan). Probe lalu menjalankan verifikasi
## lokal MatchRecorder.verify_replay_text atas replay_json
## lokalnya (backend_winner_id = env OPENCUE_WINNER_ID,
## expected_signature = signature yang sama dengan laporan) dan
## mengatestasikan verdict-nya lewat
## attest_verification_async(match_id, verdict="verified"/"rejected",
## "probe-reporter-1"). Replay probe hanya satu break yang BELUM
## game over (winner sesi 0), jadi verifikasi lokal probe memakai
## allow_in_progress=true — yang terbukti adalah rantai
## reporter -> rekam -> verifikasi -> atestasi, bukan hasil
## pertandingan sungguhan (karakter probe lama tetap).
## Sukses akhir mensyaratkan atestasi ok DAN data respons atestasi
## berstatus "finished" atau verification_status "verified"
## (bentuk Match backend: status dan verification_status adalah
## field level atas). Bila verifikasi lokal gagal, probe
## mengatestasikan "rejected" lalu gagal dengan alasan itu.
## Sukses mencetak "PROBE_REPORTER_OK match_id=.. hash_prefix=..
## replay_len=.. verdict=.. attest_status=.." (hash hanya 12
## karakter pertama; token tidak pernah dicetak) lalu quit(0);
## kegagalan apa pun quit(1) dengan alasan.
##
## Env wajib:
##   OPENCUE_BACKEND_MATCH_ID  match backend yang akan diselesaikan
##   OPENCUE_WINNER_ID         winner_id peserta match tersebut
## Env opsional:
##   OPENCUE_BACKEND_URL       default http://127.0.0.1:8080
##   GODOT_SERVER_TOKEN        token X-Server-Token; bila kosong
##                             request tetap dikirim tanpa header
##                             dan backend membalas 503/401 sesuai
##                             konfigurasi backendnya (probe gagal
##                             dengan alasan tersebut, sesuai desain).
##
## Timeout mandiri memakai frame counter di _process seperti probe
## server lain (tests/server/probe_client.gd, probe_backend_client.gd):
## >3600 frame tanpa selesai berarti tahap menunggu tidak pernah tiba.
## Engine.max_fps dipasang 60 di _ready agar counter frame itu setara
## kasar 60 detik apa pun laju iterasi headless.

var _stage: String = "mulai"
var _frames: int = 0
var _finished: bool = false
var _reporter: BackendReporter


func _ready() -> void:
	Engine.max_fps = 60
	_run()


func _process(_delta: float) -> void:
	if _finished:
		return
	_frames += 1
	# Timeout mandiri: >3600 frame proses (~60 detik pada 60 fps)
	# tanpa penyelesaian berarti tahap yang sedang ditunggu tidak
	# pernah tiba (mis. backend tidak membalas sama sekali).
	if _frames > 3600:
		print("PROBE_REPORTER_TIMEOUT tahap=%s frame=%d" % [_stage, _frames])
		_fail("timeout mandiri: 3600 frame terlampaui pada tahap '%s'" % _stage)


func _run() -> void:
	var base_url := OS.get_environment("OPENCUE_BACKEND_URL").strip_edges()
	if base_url == "":
		base_url = "http://127.0.0.1:8080"
	var token := OS.get_environment("GODOT_SERVER_TOKEN").strip_edges()
	print("PROBE_REPORTER_MULAI base_url=%s token_ada=%s" % [base_url, str(token != "")])

	_stage = "baca_env_match_dan_winner"
	var match_raw := OS.get_environment("OPENCUE_BACKEND_MATCH_ID").strip_edges()
	if match_raw == "" or not match_raw.is_valid_int():
		_fail("env OPENCUE_BACKEND_MATCH_ID wajib bilangan bulat sah, diterima '%s'" % match_raw)
		return
	var match_id := int(match_raw)
	if match_id <= 0:
		_fail("env OPENCUE_BACKEND_MATCH_ID harus > 0, diterima %d" % match_id)
		return
	var winner_raw := OS.get_environment("OPENCUE_WINNER_ID").strip_edges()
	if winner_raw == "" or not winner_raw.is_valid_int():
		_fail("env OPENCUE_WINNER_ID wajib bilangan bulat sah, diterima '%s'" % winner_raw)
		return
	var winner_id := int(winner_raw)
	print("PROBE_REPORTER_ENV match_id=%d winner_id=%d" % [match_id, winner_id])

	_stage = "buat_replay_lokal_dan_hash"
	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)
	var shot_result: Dictionary = recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	if not bool(shot_result.get("ok", false)):
		_fail("break lokal lewat recorder ditolak sesi: %s" % str(shot_result.get("error", "penolakan tanpa pesan")))
		return
	var replay_json := recorder.to_json()
	if replay_json.strip_edges() == "":
		_fail("recorder.to_json() menghasilkan String kosong setelah satu break sah")
		return
	var replay_hash := BackendReporter.sha256_hex(replay_json)
	if replay_hash.length() != 64:
		_fail("sha256_hex harus menghasilkan 64 karakter, dihasilkan %d karakter" % replay_hash.length())
		return
	print("PROBE_REPORTER_REPLAY_OK replay_len=%d hash_prefix=%s" % [replay_json.length(), replay_hash.left(12)])

	var signature := BackendReporter.sign_result(
		match_id, winner_id, replay_hash, MatchSession.CONFIG_VERSION, token)
	if signature.length() != 64:
		_fail("sign_result harus menghasilkan 64 karakter, dihasilkan %d (token kosong?)" % signature.length())
		return

	_stage = "report_result_async"
	_reporter = BackendReporter.new()
	_reporter.configure(base_url, token)
	add_child(_reporter)
	_reporter.report_result_async(match_id, winner_id, replay_hash, signature,
		MatchSession.CONFIG_VERSION, replay_json)
	var res: Dictionary = await _reporter.report_completed
	if _finished:
		return

	_stage = "validasi_respons_backend"
	var data := _data_dict(res)
	if not bool(res.get("ok", false)):
		_fail("report_result_async gagal: status=%s error=%s result_source=%s kunci_data=%s"
			% [str(res.get("status", "?")), str(res.get("error", "")),
				str(data.get("result_source", "<tidak_ada>")), str(data.keys())])
		return
	# Gerbang dua fase: report sukses kini hanya MEREKAM hasil di
	# backend (status pending_verification, Elo belum diterapkan);
	# penyelesaian terjadi lewat atestasi verify di bawah.
	var response_status := str(data.get("status", ""))
	if response_status != "pending_verification":
		_fail("data.status harus 'pending_verification' sesudah report, diterima '%s' (kunci_data=%s)"
			% [response_status, str(data.keys())])
		return
	var response_hash_raw: Variant = data.get("replay_hash", null)
	var response_hash := str(response_hash_raw) if response_hash_raw != null else ""
	if response_hash != replay_hash:
		_fail("data.replay_hash tidak sama dengan hash probe: respons_prefix=%s kunci_data=%s"
			% [response_hash.left(12) if response_hash != "" else "<kosong>", str(data.keys())])
		return

	# Backend kini menyimpan replay_json; bila respons menyertakannya,
	# hanya panjangnya yang dicetak (isinya tidak pernah dicetak).
	var stored_replay: Variant = data.get("replay_json", null)
	if stored_replay is String:
		print("PROBE_REPORTER_STORED_REPLAY replay_len=%d" % str(stored_replay).length())

	_stage = "verify_replay_lokal"
	# Replay probe adalah satu break yang belum game over (winner
	# sesi 0), jadi allow_in_progress=true: yang diverifikasi di
	# sini adalah putar ulang + signature + manifest atas replay
	# lokal itu sendiri sebagai bukti rantai, bukan klaim hasil
	# pertandingan sungguhan. backend_winner_id adalah winner_id
	# env probe (domain player_id backend, sama dengan laporan).
	var verif: Dictionary = MatchRecorder.verify_replay_text(
		replay_json, match_id, token, signature, winner_id, true)
	var verif_ok := bool(verif.get("ok", false))
	var verdict := "verified" if verif_ok else "rejected"
	print("PROBE_REPORTER_VERIFY_LOCAL verdict=%s ok=%s shot_count=%d alasan=%s"
		% [verdict, str(verif_ok), int(verif.get("shot_count", 0)),
			str(verif.get("reason", ""))])

	_stage = "attest_verification_async"
	_reporter.attest_verification_async(match_id, verdict, "probe-reporter-1")
	var attest_res: Dictionary = await _reporter.attestation_completed
	if _finished:
		return

	_stage = "validasi_respons_atestasi"
	var attest_data := _data_dict(attest_res)
	if not verif_ok:
		_fail("verify lokal gagal: %s (atestasi '%s' terkirim: ok=%s status=%s error=%s)"
			% [str(verif.get("reason", "penolakan tanpa pesan")), verdict,
				str(bool(attest_res.get("ok", false))),
				str(attest_res.get("status", "?")),
				str(attest_res.get("error", ""))])
		return
	if not bool(attest_res.get("ok", false)):
		_fail("attest_verification_async gagal: status=%s error=%s kunci_data=%s"
			% [str(attest_res.get("status", "?")),
				str(attest_res.get("error", "")), str(attest_data.keys())])
		return
	var attest_status := str(attest_data.get("status", ""))
	var attest_verif_status := str(attest_data.get("verification_status", ""))
	if attest_status != "finished" and attest_verif_status != "verified":
		_fail("data respons atestasi harus berstatus 'finished' atau verification_status 'verified', diterima status='%s' verification_status='%s' (kunci_data=%s)"
			% [attest_status, attest_verif_status, str(attest_data.keys())])
		return

	_stage = "selesai"
	_succeed("PROBE_REPORTER_OK match_id=%d hash_prefix=%s replay_len=%d verdict=%s attest_status=%s verification_status=%s"
		% [match_id, replay_hash.left(12), replay_json.length(), verdict,
			attest_status, attest_verif_status])

## Ambil `data` dari hasil reporter; {} bila bentuknya tak terduga.
func _data_dict(res: Dictionary) -> Dictionary:
	var data: Variant = res.get("data", {})
	if data is Dictionary:
		return data
	return {}


func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	print("PROBE_REPORTER_GAGAL tahap=%s alasan=%s" % [_stage, reason])
	get_tree().quit(1)


func _succeed(message: String) -> void:
	if _finished:
		return
	_finished = true
	print(message)
	get_tree().quit(0)
