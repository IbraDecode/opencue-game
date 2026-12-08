extends Node
## Dedicated server loopback Phase 5 (satu pertandingan, dua pemain).
##
## Server authoritative menurut ADR 0002: client hanya mengirim
## parameter tembakan/penempatan; server memvalidasi (terdaftar di
## lobby, pertandingan sudah dimulai, giliran yang benar, dan
## syarat sesi) lalu mensimulasikan lewat MatchSession. Jalur
## tembakan kompetitif di sesi adalah submit_shot() kanonik
## (advance_steps bilangan bulat); server tidak pernah memakai
## step_frame()/akumulator delta frame. Parameter di luar batas
## DITOLAK oleh sesi (bukan di-clamp) dan penolakannya dilaporkan
## lewat error_notice() ke pengirim saja.
##
## Protokol RPC final (dikunci bersama sisi klien):
##   C->S reliable: client_hello(token = ""),
##     submit_shot_rpc(dir_x, dir_y, speed, off_x, off_y),
##     place_cue_rpc(x, y)
##   S->C reliable: slot_assigned(player, token)
##     # player 0 = lobby penuh/ditolak (token "" saat itu); token
##     # adalah token reconnect slot yang harus disimpan klien
##     match_started(snapshot_json),
##     match_state(state_json)  # reclaim token: state sesi terkini
##     shot_result(snapshot_json, result_json, shooter),
##     # result_json = hasil rules + config_version + canonical_shot
##     #   + shot_index + replay_json (JSON recorder terkini)
##     place_result(ok, error, snapshot_json), opponent_left(),
##     error_notice(message)  # tambahan: semua penolakan pra-sesi
## Snapshot JSON adalah JSON.stringify(session.snapshot_balls_data());
## state_json adalah JSON.stringify(session.snapshot_state_data()).
##
## Keterbatasan yang disengaja: satu MatchSession global untuk satu
## pertandingan saja (tanpa antrean/matchmaking/pemisahan banyak
## ruangan). Reconnect yang ada adalah prototype token: saat peer
## ber-slot putus di tengah pertandingan, sesi di-reset seperti
## perilaku lama, slotnya dicadangkan (reserve_disconnect), dan
## token hanya dipakai untuk mengklaim ulang slot itu lalu menerima
## snapshot_state_data() sesi terkini lewat match_state — state
## pertandingan sebelum putus TIDAK dipulihkan. Recorder replay
## hanya hidup di memori proses server sprint ini (server tidak
## menulisnya ke berkas); replay_json pada shot_result adalah
## snapshot rekaman terkini dari memori itu. Penolakan peer
## berlebih memakai disconnect_peer segera setelah
## slot_assigned(0, "") dikirim, sehingga pesan itu best-effort
## (bisa tidak sempat terkirim sebelum peer diputus). Backend Go
## tidak terlibat di sini dan tidak boleh mensimulasikan bola;
## simulasi hanya di proses server ini. Reporter hasil ke backend
## (game/server/backend_reporter.gd) hanya mengirim winner_id sesi
## ditambah hash recorder ke endpoint internal backend saat game
## over (bila OPENCUE_BACKEND_MATCH_ID disetel); ia tidak
## mensimulasikan bola dan backend tidak mensimulasikan di sini.

var lobby: Lobby
var session: MatchSession
var _recorder: MatchRecorder

var _started: bool = false
var _port: int = 7000

## Pelaporan hasil ke backend lewat BackendReporter: match_id
## backend terikat dari env OPENCUE_BACKEND_MATCH_ID (0 = tidak
## disetel, laporan dilewati dengan satu log skip per
## pertandingan). Ini binding prototype loopback, bukan
## pengikatan sesi server <-> akun backend sungguhan. Hash dan
## match_id laporan yang sedang berjalan disimpan hanya untuk
## log handler (hash hanya dicetak 12 karakter pertamanya).
var _backend_reporter: BackendReporter
var _backend_match_id: int = 0
var _backend_report_skip_logged: bool = false
var _pending_report_match_id: int = 0
var _pending_report_hash: String = ""

