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
##     # mode assignment: token gabung backend (SHA-256-nya harus
##     # cocok token_hash slot assignment); mode lama: token
##     # reconnect lobby. Lihat client_hello().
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
## hidup di memori selama pertandingan; replay_json pada shot_result
## adalah snapshot rekaman terkini dari memori itu, dan SETIAP
## tembakan sukses server menulis salinan persistennya ke
## OPENCUE_REPLAY_DIR (beserta berkas .sig) sesudah broadcast
## shot_result, agar server yang mati di tengah menyisakan rekaman
## tembakan terakhir yang dapat diverifikasi. Penolakan peer
## berlebih memakai disconnect_peer segera setelah
## slot_assigned(0, "") dikirim, sehingga pesan itu best-effort
## (bisa tidak sempat terkirim sebelum peer diputus). Backend Go
## tidak terlibat di sini dan tidak boleh mensimulasikan bola;
## simulasi hanya di proses server ini. Reporter hasil ke backend
## (game/server/backend_reporter.gd) mengirim winner_id sesi,
## hash recorder, replay_json recorder yang sama persis,
## replay_signature HMAC, dan config_version ke
## endpoint internal backend saat game over (bila
## OPENCUE_BACKEND_MATCH_ID disetel); ia tidak mensimulasikan bola
## dan backend tidak mensimulasikan di sini. Bila match_id itu
## disetel, server mengambil payload assignment backend dulu
## (GET /internal/matches/{id}/assignment): peer lalu wajib
## memverifikasi token gabung lewat client_hello — SHA-256 token
## harus cocok dengan token_hash slot assignment-nya — sebelum
## menempati slot lobby. Fetch assignment yang gagal dalam mode
## binding membuat server fail-closed: log SERVER_ASSIGNMENT_GAGAL_FATAL
## lalu keluar tanpa bind (audit arsitek), bukan turun diam-diam.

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

## Token server (env GODOT_SERVER_TOKEN) untuk header internal dan
## kunci replay_signature HMAC; reporter.configure() mendapat nilai
## yang sama. Tidak pernah dicetak.
var _server_token: String = ""

## Direktori salinan replay persisten server (env
## OPENCUE_REPLAY_DIR, default "user://replays/server"). Salinan
## ditulis pada SETIAP tembakan sukses, bukan hanya game over.
var _replay_dir: String = "user://replays/server"

## Mode per-instance (satu proses server untuk satu match backend
## lewat env, diorkestrasi dari luar proses):
## - OPENCUE_EXIT_AFTER_REPORT=1: quit(0) sesudah laporan backend
##   sukses (lihat _on_backend_report_completed()).
## - OPENCUE_MATCH_DEADLINE_SEC>0: quit(2) bila batas waktu sejak
##   _ready terlampaui sebelum pertandingan selesai (lihat _process()).
var _exit_after_report: bool = false
var _match_deadline_sec: int = 0
var _ready_msec: int = 0
var _quit_requested: bool = false

## Payload assignment backend yang sudah lolos validasi server_main
## ({} = mode lama tanpa assignment). Field int sudah dinormalisasi
## ke int dan hash token ke lowercase di _validate_assignment().
var _assignment: Dictionary = {}
var _assignment_loaded: bool = false

## Peer yang sedang menunggu verifikasi token gabung assignment
## (peer_id -> true). Peer pending belum join lobby dan belum
## menerima slot_assigned apa pun.
var _pending_assignment_peers: Dictionary = {}

## True setelah ENet server benar-benar di-bind; mencegah bind ganda
## pada jalur startup langsung maupun yang tertunda fetch assignment.
var _server_bound: bool = false

## Token cadangan lama per peer yang baru terhubung pada slot yang
## sebelumnya dicadangkan. join() lobby menghapus reservasi slot itu
## saat slot diambil peer baru, sedangkan client_hello(token lama)
## dari peer yang sama tiba SETELAH peer_connected; kandidat token
## lama sebelum join disimpan di sini agar client_hello tetap dapat
## memverifikasinya. Dihapus saat reclaim berhasil atau peer putus.
var _pending_reclaim_token_by_peer: Dictionary = {}


