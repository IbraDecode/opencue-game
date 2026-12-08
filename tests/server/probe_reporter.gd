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
## Sukses mensyaratkan: ok == true, data.result_source ==
## "dedicated_server", dan data.replay_hash == hash yang dihitung
## probe. Sukses mencetak "PROBE_REPORTER_OK match_id=.. hash_prefix=..
## replay_len=.." (hash hanya 12 karakter pertama; token tidak pernah
## dicetak) lalu quit(0); kegagalan apa pun quit(1) dengan alasan.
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
	var result_source := str(data.get("result_source", ""))
	if result_source != "dedicated_server":
		_fail("data.result_source harus 'dedicated_server', diterima '%s' (kunci_data=%s)"
			% [result_source, str(data.keys())])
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

	_stage = "selesai"
	_succeed("PROBE_REPORTER_OK match_id=%d hash_prefix=%s replay_len=%d"
		% [match_id, replay_hash.left(12), replay_json.length()])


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