## Token cadangan lama per peer yang baru terhubung pada slot yang
## sebelumnya dicadangkan. join() lobby menghapus reservasi slot itu
## saat slot diambil peer baru, sedangkan client_hello(token lama)
## dari peer yang sama tiba SETELAH peer_connected; kandidat token
## lama sebelum join disimpan di sini agar client_hello tetap dapat
## memverifikasinya. Dihapus saat reclaim berhasil atau peer putus.
var _pending_reclaim_token_by_peer: Dictionary = {}


func _ready() -> void:
	lobby = Lobby.new()
	session = MatchSession.new()
	_backend_match_id = _read_backend_match_id()
	_backend_reporter = BackendReporter.new()
	add_child(_backend_reporter)
	_backend_reporter.configure(_read_backend_url(), OS.get_environment("GODOT_SERVER_TOKEN").strip_edges())
	_backend_reporter.report_completed.connect(_on_backend_report_completed)
	_port = _read_port()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(_port, 8)
	if err != OK:
		push_error("Gagal membuat server ENet di port %d (error %d)." % [_port, err])
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("SERVER_READY port=%d" % _port)


## Port dari env OPENCUE_PORT; default 7000. Nilai yang bukan
## bilangan bulat sah atau di luar 1..65535 jatuh ke default
## (hanya untuk port listen server, bukan parameter tembakan).
func _read_port() -> int:
	var raw := OS.get_environment("OPENCUE_PORT").strip_edges()
	if raw == "":
		return 7000
	if raw.is_valid_int():
		var parsed := int(raw)
		if parsed > 0 and parsed <= 65535:
			return parsed
	return 7000


## Base URL backend dari env OPENCUE_BACKEND_URL; default
## http://127.0.0.1:8080 bila kosong. Garis miring penutup
## dibuang oleh BackendReporter.configure().
func _read_backend_url() -> String:
	var raw := OS.get_environment("OPENCUE_BACKEND_URL").strip_edges()
	if raw == "":
		return "http://127.0.0.1:8080"
	return raw


## Match_id backend dari env OPENCUE_BACKEND_MATCH_ID (int);
## kosong/tidak sah menjadi 0 (tidak disetel). Binding ini
## prototype loopback: satu match_id env untuk proses server
## ini, bukan pengikatan per sesi/akun.
func _read_backend_match_id() -> int:
	var raw := OS.get_environment("OPENCUE_BACKEND_MATCH_ID").strip_edges()
	if raw == "" or not raw.is_valid_int():
		return 0
	return int(raw)

func _snapshot_json() -> String:
	if session == null:
		return "[]"
	return JSON.stringify(session.snapshot_balls_data())


## Buat recorder baru untuk pertandingan yang baru di-reset:
## _begin_recorder() wajib dipanggil SETELAH session.reset_match()
## (match baru) agar initial_state recorder adalah state awal
## pertandingan itu. Recorder lama dibuang di sini dan di-reset
## lewat _recorder = null saat opponent_left, sehingga rekaman
## tidak pernah bocor antar-pertandingan.
func _begin_recorder() -> void:
	_recorder = MatchRecorder.new()
	_recorder.begin(session)


## Peer terhubung: daftarkan ke slot bebas terendah, terbitkan
## token reconnect kandidat baru untuk slot itu, dan kirim bersama
## slot_assigned. Reservasi token slot yang diambil join()
## dihapus di lobby (pendatang menggantikan pemilik lama); token
## cadangannya sebelum join disimpan per peer di
## _pending_reclaim_token_by_peer agar client_hello(token lama)
## peer ini tetap dapat diverifikasi setelah peer_connected.
func _on_peer_connected(peer_id: int) -> void:
	var reserved_before: Dictionary = {}
	if lobby != null:
		reserved_before = lobby.reserved_token_by_slot.duplicate()
	var slot := lobby.join(peer_id)
	if slot == 0:
		rpc_id(peer_id, "slot_assigned", 0, "")
		# Keterbatasan: disconnect segera setelah rpc di atas,
		# jadi slot_assigned(0, "") bersifat best-effort.
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)
		return
	if reserved_before.has(slot):
		var stale_token := str(reserved_before[slot])
		if stale_token != "":
			_pending_reclaim_token_by_peer[peer_id] = stale_token
	var token := lobby.issue_token(peer_id)
	rpc_id(peer_id, "slot_assigned", slot, token)
	if lobby.both_connected() and not _started:
		session.reset_match()
		_begin_recorder()
		_backend_report_skip_logged = false
		_started = true
		rpc("match_started", _snapshot_json())