func _ready() -> void:
	_ready_msec = Time.get_ticks_msec()
	lobby = Lobby.new()
	session = MatchSession.new()
	_backend_match_id = _read_backend_match_id()
	_replay_dir = _read_replay_dir()
	_exit_after_report = _read_exit_after_report()
	_match_deadline_sec = _read_match_deadline_sec()
	_server_token = OS.get_environment("GODOT_SERVER_TOKEN").strip_edges()
	_backend_reporter = BackendReporter.new()
	add_child(_backend_reporter)
	_backend_reporter.configure(_read_backend_url(), _server_token)
	_backend_reporter.report_completed.connect(_on_backend_report_completed)
	_backend_reporter.assignment_fetched.connect(_on_assignment_fetched)
	_port = _read_port()
	if _backend_match_id > 0:
		# Mode binding: tunda bind ENet/SERVER_READY sampai fetch
		# assignment selesai. Kegagalan fetch berarti fail-closed
		# tanpa bind (audit arsitek) — bukan turun diam-diam ke mode
		# loopback lama.
		print("SERVER_ASSIGNMENT_FETCH match_id=%d" % _backend_match_id)
		_backend_reporter.fetch_assignment_async(_backend_match_id)
		return
	_bind_server()


## Bind ENet dan umumkan SERVER_READY. Dipanggil langsung dari
## _ready pada mode lama, atau dari _on_assignment_fetched pada mode
## binding setelah fetch assignment selesai/gagal. Guard
## _server_bound membuat panggilan ganda tidak pernah membuat
## server kedua.
func _bind_server() -> void:
	if _server_bound:
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(_port, 8)
	if err != OK:
		push_error("Gagal membuat server ENet di port %d (error %d)." % [_port, err])
		return
	_server_bound = true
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


## Direktori replay persisten server dari env OPENCUE_REPLAY_DIR;
## kosong menjadi default "user://replays/server". Nilai env adalah
## konfigurasi operator server (bukan masukan klien) dan dipakai apa
## adanya setelah strip tepi; garis miring penutup dibuang di helper
## persistensi.
func _read_replay_dir() -> String:
	var raw := OS.get_environment("OPENCUE_REPLAY_DIR").strip_edges()
	if raw == "":
		return "user://replays/server"
	return raw


## Mode exit-after-report dari env OPENCUE_EXIT_AFTER_REPORT;
## hanya nilai persis "1" (setelah strip tepi) yang mengaktifkan.
func _read_exit_after_report() -> bool:
	return OS.get_environment("OPENCUE_EXIT_AFTER_REPORT").strip_edges() == "1"


## Deadline pertandingan dari env OPENCUE_MATCH_DEADLINE_SEC
## (detik, int). Kosong/tidak sah/<=0 menjadi 0 (tanpa deadline).
## Ini konfigurasi operator server, bukan masukan klien.
func _read_match_deadline_sec() -> int:
	var raw := OS.get_environment("OPENCUE_MATCH_DEADLINE_SEC").strip_edges()
	if raw.is_valid_int():
		var parsed := int(raw)
		if parsed > 0:
			return parsed
	return 0


## Penegakan deadline mode per-instance di _process: bila deadline
## aktif dan waktu sejak _ready sudah melampauinya, timeout HANYA
## bila pertandingan belum selesai menurut sesi. Pertandingan yang
## sudah game_over tetapi laporannya belum selesai tidak pernah
## di-timeout di sini; proses menunggu laporan selesai lebih dulu.
func _process(_delta: float) -> void:
	if _quit_requested or _match_deadline_sec <= 0:
		return
	if session != null and session.is_game_over():
		return
	var elapsed_sec := float(Time.get_ticks_msec() - _ready_msec) / 1000.0
	if elapsed_sec > float(_match_deadline_sec):
		print("SERVER_TIMEOUT elapsed_sec=%d deadline_sec=%d" % [int(elapsed_sec), _match_deadline_sec])
		_request_quit(2)


## Minta quit yang tertunda (deferred) tepat satu kali; panggilan
## berikutnya diabaikan agar proses tidak pernah diminta quit ganda.
func _request_quit(code: int) -> void:
	if _quit_requested:
		return
	_quit_requested = true
	call_deferred("_quit_now", code)


func _quit_now(code: int) -> void:
	get_tree().quit(code)