func _on_peer_disconnected(peer_id: int) -> void:
	var slot_before := lobby.player_of(peer_id)
	_pending_reclaim_token_by_peer.erase(peer_id)
	if slot_before != 0 and _started:
		# Putus di tengah pertandingan terhubung: slot + token peer
		# dicadangkan (bukan dilepas) agar dapat diklaim ulang
		# lewat client_hello(token) oleh pemilik token lama.
		lobby.reserve_disconnect(peer_id)
	else:
		lobby.leave(peer_id)
	# Peer yang ditolak lobby (tanpa slot) tidak mengganggu
	# pertandingan yang sedang berjalan saat ia diputus.
	if slot_before == 0 or not _started:
		return
	_started = false
	rpc("opponent_left")
	session.reset_match()
	# Recorder pertandingan lama dibuang di sini; recorder baru
	# dibuat lewat _begin_recorder() pada match_started berikutnya
	# (setelah reset_match di sana), bukan dipakai ulang.
	_recorder = null
	_backend_report_skip_logged = false
	# Slot pemain yang tersisa (dan slot yang dicadangkan)
	# dipertahankan; pertandingan baru dimulai lagi (reset +
	# match_started) begitu lawan/pemilik token lama join dan
	# lobby penuh kembali.


## --- RPC C->S (client memanggil server) ---

@rpc("any_peer", "reliable")
func client_hello(token: String = "") -> void:
	# Slot sudah ditentukan saat peer_connected. Bila klien
	# menyerahkan token non-empty yang cocok dengan token cadangan
	# slot pengirim (reservasi lobby masih ada, atau kandidat token
	# lama yang disimpan server saat peer_connected mengambil slot
	# cadangan itu), reservasi dibersihkan dan pengirim menerima
	# match_state berisi snapshot_state_data() sesi terkini.
	# Selain itu hello adalah no-op.
	var sender_id := multiplayer.get_remote_sender_id()
	if token == "" or lobby == null or session == null:
		return
	var slot := lobby.player_of(sender_id)
	if slot == 0:
		return
	var pending_token := str(_pending_reclaim_token_by_peer.get(sender_id, ""))
	if lobby.matches_reserved_token(slot, token) \
			or (pending_token != "" and token == pending_token):
		lobby.clear_reserved(slot)
		_pending_reclaim_token_by_peer.erase(sender_id)
		rpc_id(sender_id, "match_state",
			JSON.stringify(session.snapshot_state_data()))


@rpc("any_peer", "reliable")
func submit_shot_rpc(dir_x: float, dir_y: float, speed: float,
		off_x: float, off_y: float) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	var check := _check_can_act(sender_id)
	if not bool(check["ok"]):
		rpc_id(sender_id, "error_notice", str(check["error"]))
		return
	var shooter_slot := int(check["slot"])
	var shot_params := {
		"direction": Vector2(dir_x, dir_y),
		"speed": speed,
		"strike_offset": Vector2(off_x, off_y),
	}
	# Fail-closed (audit arsitek): tembakan tidak boleh berjalan tanpa
	# recorder, karena aksi yang tak terekam membuat replay_json
	# berikutnya tidak akan pernah terreproduksi.
	if _recorder == null:
		rpc_id(sender_id, "error_notice",
			"Recorder server tidak aktif; tembakan ditolak (fail-closed).")
		return
	var result: Dictionary = _recorder.submit_and_record(shot_params)
	if bool(result.get("ok", false)):
		# Kontrak klien: result_json adalah hasil rules (bukan amplop
		# sesi) ditambah config_version sesi untuk record replay dan
		# canonical_shot dari amplop sesi (parameter terkuantisasi
		# yang benar-benar dipukul).
		var rules_result: Variant = result.get("result", result)
		var payload: Dictionary = {}
		if rules_result is Dictionary:
			payload = (rules_result as Dictionary).duplicate()
		payload["config_version"] = MatchSession.CONFIG_VERSION
		payload["canonical_shot"] = result.get("canonical_shot")
		payload["shot_index"] = int(session.snapshot_state_data().get("shot_index", 0))
		# Replay penuh dikirim tiap tembakan pada prototype loopback
		# (ukuran kecil); broadcast untuk penonton-latency adalah
		# pekerjaan lanjutan. Satu string ditangkap sinkron di sini dan
		# dipakai sekaligus untuk broadcast dan hash pelaporan, agar
		# keduanya tidak pernah menjadi dua representasi berbeda.
		var replay_json := _recorder.to_json()
		payload["replay_json"] = replay_json
		rpc("shot_result", _snapshot_json(), JSON.stringify(payload),
			shooter_slot)
		_maybe_report_result(result, replay_json)
	else:
		rpc_id(sender_id, "error_notice",
			str(result.get("error", "Tembakan ditolak.")))


## Laporkan hasil ke backend TEPAT saat tembakan sukses ini
## mengakhiri pertandingan menurut amplop sesi: result.result
## adalah hasil rules (complete_shot menaruh game_over di sana)
## dan winner diambil dari session.winner_id(). Bila
## _backend_match_id tidak disetel (0), lewati dengan satu log
## skip per pertandingan. Bila recorder tidak aktif saat game
## over, lewati pelaporan dengan log (jalur tembakan sendiri
## sudah fail-closed tanpa recorder, jadi ini hanya pengaman).
## Hash dihitung dari _recorder.to_json() terkini via
## BackendReporter.sha256_hex(); reporter mengirimnya asinkron
## dan handler _on_backend_report_completed yang mencatatnya.
## ID pemain backend untuk slot sesi dari env
## OPENCUE_BACKEND_PLAYER1_ID / OPENCUE_BACKEND_PLAYER2_ID (0 = belum
## dipetakan). Winner sesi adalah nomor slot; backend menuntut
## player_id — mengirim slot mentah akan ditolak atau, lebih buruk,
## membalikkan pemenang bila ID kebetulan sama (audit arsitek).
func _read_backend_player_id(slot: int) -> int:
	var raw := OS.get_environment(
		"OPENCUE_BACKEND_PLAYER%d_ID" % slot).strip_edges()
	if raw.is_valid_int():
		return raw.to_int()
	return 0


func _maybe_report_result(result: Dictionary, replay_json: String = "") -> void:
	var inner_variant: Variant = result.get("result", {})
	var game_over := false
	if inner_variant is Dictionary:
		game_over = bool((inner_variant as Dictionary).get("game_over", false))
	if not game_over:
		return
	if _backend_match_id <= 0:
		if not _backend_report_skip_logged:
			_backend_report_skip_logged = true
			print("SERVER_REPORT_SKIP backend_match_id tidak disetel")
		return
	if _recorder == null:
		print("SERVER_REPORT_GAGAL match_id=%d error=recorder_tidak_aktif_saat_game_over" % _backend_match_id)
		return
	if _backend_reporter == null or session == null:
		print("SERVER_REPORT_GAGAL match_id=%d error=reporter_atau_sesi_tidak_aktif" % _backend_match_id)
		return
	var winner_slot := session.winner_id()
	if winner_slot != 1 and winner_slot != 2:
		print("SERVER_REPORT_GAGAL match_id=%d error=winner_sesi_tidak_sah slot=%d" % [_backend_match_id, winner_slot])
		return
	var backend_winner := _read_backend_player_id(winner_slot)
	if backend_winner <= 0:
		if not _backend_report_skip_logged:
			_backend_report_skip_logged = true
			print("SERVER_REPORT_SKIP pemetaan player backend untuk slot %d belum disetel (OPENCUE_BACKEND_PLAYER%d_ID)" % [winner_slot, winner_slot])
		return
	if replay_json == "":
		print("SERVER_REPORT_GAGAL match_id=%d error=replay_json_kosong" % _backend_match_id)
		return
	var replay_hash := BackendReporter.sha256_hex(replay_json)
	if replay_hash == "":
		print("SERVER_REPORT_GAGAL match_id=%d error=hash_replay_gagal_dihitung" % _backend_match_id)
		return
	_pending_report_match_id = _backend_match_id
	_pending_report_hash = replay_hash
	_backend_reporter.report_result_async(_backend_match_id, backend_winner, replay_hash)