## Selesai fetch assignment startup: validasi payload; sukses ->
## mode assignment aktif dan log SERVER_ASSIGNMENT_OK (hash token
## hanya prefix 12 karakter, tidak pernah penuh). Gagal apa pun
## (transport/HTTP/parse dari reporter, atau field assignment tidak
## lengkap/tidak sah) -> log SERVER_ASSIGNMENT_GAGAL_FATAL dan
## proses keluar 3 TANPA bind: mode binding yang disetel operator
## tidak boleh turun diam-diam menjadi pertandingan anonim yang
## tetap dapat melaporkan hasil (audit arsitek, fail-closed).
func _on_assignment_fetched(data: Dictionary, error: String) -> void:
	if error != "":
		_assignment = {}
		_assignment_loaded = false
		print("SERVER_ASSIGNMENT_GAGAL_FATAL match_id=%d error=%s mode binding fail-closed; proses keluar tanpa bind" % [_backend_match_id, error])
		call_deferred("_quit_now", 3)
		return
	var validated := _validate_assignment(data)
	if not bool(validated[0]):
		_assignment = {}
		_assignment_loaded = false
		print("SERVER_ASSIGNMENT_GAGAL_FATAL match_id=%d error=%s mode binding fail-closed; proses keluar tanpa bind" % [_backend_match_id, str(validated[2])])
		call_deferred("_quit_now", 3)
		return
	_assignment = validated[1]
	_assignment_loaded = true
	print("SERVER_ASSIGNMENT_OK match_id=%d mode=%s slot1_hash_prefix=%s slot2_hash_prefix=%s" % [int(_assignment.get("match_id", _backend_match_id)), str(_assignment.get("mode", "")), str(_assignment.get("token_hash_player1", "")).left(12), str(_assignment.get("token_hash_player2", "")).left(12)])
	_bind_server()


## Validasi payload assignment dari reporter sebelum dipercaya untuk
## verifikasi token dan pemetaan winner. Mengembalikan
## [berhasil, Dictionary ternormalisasi, alasan]. Syarat: match_id
## sama dengan OPENCUE_BACKEND_MATCH_ID proses ini; player1_id dan
## player2_id int positif dan berbeda; mode string tidak kosong;
## expires_at wajib ada (nilainya tidak ditafsir/ditagih di sini —
## bentuk dan penegakannya urusan backend); token_hash_player1/2
## string hex 64 karakter (dinormalisasi ke lowercase). Field
## tambahan backend diteruskan apa adanya lewat salinan.
func _validate_assignment(data: Dictionary) -> Array:
	var match_conv := _assignment_int_value(data.get("match_id", null))
	if not bool(match_conv[0]) or int(match_conv[1]) != _backend_match_id:
		return [false, {}, "match_id assignment tidak cocok dengan OPENCUE_BACKEND_MATCH_ID"]
	var p1_conv := _assignment_int_value(data.get("player1_id", null))
	var p2_conv := _assignment_int_value(data.get("player2_id", null))
	if not bool(p1_conv[0]) or not bool(p2_conv[0]) \
			or int(p1_conv[1]) <= 0 or int(p2_conv[1]) <= 0:
		return [false, {}, "player1_id/player2_id assignment harus int positif"]
	if int(p1_conv[1]) == int(p2_conv[1]):
		return [false, {}, "player1_id dan player2_id assignment harus berbeda"]
	var mode_raw: Variant = data.get("mode", null)
	if not (mode_raw is String) or str(mode_raw).strip_edges() == "":
		return [false, {}, "mode assignment harus string tidak kosong"]
	if not data.has("expires_at") or data.get("expires_at") == null:
		return [false, {}, "expires_at assignment wajib ada"]
	var hash1 := _assignment_hash_value(data.get("token_hash_player1", null))
	var hash2 := _assignment_hash_value(data.get("token_hash_player2", null))
	if hash1 == "" or hash2 == "":
		return [false, {}, "token_hash_player1/token_hash_player2 assignment harus hex 64 karakter"]
	var normalized: Dictionary = data.duplicate(true)
	normalized["match_id"] = int(match_conv[1])
	normalized["player1_id"] = int(p1_conv[1])
	normalized["player2_id"] = int(p2_conv[1])
	normalized["mode"] = str(mode_raw)
	normalized["token_hash_player1"] = hash1
	normalized["token_hash_player2"] = hash2
	return [true, normalized, ""]


## Nilai bilangan bulat dari field assignment JSON: int langsung,
## atau float integral finite hasil JSON.parse (mis. 42.0).
## Bool, string, float pecahan, dan magnitudo di luar rentang aman
## float ditolak. Mengembalikan [berhasil, int].
func _assignment_int_value(raw: Variant) -> Array:
	if typeof(raw) == TYPE_INT:
		return [true, int(raw)]
	if typeof(raw) == TYPE_FLOAT:
		var value := float(raw)
		if value == value and absf(value) != INF \
				and value == floorf(value) \
				and absf(value) <= 9007199254740991.0:
			return [true, int(value)]
	return [false, 0]


## Normalisasi hash token assignment menjadi hex lowercase tepat 64
## karakter; "" bila nilai bukan string hex64 seperti itu. Huruf
## besar diterima lalu diturunkan agar perbandingan dengan
## sha256_hex() (selalu lowercase) tidak bergantung ejaan backend.
func _assignment_hash_value(raw: Variant) -> String:
	if not (raw is String):
		return ""
	var text := str(raw).strip_edges().to_lower()
	if text.length() != 64:
		return ""
	for i in range(text.length()):
		var ch := text.substr(i, 1)
		var is_digit := ch >= "0" and ch <= "9"
		var is_hex_letter := ch >= "a" and ch <= "f"
		if not is_digit and not is_hex_letter:
			return ""
	return text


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


## Peer terhubung: pada mode assignment peer hanya masuk daftar
## pending (belum join, belum menerima slot_assigned) sampai token
## gabungnya terverifikasi di client_hello. Selain itu (mode lama):
## daftarkan ke slot bebas terendah, terbitkan token reconnect
## kandidat baru untuk slot itu, dan kirim bersama slot_assigned.
## Reservasi token slot yang diambil join()
## dihapus di lobby (pendatang menggantikan pemilik lama); token
## cadangannya sebelum join disimpan per peer di
## _pending_reclaim_token_by_peer agar client_hello(token lama)
## peer ini tetap dapat diverifikasi setelah peer_connected.
func _on_peer_connected(peer_id: int) -> void:
	if _assignment_loaded:
		# Mode assignment: peer BELUM join lobby dan belum menerima
		# slot_assigned apa pun. Ia menunggu verifikasi token gabung
		# lewat client_hello; hanya hash yang cocok dengan assignment
		# yang boleh join_as ke slotnya.
		_pending_assignment_peers[peer_id] = true
		return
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
	_maybe_start_match()


## Mulai pertandingan bila kedua slot lobby terisi dan pertandingan
## belum berjalan: reset sesi, recorder baru, flag laporan backend
## direset, lalu broadcast match_started. Dipakai jalur mode lama
## saat peer_connected dan jalur mode assignment saat slot kedua
## terverifikasi lewat client_hello.
func _maybe_start_match() -> void:
	if lobby == null or session == null or _started:
		return
	if not lobby.both_connected():
		return
	session.reset_match()
	_begin_recorder()
	_backend_report_skip_logged = false
	_started = true
	rpc("match_started", _snapshot_json())


func _on_peer_disconnected(peer_id: int) -> void:
	var slot_before := lobby.player_of(peer_id)
	_pending_reclaim_token_by_peer.erase(peer_id)
	_pending_assignment_peers.erase(peer_id)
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
	var sender_id := multiplayer.get_remote_sender_id()
	if lobby == null or session == null:
		return
	if _assignment_loaded:
		_handle_assignment_hello(sender_id, token)
		return
	# Mode lama: slot sudah ditentukan saat peer_connected. Bila klien
	# menyerahkan token non-empty yang cocok dengan token cadangan
	# slot pengirim (reservasi lobby masih ada, atau kandidat token
	# lama yang disimpan server saat peer_connected mengambil slot
	# cadangan itu), reservasi dibersihkan dan pengirim menerima
	# match_state berisi snapshot_state_data() sesi terkini.
	# Selain itu hello adalah no-op.
	if token == "":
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