## Catat hasil satu laporan backend. Hanya log: SERVER_REPORT_OK
## atau SERVER_REPORT_GAGAL dengan match_id, status, dan
## hash_prefix 12 karakter pertama. Token server dan replay_hash
## penuh TIDAK pernah dicetak di sini.
func _on_backend_report_completed(result: Dictionary) -> void:
	var match_id := _pending_report_match_id
	if match_id <= 0:
		match_id = _backend_match_id
	var hash_source := _pending_report_hash
	if hash_source == "":
		var data_variant: Variant = result.get("data", {})
		if data_variant is Dictionary:
			var rh: Variant = (data_variant as Dictionary).get("replay_hash", "")
			if rh != null:
				hash_source = str(rh)
	var hash_prefix := hash_source.left(12) if hash_source != "" else "-"
	if bool(result.get("ok", false)):
		print("SERVER_REPORT_OK match_id=%d status=%d hash_prefix=%s" % [match_id, int(result.get("status", 0)), hash_prefix])
	else:
		print("SERVER_REPORT_GAGAL match_id=%d status=%d error=%s hash_prefix=%s" % [match_id, int(result.get("status", 0)), str(result.get("error", "")), hash_prefix])
	_pending_report_match_id = 0
	_pending_report_hash = ""


@rpc("any_peer", "reliable")
func place_cue_rpc(x: float, y: float) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	var check := _check_can_act(sender_id)
	if not bool(check["ok"]):
		rpc_id(sender_id, "error_notice", str(check["error"]))
		return
	if not session.has_ball_in_hand_pending():
		rpc_id(sender_id, "error_notice",
			"Bola di tangan tidak tersedia saat ini.")
		return
	# Fail-closed: penempatan tanpa recorder membuat replay tidak
	# lengkap; tolak secara eksplisit (audit arsitek).
	if _recorder == null or not _recorder.has_method("place_and_record"):
		rpc_id(sender_id, "error_notice",
			"Recorder server tidak aktif; penempatan ditolak (fail-closed).")
		return
	var result: Dictionary = _recorder.place_and_record(Vector2(x, y))
	var ok := bool(result.get("ok", false))
	var error_message := ""
	if not ok:
		error_message = str(result.get("error",
			"Penempatan bola cue ditolak."))
	rpc("place_result", ok, error_message, _snapshot_json())


## Validasi pra-sesi yang sama untuk tembakan dan penempatan:
## pengirim terdaftar di lobby, sesi ada, pertandingan sudah
## dimulai, dan slot pengirim adalah pemain yang sedang giliran.
## Mengembalikan {"ok": bool, "slot": int, "error": String}.
func _check_can_act(sender_id: int) -> Dictionary:
	if session == null or lobby == null:
		return {"ok": false, "slot": 0,
			"error": "Sesi pertandingan belum tersedia."}
	var slot := lobby.player_of(sender_id)
	if slot == 0:
		return {"ok": false, "slot": 0,
			"error": "Kamu belum terdaftar dalam pertandingan ini."}
	if not _started:
		return {"ok": false, "slot": slot,
			"error": "Pertandingan belum dimulai; menunggu lawan."}
	if slot != session.current_player_id():
		return {"ok": false, "slot": slot, "error": "Bukan giliranmu."}
	return {"ok": true, "slot": slot, "error": ""}


## --- RPC S->C (stub protokol; badan di server tidak dijalankan
## lokal karena mode call_remote bawaan anotasi ini, dan klien
## dilarang memanggilnya karena mode "authority") ---

@rpc("authority", "reliable")
func slot_assigned(player: int, token: String) -> void:
	pass


@rpc("authority", "reliable")
func match_started(snapshot_json: String) -> void:
	pass


@rpc("authority", "reliable")
func match_state(state_json: String) -> void:
	pass


@rpc("authority", "reliable")
func shot_result(snapshot_json: String, result_json: String,
		shooter: int) -> void:
	pass


@rpc("authority", "reliable")
func place_result(ok: bool, error: String, snapshot_json: String) -> void:
	pass


@rpc("authority", "reliable")
func opponent_left() -> void:
	pass


@rpc("authority", "reliable")
func error_notice(message: String) -> void:
	pass