## Verifikasi token gabung satu peer pada mode assignment.
## SHA-256 atas token mentah dari klien dibandingkan dengan
## token_hash_player1/2 assignment yang sudah dinormalisasi:
## cocok slot s -> lobby.join_as(peer, s), lalu slot_assigned(s,
## token reconnect lobby) dikirim dan _maybe_start_match() dipanggil
## (pertandingan mulai begitu kedua slot terverifikasi). Token
## kosong/tidak cocok -> error_notice "Token gabung tidak valid."
## lalu disconnect_peer. Slot cocok tetapi sudah terisi peer lain
## (join_as false) -> error_notice "Slot pertandingan sudah
## terisi." lalu disconnect_peer. Peer yang sudah menempati slot
## (hello ulang sesudah terverifikasi) adalah no-op.
func _handle_assignment_hello(peer_id: int, token: String) -> void:
	if lobby.player_of(peer_id) != 0:
		return
	if not _pending_assignment_peers.has(peer_id):
		# Peer jaringan tanpa jejak pending assignment tidak punya
		# jalur join lain pada mode ini.
		_reject_assignment_peer(peer_id, "Token gabung tidak valid.")
		return
	if token == "":
		_pending_assignment_peers.erase(peer_id)
		_reject_assignment_peer(peer_id, "Token gabung tidak valid.")
		return
	var token_hash := BackendReporter.sha256_hex(token)
	var slot := 0
	if token_hash != "" and token_hash == str(_assignment.get("token_hash_player1", "")):
		slot = 1
	elif token_hash != "" and token_hash == str(_assignment.get("token_hash_player2", "")):
		slot = 2
	if slot == 0:
		_pending_assignment_peers.erase(peer_id)
		_reject_assignment_peer(peer_id, "Token gabung tidak valid.")
		return
	if not lobby.join_as(peer_id, slot):
		_pending_assignment_peers.erase(peer_id)
		_reject_assignment_peer(peer_id, "Slot pertandingan sudah terisi.")
		return
	_pending_assignment_peers.erase(peer_id)
	var lobby_token := lobby.issue_token(peer_id)
	rpc_id(peer_id, "slot_assigned", slot, lobby_token)
	_maybe_start_match()


## Tolak peer mode assignment: error_notice ke peer itu, jeda
## singkat, lalu disconnect_peer. Jeda 0,25 detik itu disengaja:
## disconnect_peer segera setelah rpc terbukti dapat membuat pesan
## penolakan hilang di wire (pelajaran slot_assigned(0) mode lama),
## sedangkan teks error penolakan assignment adalah bagian kontrak
## yang harus terbaca klien. Fungsi ini async hanya pada jeda itu;
## pemanggil tidak menunggu (peer pending sudah dihapus sebelum
## penolakan untuk jalur hello yang pernah terdaftar pending).
func _reject_assignment_peer(peer_id: int, message: String) -> void:
	rpc_id(peer_id, "error_notice", message)
	await get_tree().create_timer(0.25).timeout
	if multiplayer == null or multiplayer.multiplayer_peer == null:
		return
	if not multiplayer.get_peers().has(peer_id):
		# Peer sudah putus sendiri sesudah menerima pesan; tidak ada
		# yang perlu diputus dan disconnect_peer tidak dipanggil.
		return
	multiplayer.multiplayer_peer.disconnect_peer(peer_id)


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
		var shot_index := int(session.snapshot_state_data().get("shot_index", 0))
		payload["shot_index"] = shot_index
		# Replay penuh dikirim tiap tembakan pada prototype loopback
		# (ukuran kecil); broadcast untuk penonton-latency adalah
		# pekerjaan lanjutan. Satu string ditangkap sinkron di sini dan
		# dipakai sekaligus untuk broadcast dan hash pelaporan, agar
		# keduanya tidak pernah menjadi dua representasi berbeda.
		var replay_json := _recorder.to_json()
		payload["replay_json"] = replay_json
		rpc("shot_result", _snapshot_json(), JSON.stringify(payload),
			shooter_slot)
		# Broadcast shot_result selesai lebih dulu; persistensi replay
		# server (setiap tembakan sukses) dan, hanya saat game over,
		# laporan backend di dalam _maybe_report_result berjalan
		# sesudahnya (persist sinkron hanya tulis berkas lokal,
		# laporan backend tetap asinkron; tidak ada await).
		_maybe_report_result(result, replay_json, shot_index)
	else:
		rpc_id(sender_id, "error_notice",
			str(result.get("error", "Tembakan ditolak.")))


## Persist replay server pada tembakan sukses ini, lalu laporkan
## hasil ke backend TEPAT saat tembakan sukses ini
## mengakhiri pertandingan menurut amplop sesi: result.result
## adalah hasil rules (complete_shot menaruh game_over di sana)
## dan winner diambil dari session.winner_id(). Bila
## _backend_match_id tidak disetel (0), lewati dengan satu log
## skip per pertandingan. Bila recorder tidak aktif saat game
## over, lewati pelaporan dengan log (jalur tembakan sendiri
## sudah fail-closed tanpa recorder, jadi ini hanya pengaman).
## Hash dihitung dari replay_json kanonik yang sama dengan yang
## disiarkan pada shot_result (string tangkapan sinkron pemanggil,
## bukan to_json() kedua) via BackendReporter.sha256_hex();
## replay_signature adalah BackendReporter.sign_result() atas
## match_id|winner|hash|config_version, dan config_version adalah
## MatchSession.CONFIG_VERSION sesi. Reporter mengirimnya asinkron
## dan handler _on_backend_report_completed yang mencatatnya.
## Pada SETIAP tembakan sukses, sebelum keputusan laporan itu,
## salinan replay persisten server ditulis lebih dulu
## (_persist_replay_server, dengan shot_index dari payload
## handler pemanggil), juga pada loopback tanpa match_id.
## Laporan backend hanya dilanjutkan bila tembakan ini game_over.
## ID pemain backend untuk slot sesi diambil dari
## assignment backend bila assignment termuat, selain itu dari env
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


## ID pemain backend untuk slot pemenang sesi: assignment backend
## menang bila termuat (player1_id/player2_id menurut slot, tanpa
## fallback env bila assignment ada tetapi tak lengkap); tanpa
## assignment, fallback env lama. Slot tak sah atau pemetaan tak
## lengkap menghasilkan 0, dan pemanggil fail-closed melewati
## laporan dengan log skip.
func _backend_winner_for_slot(winner_slot: int) -> int:
	if winner_slot != 1 and winner_slot != 2:
		return 0
	if _assignment_loaded:
		var key := "player1_id" if winner_slot == 1 else "player2_id"
		var conv := _assignment_int_value(_assignment.get(key, null))
		if bool(conv[0]):
			return int(conv[1])
		return 0
	return _read_backend_player_id(winner_slot)


func _maybe_report_result(result: Dictionary, replay_json: String = "",
		shot_index: int = 0) -> void:
	var inner_variant: Variant = result.get("result", {})
	var game_over := false
	if inner_variant is Dictionary:
		game_over = bool((inner_variant as Dictionary).get("game_over", false))
	# Persist salinan server pada SETIAP tembakan sukses lebih dulu
	# (broadcast shot_result sudah dikirim pemanggil sebelum fungsi
	# ini), juga pada loopback tanpa match_id backend; nama berkasnya
	# memakai 'loopback' dan kegagalannya hanya dicatat
	# SERVER_REPLAY_GAGAL, tidak menggagalkan broadcast yang sudah
	# terjadi. Laporan backend di bawah hanya untuk game_over.
	var winner_slot: int = session.winner_id() if session != null else 0
	var backend_winner := _backend_winner_for_slot(winner_slot)
	var replay_hash := ""
	var signature := ""
	if _backend_match_id > 0 and backend_winner > 0 and replay_json != "":
		# Hash + signature hanya dihitung untuk identitas backend yang
		# benar-benar dapat dilaporkan (winner sesi saat ini sudah ada
		# dan terpetakan); selain itu .sig kosong dan tidak ada HMAC
		# atas id 0 yang tampak sah.
		replay_hash = BackendReporter.sha256_hex(replay_json)
		if replay_hash != "":
			signature = BackendReporter.sign_result(_backend_match_id,
				backend_winner, replay_hash, MatchSession.CONFIG_VERSION,
				_server_token)
	_persist_replay_server(replay_json, signature, shot_index)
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
	if winner_slot != 1 and winner_slot != 2:
		print("SERVER_REPORT_GAGAL match_id=%d error=winner_sesi_tidak_sah slot=%d" % [_backend_match_id, winner_slot])
		return
	if backend_winner <= 0:
		if not _backend_report_skip_logged:
			_backend_report_skip_logged = true
			var skip_detail := "assignment backend"
			if not _assignment_loaded:
				skip_detail = "OPENCUE_BACKEND_PLAYER%d_ID" % winner_slot
			print("SERVER_REPORT_SKIP pemetaan player backend untuk slot %d belum lengkap (%s)" % [winner_slot, skip_detail])
		return
	if replay_json == "":
		print("SERVER_REPORT_GAGAL match_id=%d error=replay_json_kosong" % _backend_match_id)
		return
	if replay_hash == "":
		print("SERVER_REPORT_GAGAL match_id=%d error=hash_replay_gagal_dihitung" % _backend_match_id)
		return
	_pending_report_match_id = _backend_match_id
	_pending_report_hash = replay_hash
	_backend_reporter.report_result_async(_backend_match_id, backend_winner,
		replay_hash, signature, MatchSession.CONFIG_VERSION, replay_json)


## Tulis salinan persisten replay satu tembakan sukses ke direktori
## OPENCUE_REPLAY_DIR: berkas JSON berisi replay_json persis string
## tangkapan sinkron yang disiarkan/dihash pemanggil, dan berkas
## .sig berisi signature hex + newline (newline saja bila signature
## kosong: match_id backend belum disetel, pemetaan winner sesi
## saat ini belum lengkap, token server kosong, atau hash gagal).
## Nama berkas match_<id backend atau 'loopback'>_<shot_index>.json;
## shot_index adalah nilai payload shot_result yang sudah dihitung
## handler pemanggil (parameter fungsi ini). Fungsi ini dipanggil
## pada SETIAP tembakan sukses, bukan hanya game over, agar server
## yang mati di tengah menyisakan rekaman tembakan terakhir.
## Sukses mencatat SERVER_REPLAY_SAVED dengan path berkas JSON dan
## ukuran byte replay; bila signature kosong, tambahan log
## SERVER_REPLAY_PERSIST_LEWAT dicatat sesudah berkas tertulis.
## Kegagalan direktori/tulis mencatat SERVER_REPLAY_GAGAL dan tidak
## melempar apa pun: broadcast sudah terjadi sebelum ini.
func _persist_replay_server(replay_json: String, signature: String,
		shot_index: int) -> void:
	if replay_json == "":
		print("SERVER_REPLAY_GAGAL error=replay_json_kosong")
		return
	var dir := _replay_dir.strip_edges()
	while dir.length() > 1 and dir.ends_with("/"):
		dir = dir.left(dir.length() - 1)
	if dir == "":
		print("SERVER_REPLAY_GAGAL error=direktori_replay_kosong")
		return
	var dir_err := DirAccess.make_dir_recursive_absolute(dir)
	if dir_err != OK:
		# Fallback: path berbentuk resource (mis. user://) diglobalkan
		# ke path filesystem absolut lalu dicoba sekali lagi.
		var global_dir := ProjectSettings.globalize_path(dir)
		if global_dir != "" and global_dir != dir:
			dir = global_dir
			dir_err = DirAccess.make_dir_recursive_absolute(dir)
	if dir_err != OK:
		print("SERVER_REPLAY_GAGAL path=%s error=buat_direktori_gagal_%d" % [dir, dir_err])
		return
	var match_label := str(_backend_match_id) if _backend_match_id > 0 else "loopback"
	# Nama unik per proses agar dua instance untuk match yang sama
	# (atau run loopback berurutan) tidak saling menimpa diam-diam.
	var base_name := "match_%s_%d_%d" % [match_label, shot_index, OS.get_process_id()]
	var json_path := dir + "/" + base_name + ".json"
	var sig_path := dir + "/" + base_name + ".sig"
	# Tulis ke berkas temporer lalu rename atomik dalam direktori yang
	# sama, agar pembaca/verifier tidak pernah melihat JSON parsial.
	var json_tmp := json_path + ".tmp"
	var sig_tmp := sig_path + ".tmp"
	var json_file := FileAccess.open(json_tmp, FileAccess.WRITE)
	if json_file == null:
		print("SERVER_REPLAY_GAGAL path=%s error=buka_json_gagal_%d" % [json_path, FileAccess.get_open_error()])
		return
	var json_ok := json_file.store_string(replay_json)
	json_file.close()
	if not json_ok:
		print("SERVER_REPLAY_GAGAL path=%s error=tulis_json_gagal" % json_path)
		return
	var sig_file := FileAccess.open(sig_tmp, FileAccess.WRITE)
	if sig_file == null:
		print("SERVER_REPLAY_GAGAL path=%s error=buka_sig_gagal_%d" % [sig_path, FileAccess.get_open_error()])
		return
	var sig_ok := sig_file.store_string(signature + "\n")
	sig_file.close()
	if not sig_ok:
		print("SERVER_REPLAY_GAGAL path=%s error=tulis_sig_gagal" % sig_path)
		return
	if DirAccess.rename_absolute(json_tmp, json_path) != OK:
		print("SERVER_REPLAY_GAGAL path=%s error=rename_json_gagal" % json_path)
		return
	if DirAccess.rename_absolute(sig_tmp, sig_path) != OK:
		print("SERVER_REPLAY_GAGAL path=%s error=rename_sig_gagal" % sig_path)
		return
	var byte_count := replay_json.to_utf8_buffer().size()
	print("SERVER_REPLAY_SAVED path=%s bytes=%d" % [json_path, byte_count])
	if signature == "":
		# .sig hanya berisi newline: tidak ada signature yang dapat
		# dihitung untuk tembakan ini. Alasan paling spesifik yang
		# berlaku dicatat tanpa token/hash penuh.
		var alasan := "signature_kosong"
		if _backend_match_id <= 0:
			alasan = "match_id_backend_tidak_disetel"
		else:
			var winner_sesi_ini: int = session.winner_id() if session != null else 0
			if _backend_winner_for_slot(winner_sesi_ini) <= 0:
				alasan = "pemetaan_winner_belum_lengkap"
			elif _server_token == "":
				alasan = "token_server_kosong"
		print("SERVER_REPLAY_PERSIST_LEWAT path=%s shot_index=%d alasan=%s" % [json_path, shot_index, alasan])


## Catat hasil satu laporan backend. Hanya log: SERVER_REPORT_OK
## atau SERVER_REPORT_GAGAL dengan match_id, status, dan
## hash_prefix 12 karakter pertama. Token server dan replay_hash
## penuh TIDAK pernah dicetak di sini.
##
## Mode per-instance OPENCUE_EXIT_AFTER_REPORT=1: handler ini
## mencetak SERVER_REPORT_DONE lalu meminta quit(0) yang deferred
## HANYA bila laporan sukses dan _backend_match_id>0. Laporan
## gagal tidak pernah quit di sini (lihat komentar di badan
## fungsi); proses tetap hidup untuk timeout-kill orkestrator.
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
	var report_ok := bool(result.get("ok", false))
	if report_ok:
		print("SERVER_REPORT_OK match_id=%d status=%d hash_prefix=%s" % [match_id, int(result.get("status", 0)), hash_prefix])
	else:
		print("SERVER_REPORT_GAGAL match_id=%d status=%d error=%s hash_prefix=%s" % [match_id, int(result.get("status", 0)), str(result.get("error", "")), hash_prefix])
	_pending_report_match_id = 0
	_pending_report_hash = ""
	# Keputusan mode per-instance: quit(0) HANYA pada laporan sukses
	# bila OPENCUE_EXIT_AFTER_REPORT aktif dan match backend valid.
	# Laporan gagal (termasuk gagal total) sengaja TIDAK quit: proses
	# tetap hidup dan orkestrator luar proses yang timeout-kill;
	# kegagalan tidak disamarkan sebagai selesai sukses. Deadline
	# internal _process() juga tidak menembak pertandingan yang
	# sudah game_over, jadi jalur gagal ini memang menunggu kill
	# eksternal orkestrator.
	if report_ok and _exit_after_report and _backend_match_id > 0:
		print("SERVER_REPORT_DONE match_id=%d status=%d hash_prefix=%s" % [match_id, int(result.get("status", 0)), hash_prefix])
		_request_quit(0)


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
