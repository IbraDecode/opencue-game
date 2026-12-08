extends Node
## Probe loopback satu klien (pemain 1) terhadap server authoritative.
##
## Kontrak yang diuji (dikunci dengan Server Engineer + Game Developer):
## - Kelas klien `MultiplayerClient` dengan fungsi `connect_to_server`,
##   `send_shot`, `send_place`, `disconnect_client`, dan `var my_player`.
## - Sinyal: `connected_to_server`, `disconnected_from_server`,
##   `slot_assigned(player)`, `match_started(snapshot)`,
##   `shot_resolved(snapshot, result, shooter)`,
##   `place_resolved(ok, error, snapshot)`, `opponent_gone`,
##   `server_error(message)`.
##
## Alur peran p1: slot harus 1 -> match_started berisi 16 bola -> kirim
## satu break -> shot_resolved berisi 16 bola, `result` punya kunci
## foul/next_player, dan posisi bola cue berubah (break di server).
## Peran p2 (OPENCUE_ROLE=p2): slot harus 2, lalu segera setelah
## match_started mengirim satu tembakan ilegal (bukan gilirannya).
## Server harus menolaknya lewat error_notice -> sinyal server_error;
## probe mencatat _got_error=true (BUKAN gagal) dan hanya berhasil pada
## shot_resolved broadcast dari break P1 bila _got_error sudah true
## sebelum shot_resolved itu tiba. Tanpa koordinasi, urutan RPC balapan:
## break P1 bisa diproses server lebih dulu dan mengubah giliran ke
## P2 (next_player=2 sesudah break), sehingga tembakan P2 yang tadinya
## ilegal-bukan-giliran menjadi legal. Karena itu runner dapat memasang
## OPENCUE_PROBE_SIGNAL_FILE: P1 menunggu berkas tanda itu ditulis P2
## sesudah server_error diterima, barulah P1 mengirim break. Tanpa env
## itu P1 tetap mengirim break langsung seperti perilaku semula.
## Peran bad (OPENCUE_ROLE=bad): klien ketiga sesudah lobby penuh;
## berhasil bila slot_assigned==0 ATAU server_error penolakan lobby
## penuh diterima, gagal bila mendapat slot >0 atau match_started.
## Temuan wire: di server, slot_assigned(0) dikirim lalu peer segera
## diputus, sehingga RPC itu best-effort dan pada praktiknya bisa
## hilang; bad lalu hanya menerima disconnected_from_server sesudah
## connected_to_server tanpa pernah mendapat slot/match_started.
## Bentuk terakhir ini diterima sebagai penolakan dengan alasan
## tersendiri yang eksplisit di log (disconnected_tanpa_slot), bukan
## disamarkan sebagai slot_assigned(0).
##
## Join token assignment (mode match-binding): bila runner memasang
## env OPENCUE_JOIN_TOKEN, probe menyetelnya ke var join_token milik
## MultiplayerClient SEBELUM connect (bila var itu ada) agar server
## menempatkan probe pada slot menurut token itu (A->slot 1,
## B->slot 2), bukan urutan sambung. Nilai token TIDAK PERNAH
## dicetak (hanya ada/panjang/var-ada). Bila env itu terpasang
## tetapi var join_token tidak ada di klien, probe gagal eksplisit
## (PROBE_JOIN_TOKEN_BLOCKED): tanpa var itu token tidak dapat
## disajikan sama sekali. Bila env absen, perilaku lama persis
## (loopback tanpa assignment).
## Peran bad dengan token salah (mode assignment): runner memasang
## OPENCUE_JOIN_TOKEN=salah khusus bad; probe berhasil bila
## ditolak dalam bentuk apa pun tanpa slot>0 (slot 0, server_error
## apa pun, atau disconnected). Alasannya dibedakan eksplisit
## sebagai token_assignment_ditolak_* dari bad lama di atas; bad
## lama (tanpa env join token) tetap memakai kriteria lama.
## Reconnect p2 pada mode assignment: hello ulang menyajikan
## join_token yang sama (prioritas klien atas reconnect_token);
## server memverifikasi hash-nya, mengklaim slot yang sama, lalu
## memulai match lagi (match_started berisi 16 bola). Bentuk itu
## diterima sebagai sukses reconnect assignment dengan alasan
## eksplisit reconnect=assignment_join_ulung_match_started —
## dibedakan dari reconnect mode lama lewat match_state di bawah,
## yang tetap berlaku bila server assignment mengirimnya.
##
## Reconnect (best effort, hanya peran p2): bila dukungan token di
## klien sudah ada (var reconnect_token + sinyal match_state), sesudah
## shot_resolved sukses probe TIDAK langsung quit: ia memutuskan
## koneksi, menyambung ulang dengan token yang sama, dan mengharapkan
## match_state berisi snapshot state dengan 16 bola sebagai syarat
## sukses; match_started restart yang mungkin ikut disiarkan server
## saat reclaim join hanya dicatat, tidak dihitung sukses. Nilai
## token tidak pernah dicetak ke log. Agar join ulang
## P2 mengklaim slot 2 cadangannya (bukan slot bebas terendah sesudah
## P1 quit), P1 ditahan tetap terhubung sesudah shot_resolved sukses
## bila runner memasang OPENCUE_PROBE_RELEASE_FILE; P2 menulis berkas
## itu sesudah match_state/fail-akhirnya. Bila token/sinyal
## itu belum ada, probe mencetak PROBE_RECONNECT_BLOCKED dengan
## alasannya dan tetap berhasil untuk jalur break/inti (exit 0),
## supaya runner lama tetap hijau; kegagalan reconnect sesudah
## infrastruktur token dinyatakan ada tetap exit 1 lewat timeout.
## Lihat tools/run-loopback-test.sh.
##
## Replay (sprint recorder): bila `result` shot_resolved membawa kunci
## "replay_json" berupa String, probe mem-parsing JSON-nya dan mewajibkan
## format=="opencue-replay", actions/shots terisi >=1, dan final_state
## ada (Dictionary tidak kosong); pelanggaran mana pun menggagalkan
## probe dengan alasan eksplisit. Bila kunci "replay_json" ABSEN sama
## sekali, probe tetap dapat sukses tetapi mencetak peringatan
## PROBE_REPLAY_ABSEN (kompatibilitas mundur terhadap server sebelum
## sprint recorder). Isi replay tidak pernah dicetak (hanya panjang
## string dan ringkasan kunci).
##
## Keterbatasan yang disengaja: jalur place tidak dicakup probe ini.

var _client: MultiplayerClient
var _stage: String = "mulai"
var _frames: int = 0
var _finished: bool = false
var _player: int = -1
var _has_initial_cue_pos: bool = false
var _initial_cue_pos: Vector2 = Vector2.ZERO
var _shot_sent: bool = false
var _role: String = "p1"
var _expected_slot: int = 0
# Bukti negatif peran p2: server_error atas tembakan ilegalnya.
var _got_error: bool = false
var _last_server_error: String = ""
var _illegal_sent: bool = false
# Koordinasi deterministik P1<->P2 lewat berkas tanda (diatur runner).
var _signal_file: String = ""
var _release_file: String = ""
var _holding_after_shot: bool = false
var _pending_success_message: String = ""
var _waiting_for_p2_illegal: bool = false
# Token reconnect (nilai tidak pernah dicetak) dan kapabilitas klien.
var _slot_token: Variant = null
var _has_token_var: bool = false
var _has_match_state_signal: bool = false
var _reconnect_in_progress: bool = false
var _reconnect_disconnect_wait: int = 0
var _reconnect_at_msec: int = 0
var _reconnect_blocked_reason: String = ""
# Join token assignment dari env OPENCUE_JOIN_TOKEN (nilai tidak
# pernah dicetak) dan kapabilitas var join_token di klien.
var _join_token_env: String = ""
var _has_join_token_var: bool = false
var _assignment_mode: bool = false
# Status replay_json dari shot_resolved: "belum_diterima" sampai handler
# tembakan pertama tiba, lalu "valid" atau "absen" (absen = kompatibilitas
# mundur, mencetak PROBE_REPLAY_ABSEN, bukan kegagalan).
var _replay_status: String = "belum_diterima"


func _ready() -> void:
	_role = OS.get_environment("OPENCUE_ROLE").strip_edges()
	if _role == "p2":
		_expected_slot = 2
	elif _role == "bad":
		_expected_slot = 0
	elif _role == "" or _role == "p1":
		_role = "p1"
		_expected_slot = 1
	else:
		_fail("OPENCUE_ROLE tidak sah: '%s' (harap p1, p2, atau bad)" % _role)
		return
	_signal_file = OS.get_environment("OPENCUE_PROBE_SIGNAL_FILE").strip_edges()
	_release_file = OS.get_environment("OPENCUE_PROBE_RELEASE_FILE").strip_edges()
	print("PROBE_MULAI tahap=%s peran=%s slot_diharapkan=%d berkas_tanda_terpasang=%s berkas_rilis_terpasang=%s" % [_stage, _role, _expected_slot, str(_signal_file != ""), str(_release_file != "")])

	_client = MultiplayerClient.new()
	add_child(_client)
	_has_token_var = _object_has_property(_client, "reconnect_token")
	_has_match_state_signal = _object_has_signal(_client, "match_state")
	print("PROBE_KAPABILITAS_KLIEN reconnect_token_var=%s sinyal_match_state=%s"
			% [str(_has_token_var), str(_has_match_state_signal)])
	_join_token_env = OS.get_environment("OPENCUE_JOIN_TOKEN").strip_edges()
	_has_join_token_var = _object_has_property(_client, "join_token")
	_assignment_mode = _join_token_env != ""
	print("PROBE_JOIN_TOKEN_KAPABILITAS env_join_token_terpasang=%s join_token_var=%s panjang_join_token=%d mode_assignment=%s"
			% [str(_assignment_mode), str(_has_join_token_var), _join_token_env.length(), str(_assignment_mode)])
	if _assignment_mode:
		if not _apply_join_token("sebelum_connect"):
			return

	if not _connect_all_signals():
		return

	# MultiplayerClient.connect_to_server(address, port) -> Error (int).
	# Port dari OPENCUE_PORT agar runner loopback tidak bentrok dengan
	# layanan lain; default 17000 (bukan 7000 bawaan fungsi klien).
	var port := _probe_port()
	if port < 0:
		return
	_stage = "connect_to_server"
	print("PROBE_CONNECT address=127.0.0.1 port=%d" % port)
	if not _client.has_method("connect_to_server"):
		_fail("MultiplayerClient tidak punya fungsi connect_to_server()")
		return
	var err: int = int(_client.connect_to_server("127.0.0.1", port))
	if err != OK:
		_fail("connect_to_server(127.0.0.1, %d) gagal dengan Error=%d" % [port, err])
		return
	print("PROBE_CONNECT_OK connect_to_server diterima (menunggu sinyal)")


func _process(_delta: float) -> void:
	if _finished:
		return
	_frames += 1
	# P1 menunggu konfirmasi server bahwa tembakan ilegal P2 sudah
	# ditolak (berkas tanda dari runner), agar urutan RPC di server
	# deterministik: ilegal P2 diproses sebelum break P1.
	if _waiting_for_p2_illegal and _signal_file != "" \
			and FileAccess.file_exists(_signal_file):
		_waiting_for_p2_illegal = false
		print("PROBE_P1_ILLEGAL_P2_TERKONFIRMASI berkas_tanda=%s" % _signal_file)
		_send_break()
		if _finished:
			return
	# P1 yang ditahan sesudah shot_resolved sukses: tetap terhubung
	# (menempati slot 1) sampai reconnect P2 selesai, agar join ulang
	# P2 mengklaim slot 2 cadangannya, bukan slot bebas terendah.
	if _holding_after_shot and _release_file != "" \
			and FileAccess.file_exists(_release_file):
		_holding_after_shot = false
		_stage = "selesai"
		print("PROBE_P1_RILIS reconnect_p2_selesai")
		_succeed(_pending_success_message)
		return
	# Reconnect p2: jeda berbasis waktu sesudah disconnect_client()
	# sebelum connect_to_server ulang, agar peer lama sempat
	# tertutup dan diproses server (reserve_disconnect) lebih dulu.
	if _reconnect_in_progress and _reconnect_disconnect_wait > 0 \
			and Time.get_ticks_msec() >= _reconnect_at_msec:
		_reconnect_disconnect_wait = 0
		_do_reconnect_connect()
		if _finished:
			return
	# Timeout mandiri: >3600 frame proses (~60 detik pada 60 fps) tanpa
	# penyelesaian berarti tahap yang sedang ditunggu tidak pernah tiba.
	if _frames > 3600:
		print("PROBE_TIMEOUT tahap=%s frame=%d slot=%d" % [_stage, _frames, _player])
		_fail("timeout mandiri: 3600 frame terlampaui pada tahap '%s' (slot=%d, tembakan_terkirim=%s, ilegal_p2=%s, got_error=%s, reconnect=%s)" % [_stage, _player, str(_shot_sent), str(_illegal_sent), str(_got_error), str(_reconnect_in_progress)])


func _probe_port() -> int:
	var raw := OS.get_environment("OPENCUE_PORT").strip_edges()
	if raw == "":
		return 17000
	var port := int(raw)
	if port <= 0 or port > 65535:
		_fail("nilai OPENCUE_PORT tidak sah: '%s'" % raw)
		return -1
	return port


## True bila objek punya properti bernama itu (mis. reconnect_token
## yang mungkin baru ditambahkan klien pada sprint ini).
func _object_has_property(obj: Object, prop_name: String) -> bool:
	for prop in obj.get_property_list():
		if str(prop.get("name", "")) == prop_name:
			return true
	return false


## True bila objek punya sinyal bernama itu (mis. match_state).
func _object_has_signal(obj: Object, name: String) -> bool:
	for sig in obj.get_signal_list():
		if str(sig.get("name", "")) == name:
			return true
	return false


## Simpan token dari slot_assigned(player, token) bila ada, dan
## cerminkan ke var reconnect_token klien bila var itu ada. Nilai
## token sendiri TIDAK pernah dicetak (hanya ada/panjangnya).
func _capture_token(token: Variant) -> void:
	if token == null or str(token) == "":
		return
	_slot_token = token
	if _has_token_var:
		_client.set("reconnect_token", token)
	print("PROBE_TOKEN_DITERIMA token_ada=true panjang=%d reconnect_token_var=%s"
			% [str(token).length(), str(_has_token_var)])


## Token yang bisa dipakai reconnect, dari argumen slot_assigned
## atau dari var reconnect_token klien, sebagai teks ("" bila tak ada).
func _token_text() -> String:
	if _slot_token != null and str(_slot_token) != "":
		return str(_slot_token)
	if _has_token_var:
		var value: Variant = _client.get("reconnect_token")
		if value != null:
			return str(value)
	return ""


## Setel join_token assignment dari env ke klien (bila var-nya ada).
## Dipakai sebelum connect pertama dan sebelum reconnect. Nilai
## token tidak pernah dicetak. Mengembalikan false (sesudah
## _fail) bila env terpasang tetapi klien tidak punya var
## join_token, sehingga token sama sekali tidak dapat disajikan.
func _apply_join_token(tahap: String) -> bool:
	if _join_token_env == "":
		return true
	if not _has_join_token_var:
		print("PROBE_JOIN_TOKEN_BLOCKED tahap=%s alasan=var_join_token_tidak_ada_di_MultiplayerClient" % tahap)
		_fail("OPENCUE_JOIN_TOKEN terpasang (panjang=%d) tetapi MultiplayerClient tidak punya var join_token; token assignment tidak dapat disajikan ke server" % _join_token_env.length())
		return false
	_client.set("join_token", _join_token_env)
	print("PROBE_JOIN_TOKEN_TERSET tahap=%s join_token_var=true panjang_join_token=%d" % [tahap, _join_token_env.length()])
	return true


## Ambil daftar bola dari muatan match_state yang bentuk akhirnya
## mengikuti implementasi klien/server sprint ini: Array langsung,
## Dictionary dengan kunci balls/snapshot/balls_data, atau String
## JSON dari keduanya. Mengembalikan [] bila tidak terbaca.
func _extract_balls(state: Variant) -> Array:
	if state is Array:
		return state
	if state is Dictionary:
		var d: Dictionary = state
		for key in ["balls", "snapshot", "balls_data", "snapshot_balls_data"]:
			if d.has(key) and d[key] is Array:
				return d[key]
		return []
	if state is String and str(state) != "":
		var parsed: Variant = JSON.parse_string(str(state))
		if parsed != null:
			return _extract_balls(parsed)
	return []


## True bila pesan server_error berbunyi penolakan lobby penuh
## (untuk peran bad), bukan error lokal lain seperti gagal hubung.
func _is_lobby_rejection_message(message: String) -> bool:
	var lower := message.to_lower()
	for kata in ["lobby", "penuh", "slot 0", "ditolak", "tidak tersedia", "kapasitas"]:
		if lower.contains(kata):
			return true
	return false


## Tulis berkas tanda koordinasi untuk P1 (hanya bila runner
## memasang OPENCUE_PROBE_SIGNAL_FILE).
func _write_signal_file() -> void:
	if _signal_file == "":
		return
	var file := FileAccess.open(_signal_file, FileAccess.WRITE)
	if file == null:
		print("PROBE_TANDA_GAGAL berkas=%s error=%d" % [_signal_file, FileAccess.get_open_error()])
		return
	file.store_string("illegal_p2_ditolak\n")
	file.close()
	print("PROBE_P2_TANDA_DITULIS berkas=%s" % _signal_file)


## Tulis berkas rilis untuk P1 yang ditahan (hanya bila runner
## memasang OPENCUE_PROBE_RELEASE_FILE); dipanggil P2 sesudah
## shot_resolved/match_state/fail apa pun pada tahap akhirnya.
func _write_release_file() -> void:
	if _release_file == "":
		return
	var file := FileAccess.open(_release_file, FileAccess.WRITE)
	if file == null:
		print("PROBE_RILIS_GAGAL berkas=%s error=%d" % [_release_file, FileAccess.get_open_error()])
		return
	file.store_string("reconnect_p2_selesai\n")
	file.close()
	print("PROBE_P2_RILIS_DITULIS berkas=%s" % _release_file)


func _connect_one(signal_name: String, callable: Callable) -> bool:
	var err: int = _client.connect(signal_name, callable)
	if err != OK:
		# Gagal di _ready sebelum _client terdaftar penuh tetap harus
		# dilaporkan apa adanya, bukan ditelan.
		_finished = true
		print("PROBE_GAGAL: tidak bisa menghubungkan sinyal '%s' (Error=%d)"
				% [signal_name, err])
		get_tree().quit(1)
		return false
	return true


func _connect_all_signals() -> bool:
	var ok := true
	ok = _connect_one("connected_to_server", _on_connected_to_server) and ok
	ok = _connect_one("disconnected_from_server", _on_disconnected_from_server) and ok
	ok = _connect_one("slot_assigned", _on_slot_assigned) and ok
	ok = _connect_one("match_started", _on_match_started) and ok
	ok = _connect_one("shot_resolved", _on_shot_resolved) and ok
	ok = _connect_one("place_resolved", _on_place_resolved) and ok
	ok = _connect_one("opponent_gone", _on_opponent_gone) and ok
	ok = _connect_one("server_error", _on_server_error) and ok
	# Opsional: sinyal match_state hanya untuk reconnect p2. Kegagalan
	# menghubungkannya berarti infrastruktur reconnect belum memadai
	# (dicatat BLOCKED), bukan kegagalan jalur break.
	if _has_match_state_signal:
		var err: int = _client.connect("match_state", _on_match_state)
		if err != OK:
			print("PROBE_MATCH_STATE_CONNECT_GAGAL Error=%d (reconnect dianggap belum memadai)" % err)
			_has_match_state_signal = false
	return ok


func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	print("PROBE_GAGAL tahap=%s alasan=%s" % [_stage, reason])
	if _role == "p2":
		# Lepaskan P1 yang ditahan agar tidak ikut hang sesudah P2 gagal.
		_write_release_file()
	get_tree().quit(1)


func _succeed(message: String) -> void:
	if _finished:
		return
	_finished = true
	print(message)
	get_tree().quit(0)


func _on_connected_to_server() -> void:
	if _finished:
		return
	if _reconnect_in_progress:
		_stage = "reconnect_menunggu_match_state"
		print("PROBE_RECONNECT_CONNECTED menunggu_match_state")
		return
	_stage = "slot_assigned"
	print("PROBE_CONNECTED tahap=terhubung menunggu_slot")


func _on_disconnected_from_server() -> void:
	if _finished:
		return
	if _reconnect_in_progress:
		# Putus yang disengaja oleh probe sendiri untuk reconnect.
		print("PROBE_RECONNECT_DISCONNECTED (disconnect disengaja probe)")
		return
	if _role == "bad":
		# Server mengirim slot_assigned(0) lalu segera disconnect_peer;
		# RPC itu best-effort dan terbukti bisa hilang di wire. Bad yang
		# sempat connected lalu diputus tanpa slot/match_started telah
		# ditolak server; catat dengan alasan yang berbeda dari
		# slot_assigned(0)/server_error agar kehilangan pesan terlihat.
		_stage = "selesai_bad"
		print("PROBE_BAD_DISCONNECTED_TANPA_SLOT tahap=disconnected_from_server mode_assignment=%s" % str(_assignment_mode))
		if _assignment_mode:
			_succeed("PROBE_BAD_OK alasan=token_assignment_ditolak_disconnected_tanpa_slot")
			return
		_succeed("PROBE_BAD_OK alasan=disconnected_tanpa_slot_sesudah_connected")
		return
	_fail("disconnected_from_server diterima sebelum probe selesai")


func _on_slot_assigned(player, token = null) -> void:
	if _finished:
		return
	var slot := int(player)
	var token_ada := token != null and str(token) != ""
	if _role == "bad":
		print("PROBE_BAD_SLOT player=%s token_arg_sinyal=%s mode_assignment=%s" % [str(player), str(token_ada), str(_assignment_mode)])
		if slot == 0:
			_stage = "selesai_bad"
			if _assignment_mode:
				_succeed("PROBE_BAD_OK alasan=token_assignment_ditolak_slot0")
				return
			_succeed("PROBE_BAD_OK alasan=slot_assigned_0")
			return
		_fail("klien bad mendapat slot %d; harus ditolak tanpa slot>0 (mode_assignment=%s)" % [slot, str(_assignment_mode)])
		return
	print("PROBE_SLOT player=%s my_player=%s token_arg_sinyal=%s token_di_var=%s"
			% [str(player), str(_client.get("my_player")), str(token_ada), str(_token_text() != "")])
	if slot != _expected_slot:
		_fail("slot_assigned harus %d untuk peran %s, diterima %s"
				% [_expected_slot, _role, str(player)])
		return
	_player = slot
	_capture_token(token)
	if _reconnect_in_progress:
		_stage = "reconnect_menunggu_match_state"
		print("PROBE_RECONNECT_SLOT_OK player=%d menunggu_match_state" % slot)
		if _assignment_mode:
			print("PROBE_RECONNECT_ASSIGNMENT_SLOT_OK player=%d menunggu_match_started_assignment" % slot)
		return
	_stage = "match_started"
	print("PROBE_SLOT_OK player=%d menunggu_match_started" % slot)
	if _assignment_mode:
		print("PROBE_ASSIGNMENT_SLOT_OK peran=%s player=%d join_token_terpasang=true" % [_role, slot])


func _on_match_started(snapshot) -> void:
	if _finished:
		return
	if _holding_after_shot:
		# P1 ditahan sesudah break; match_started ini adalah restart
		# pertandingan dari join ulang P2, bukan match baru untuk P1.
		print("PROBE_P1_MATCH_STARTED_SAAT_TAHAN (dicatat, diabaikan)")
		return
	if _reconnect_in_progress:
		# Server terkini juga me-broadcast match_started restart
		# saat peer reclaim join (lobby penuh kembali). Pada mode
		# lama itu dicatat apa adanya tetapi TIDAK dihitung sukses:
		# syarat sukses reconnect tetap match_state berisi state v2.
		print("PROBE_RECONNECT_MATCH_STARTED_BARU (dicatat, tetap menunggu match_state)")
		if _assignment_mode:
			# Mode assignment tidak memakai match_state untuk
			# hello ulang: join_token yang sama terverifikasi
			# hash-nya, slot yang sama diklaim ulang (join_as),
			# lalu server memulai match lagi. Snapshot 16 bola
			# dari match_started restart inilah bukti sukses
			# reconnect assignment, dengan alasan tersendiri.
			if not (snapshot is Array):
				_fail("match_started restart reconnect assignment membawa snapshot bukan Array: %s" % typeof(snapshot))
				return
			var balls_assign: Array = snapshot
			if balls_assign.size() != 16:
				_fail("match_started restart reconnect assignment harus membawa 16 bola, diterima %d entri" % balls_assign.size())
				return
			print("PROBE_RECONNECT_ASSIGNMENT_MATCH_STARTED jumlah_bola=%d" % balls_assign.size())
			_stage = "selesai"
			_write_release_file()
			_succeed("PROBE_OK slot=%d illegal_p2_ditolak=true got_error=true reconnect=assignment_join_ulung_match_started jumlah_bola_match_started=%d replay_status=%s" % [_player, balls_assign.size(), _replay_status])
		return
	if _role == "bad":
		_fail("bad menerima match_started; klien ketiga harus ditolak sebelum pertandingan dimulai untuknya")
		return
	if _player != _expected_slot:
		_fail("match_started diterima sebelum slot_assigned=%d (slot saat ini=%d)"
				% [_expected_slot, _player])
		return
	if not (snapshot is Array):
		_fail("match_started membawa snapshot bukan Array: %s" % typeof(snapshot))
		return
	var balls: Array = snapshot
	if balls.size() != 16:
		_fail("match_started harus membawa 16 bola, diterima %d entri" % balls.size())
		return

	var cue := _cue_position(balls)
	if not bool(cue[0]):
		_fail("posisi awal bola cue tidak terbaca dari snapshot match_started: %s"
				% str(cue[2]))
		return
	_initial_cue_pos = cue[1]
	_has_initial_cue_pos = true
	print("PROBE_MATCH_STARTED jumlah_bola=%d cue_awal=%s"
			% [balls.size(), str(_initial_cue_pos)])

	if _role == "p2":
		if _illegal_sent:
			_fail("match_started diterima dua kali pada peran p2; tembakan ilegal sudah pernah dikirim")
			return
		# Tembakan ilegal yang disengaja: sekarang giliran P1 (break),
		# jadi server harus menolaknya. Parameternya sendiri sah
		# (arah kanan, speed 6.0) sehingga penolakan yang diuji murni
		# gerbang giliran server, bukan validasi parameter sesi.
		_illegal_sent = true
		_stage = "illegal_p2_menunggu_error_dan_shot_resolved"
		print("PROBE_P2_ILLEGAL_KIRIM alasan=bukan_giliran direction=%s speed=6.0 offset=%s"
				% [str(Vector2.RIGHT), str(Vector2.ZERO)])
		if not _client.has_method("send_shot"):
			_fail("MultiplayerClient tidak punya fungsi send_shot()")
			return
		_client.send_shot(Vector2.RIGHT, 6.0, Vector2.ZERO)
		print("PROBE_P2_ILLEGAL_TERKIRIM menunggu_server_error_lalu_shot_resolved_break_p1")
		return
	# Peran p1: bila runner memasang berkas tanda, tunggu sampai
	# penolakan ilegal P2 terkonfirmasi server_error di sisi P2,
	# supaya break ini tidak membalik giliran sebelum ilegal P2
	# sempat diproses server (lihat catatan header).
	if _signal_file != "" and not FileAccess.file_exists(_signal_file):
		_waiting_for_p2_illegal = true
		_stage = "menunggu_illegal_p2_terkonfirmasi_server"
		print("PROBE_P1_MENUNGGU_ILLEGAL_P2 berkas_tanda=%s" % _signal_file)
		return
	_send_break()


## Kirim break P1. Dipakai langsung dari match_started, atau dari
## _process sesudah penolakan ilegal P2 terkonfirmasi (berkas tanda).
func _send_break() -> void:
	if _finished:
		return
	if _shot_sent:
		_fail("match_started diterima dua kali; tembakan break sudah pernah dikirim")
		return
	_shot_sent = true
	_stage = "shot_resolved"
	print("PROBE_BREAK_KIRIM direction=%s speed=6.0 offset=%s"
			% [str(Vector2.RIGHT), str(Vector2.ZERO)])
	if not _client.has_method("send_shot"):
		_fail("MultiplayerClient tidak punya fungsi send_shot()")
		return
	_client.send_shot(Vector2.RIGHT, 6.0, Vector2.ZERO)
	print("PROBE_BREAK_TERKIRIM menunggu_shot_resolved")


## Validasi kunci opsional "replay_json" pada result shot_resolved.
## Mengembalikan "" bila replay valid ATAU kunci absen sama sekali
## (kompatibilitas mundur); mengembalikan alasan eksplisit bila kunci
## ada tetapi tidak memenuhi kontrak sprint recorder: harus String
## JSON object dengan format=="opencue-replay", actions/shots Array
## terisi >=1, dan final_state Dictionary tidak kosong. Bila absen,
## mencetak PROBE_REPLAY_ABSEN dan _replay_status="absen"; bila valid,
## mencetak PROBE_REPLAY_OK (tanpa mencetak isi replay) dan
## _replay_status="valid". Pemanggil wajib menggagalkan probe bila
## nilai kembaliannya tidak kosong.
func _check_replay_json(res: Dictionary) -> String:
	if not res.has("replay_json"):
		_replay_status = "absen"
		print("PROBE_REPLAY_ABSEN kunci replay_json tidak ada pada result shot_resolved (kompatibilitas mundur; probe tetap dapat sukses)")
		return ""
	var raw: Variant = res["replay_json"]
	if not (raw is String):
		_replay_status = "invalid"
		return "result shot_resolved membawa kunci 'replay_json' tetapi bukan String: %s" % typeof(raw)
	var replay_text := str(raw)
	if replay_text.strip_edges() == "":
		_replay_status = "invalid"
		return "kunci 'replay_json' pada result shot_resolved adalah String kosong, bukan JSON replay"
	var parsed: Variant = JSON.parse_string(replay_text)
	if parsed == null:
		_replay_status = "invalid"
		return "kunci 'replay_json' pada result shot_resolved gagal di-parse sebagai JSON (panjang=%d karakter)" % replay_text.length()
	if not (parsed is Dictionary):
		_replay_status = "invalid"
		return "JSON 'replay_json' bukan object/Dictionary di tingkat atas: %s" % typeof(parsed)
	var replay: Dictionary = parsed
	if str(replay.get("format", "")) != "opencue-replay":
		_replay_status = "invalid"
		return "replay_json format harus 'opencue-replay', diterima '%s' (kunci replay: %s)" % [str(replay.get("format", "<kosong>")), str(replay.keys())]
	var found_action_key := ""
	var found_action_count := 0
	var action_detail := ""
	for key in ["shots", "actions"]:
		if not replay.has(key):
			action_detail += "%s=<tidak ada> " % key
			continue
		var value: Variant = replay[key]
		if value is Array:
			action_detail += "%s=%d_entri " % [key, (value as Array).size()]
			if (value as Array).size() >= 1 and found_action_key == "":
				found_action_key = key
				found_action_count = (value as Array).size()
		else:
			action_detail += "%s=bukan_Array(%s) " % [key, typeof(value)]
	if found_action_key == "":
		_replay_status = "invalid"
		return "replay_json actions/shots harus terisi >=1 entri (detil: %s; kunci replay: %s)" % [action_detail.strip_edges(), str(replay.keys())]
	if not replay.has("final_state"):
		_replay_status = "invalid"
		return "replay_json tidak punya kunci 'final_state' (kunci replay: %s)" % str(replay.keys())
	var final_state: Variant = replay["final_state"]
	if not (final_state is Dictionary):
		_replay_status = "invalid"
		return "replay_json 'final_state' harus Dictionary, bukan %s" % typeof(final_state)
	if (final_state as Dictionary).is_empty():
		_replay_status = "invalid"
		return "replay_json 'final_state' ada tetapi Dictionary kosong setelah satu tembakan"
	_replay_status = "valid"
	print("PROBE_REPLAY_OK format=opencue-replay %s=%d_entri final_state_ada=true panjang_replay_json=%d" % [found_action_key, found_action_count, replay_text.length()])
	return ""


func _on_shot_resolved(snapshot, result, shooter) -> void:
	if _finished:
		return
	if not _has_initial_cue_pos:
		_fail("shot_resolved diterima sebelum snapshot awal match_started tercatat")
		return
	if int(shooter) != 1:
		_fail("shooter pada shot_resolved harus 1 (penembak break), diterima %s"
				% str(shooter))
		return
	if not (snapshot is Array):
		_fail("shot_resolved membawa snapshot bukan Array: %s" % typeof(snapshot))
		return
	var balls: Array = snapshot
	if balls.size() != 16:
		_fail("snapshot shot_resolved harus berisi 16 bola, diterima %d entri"
				% balls.size())
		return
	if not (result is Dictionary):
		_fail("result pada shot_resolved bukan Dictionary: %s" % typeof(result))
		return
	var res: Dictionary = result
	if not res.has("foul"):
		_fail("result shot_resolved tidak punya kunci 'foul' (kunci: %s)"
				% str(res.keys()))
		return
	if not res.has("next_player"):
		_fail("result shot_resolved tidak punya kunci 'next_player' (kunci: %s)"
				% str(res.keys()))
		return
	# Replay sprint recorder: bila result membawa replay_json String,
	# isinya wajib memenuhi kontrak opencue-replay (gagal -> probe
	# gagal eksplisit); bila kunci absen sama sekali, _check_replay_json
	# hanya mencetak PROBE_REPLAY_ABSEN dan probe tetap dapat sukses.
	var replay_error := _check_replay_json(res)
	if replay_error != "":
		_fail("replay_json pada shot_resolved tidak valid: %s" % replay_error)
		return

	var cue := _cue_position(balls)
	if not bool(cue[0]):
		_fail("posisi bola cue tidak terbaca dari snapshot shot_resolved: %s"
				% str(cue[2]))
		return
	var cue_final: Vector2 = cue[1]
	var moved := cue_final.distance_to(_initial_cue_pos)
	if moved <= 0.001:
		_fail("posisi bola cue tidak berubah setelah break (awal=%s akhir=%s jarak=%f); break tampaknya tidak terjadi di server" % [str(_initial_cue_pos), str(cue_final), moved])
		return

	if _role == "p2":
		if not _got_error:
			_fail("shot_resolved break P1 diterima sebelum server_error atas tembakan ilegal P2 (_got_error=false); penolakan tembakan ilegal belum terbukti")
			return
		print("PROBE_P2_ERROR_SEBELUM_SHOT_RESOLVED pesan_error=%s" % _last_server_error)
		# Sesudah shot_resolved sukses: coba reconnect bila token
		# memadai; bila tidak, nyatakan BLOCKED tetapi jalur inti
		# (illegal ditolak + break diterima) tetap exit 0.
		if _try_start_reconnect():
			return
		_stage = "selesai"
		_write_release_file()
		_succeed("PROBE_OK slot=%d jumlah_bola_awal=16 jumlah_bola_akhir=%d shooter=%s foul=%s next_player=%s cue_awal=%s cue_akhir=%s cue_bergeser=%f illegal_p2_ditolak=true got_error=true reconnect=BLOCKED alasan_blocked=%s replay_status=%s" % [_player, balls.size(), str(shooter), str(res.get("foul")), str(res.get("next_player")), str(_initial_cue_pos), str(cue_final), moved, _reconnect_blocked_reason, _replay_status])
		return

	if _role == "p1" and _release_file != "":
		# Tahan quit: tetap menempati slot 1 sampai reconnect P2
		# selesai (ditulis P2 ke berkas rilis), supaya join ulang P2
		# mengklaim slot 2 cadangannya lewat token, bukan slot 1.
		_holding_after_shot = true
		_pending_success_message = "PROBE_OK slot=%d jumlah_bola_awal=16 jumlah_bola_akhir=%d shooter=%s foul=%s next_player=%s cue_awal=%s cue_akhir=%s cue_bergeser=%f ditahan_untuk_reconnect_p2=true replay_status=%s" % [_player, balls.size(), str(shooter), str(res.get("foul")), str(res.get("next_player")), str(_initial_cue_pos), str(cue_final), moved, _replay_status]
		_stage = "tahan_p1_sampai_reconnect_p2_selesai"
		print("PROBE_P1_OK_TAHAN menunggu_reconnect_p2 berkas_rilis=%s" % _release_file)
		return

	_stage = "selesai"
	_succeed("PROBE_OK slot=%d jumlah_bola_awal=16 jumlah_bola_akhir=%d shooter=%s foul=%s next_player=%s cue_awal=%s cue_akhir=%s cue_bergeser=%f replay_status=%s" % [_player, balls.size(), str(shooter), str(res.get("foul")), str(res.get("next_player")), str(_initial_cue_pos), str(cue_final), moved, _replay_status])


## Mulai reconnect p2 bila infrastrukturnya memadai; bila tidak,
## catat alasannya di _reconnect_blocked_reason dan kembalikan false
## (probe lalu berhasil untuk jalur inti). Infrastruktur memadai
## berarti: sinyal match_state ada di klien, var reconnect_token
## ada, dan token dari slot_assigned (atau var itu) tidak kosong.
func _try_start_reconnect() -> bool:
	var blockers: Array[String] = []
	if not _has_match_state_signal:
		blockers.append("sinyal match_state tidak ada di MultiplayerClient")
	if not _has_token_var:
		blockers.append("var reconnect_token tidak ada di MultiplayerClient")
	if _token_text() == "":
		blockers.append("token slot tidak tersedia (slot_assigned tanpa token dan reconnect_token kosong)")
	if not blockers.is_empty():
		_reconnect_blocked_reason = "; ".join(blockers)
		print("PROBE_RECONNECT_BLOCKED alasan=%s" % _reconnect_blocked_reason)
		return false
	_reconnect_in_progress = true
	_reconnect_disconnect_wait = 1
	_reconnect_at_msec = Time.get_ticks_msec() + 500
	_stage = "reconnect_disconnect"
	print("PROBE_RECONNECT_MULAI token_ada=true reconnect_token_var=true sinyal_match_state=true")
	if _has_token_var:
		_client.set("reconnect_token", _slot_token if _slot_token != null else _token_text())
	_client.disconnect_client()
	print("PROBE_RECONNECT_DISCONNECT_TERKIRIM menunggu_jeda_lalu_connect_ulang")
	return true


## Sambung ulang setelah jeda disconnect (dipanggil dari _process).
func _do_reconnect_connect() -> void:
	if _finished:
		return
	var port := _probe_port()
	if port < 0:
		return
	_stage = "reconnect_connect"
	if not _apply_join_token("reconnect"):
		return
	if _has_token_var:
		_client.set("reconnect_token", _slot_token if _slot_token != null else _token_text())
	print("PROBE_RECONNECT_CONNECT address=127.0.0.1 port=%d" % port)
	if not _client.has_method("connect_to_server"):
		_fail("MultiplayerClient tidak punya fungsi connect_to_server() untuk reconnect")
		return
	var err: int = int(_client.connect_to_server("127.0.0.1", port))
	if err != OK:
		_fail("reconnect connect_to_server(127.0.0.1, %d) gagal dengan Error=%d" % [port, err])
		return
	_stage = "reconnect_menunggu_match_state"
	print("PROBE_RECONNECT_CONNECT_OK menunggu_match_state")


## Penerima sinyal match_state klien. Hanya bermakna pada reconnect
## p2: muatannya harus snapshot state berisi tepat 16 bola.
func _on_match_state(state = null) -> void:
	if _finished:
		return
	if not _reconnect_in_progress:
		print("PROBE_MATCH_STATE_TAK_TERDUGA di luar tahap reconnect (diabaikan)")
		return
	var balls := _extract_balls(state)
	if balls.size() != 16:
		var detail := "tipe=%s" % typeof(state)
		if state is Dictionary:
			detail += " kunci=%s" % str((state as Dictionary).keys())
		_fail("match_state reconnect harus berisi 16 bola, terbaca %d (%s)" % [balls.size(), detail])
		return
	var cue_state := _cue_position(balls)
	var cue_state_text := str(cue_state[1]) if bool(cue_state[0]) else "tak_terbaca"
	var version_text := "?"
	var shot_index_text := "?"
	if state is Dictionary:
		var state_dict: Dictionary = state
		version_text = str(state_dict.get("version", "?"))
		shot_index_text = str(state_dict.get("shot_index", "?"))
	# cue/version/shot_index dicatat sebagai diagnostik isi state
	# (bukan syarat lulus tambahan selain 16 bola di atas).
	print("PROBE_RECONNECT_MATCH_STATE jumlah_bola=%d cue=%s version=%s shot_index=%s" % [balls.size(), cue_state_text, version_text, shot_index_text])
	_stage = "selesai"
	_write_release_file()
	_succeed("PROBE_OK slot=%d illegal_p2_ditolak=true got_error=true reconnect=match_state jumlah_bola_match_state=%d cue_match_state=%s version_match_state=%s shot_index_match_state=%s replay_status=%s" % [_player, balls.size(), cue_state_text, version_text, shot_index_text, _replay_status])


func _on_place_resolved(ok, error, _snapshot) -> void:
	if _finished:
		return
	if not bool(ok):
		_fail("place_resolved dengan ok=false: error=%s (probe break tidak memakai jalur place; ini sinyal kesalahan dari server)" % str(error))
		return
	# Jalur place tidak termasuk alur probe break; respons sukses diabaikan
	# tanpa menggagalkan probe, tetapi dicatat apa adanya.
	print("PROBE_PLACE_RESOLVED_OK tak_terduga error=%s (jalur place di luar cakupan probe break)" % str(error))


func _on_opponent_gone() -> void:
	if _finished:
		return
	if _reconnect_in_progress:
		# Lawan (P1) boleh keluar sesudah shot_resolved sukses; itu
		# bukan kegagalan reconnect yang sedang berjalan.
		print("PROBE_RECONNECT_OPPONENT_GONE (dicatat, reconnect tetap menunggu match_state)")
		return
	if _holding_after_shot:
		# P2 putus disengaja untuk reconnect; server memberitahu P1
		# lewat opponent_left. P1 tetap ditahan menempati slot 1.
		print("PROBE_P1_OPPONENT_GONE_SAAT_TAHAN (dicatat, tetap menunggu rilis reconnect p2)")
		return
	if _role == "bad":
		# Bad belum pernah mendapat slot>0; terminal apa pun sebelum
		# slot berarti ia tidak pernah termasuk pertandingan — itu
		# persis kriteria penolakan probe bad (balapan broadcast
		# opponent_left dari putusnya P2 untuk reconnect tidak boleh
		# menggagalkan bad yang belum terdaftar).
		_stage = "selesai_bad"
		_succeed("PROBE_BAD_OK alasan=token_assignment_ditolak_opponent_gone_tanpa_slot mode_assignment=%s" % str(_assignment_mode))
		return
	_fail("opponent_gone diterima sebelum probe selesai")


func _on_server_error(message) -> void:
	if _finished:
		return
	var msg := str(message)
	_last_server_error = msg
	if _role == "bad":
		print("PROBE_BAD_SERVER_ERROR pesan=%s mode_assignment=%s" % [msg, str(_assignment_mode)])
		if _assignment_mode:
			# Token salah pada mode assignment: penolakan server
			# dalam bentuk server_error apa pun adalah sukses,
			# asalkan tanpa slot>0 (jalur slot>0 gagal di
			# _on_slot_assigned). Dibedakan dari kriteria lobby
			# penuh bad lama di bawah.
			_stage = "selesai_bad"
			_succeed("PROBE_BAD_OK alasan=token_assignment_ditolak_server_error pesan=%s" % msg)
			return
		if _is_lobby_rejection_message(msg):
			_stage = "selesai_bad"
			_succeed("PROBE_BAD_OK alasan=server_error_lobby_penuh pesan=%s" % msg)
			return
		_fail("bad menerima server_error yang bukan penolakan lobby penuh: %s" % msg)
		return
	if _reconnect_in_progress:
		print("PROBE_RECONNECT_SERVER_ERROR pesan=%s (tetap menunggu match_state sampai timeout)" % msg)
		return
	if _role == "p2" and _illegal_sent and not _got_error:
		# Error lokal "tidak dikirim" berarti tembakan ilegal tidak
		# pernah sampai ke server; itu bukan bukti penolakan server.
		if msg.contains("tidak dikirim") or msg.contains("belum terhubung"):
			_fail("tembakan ilegal p2 tidak terkirim ke server (error lokal): %s" % msg)
			return
		_got_error = true
		_stage = "menunggu_shot_resolved_setelah_illegal_ditolak"
		print("PROBE_P2_ERROR_DITERIMA pesan=%s" % msg)
		_write_signal_file()
		return
	if _role == "p2" and _illegal_sent and _got_error:
		# Error tambahan sesudah penolakan ilegal pertama dan sebelum
		# shot_resolved: catat, jangan gagalkan.
		print("PROBE_P2_ERROR_TAMBAHAN pesan=%s (diabaikan, menunggu shot_resolved)" % msg)
		return
	_fail("server_error: %s" % msg)


## Mengambil posisi bola cue (id 0) dari satu entri snapshot.
##
## Mengembalikan [ditemukan: bool, posisi: Vector2, detail: String].
## Format utama mengikuti snapshot jaringan server: Dictionary dengan
## kunci id ("id"/"ball_id"/"number") dan posisi ("p" dari
## snapshot_balls_data(), "position"/"pos"; Vector2 atau Array [x, y]).
## Bentuk entri Array [id, x, y, ...] dan
## objek berproperti id/position ditoleransi agar probe tidak bergantung
## pada satu ejaan kunci, selama id cue tetap 0.
func _cue_position(snapshot: Array) -> Array:
	for entry in snapshot:
		var ball_id := -9999
		var pos_raw: Variant = null
		var has_pos := false
		var detail := ""

		if entry is Dictionary:
			var d: Dictionary = entry
			if d.has("id"):
				ball_id = int(d["id"])
			elif d.has("ball_id"):
				ball_id = int(d["ball_id"])
			elif d.has("number"):
				ball_id = int(d["number"])
			detail = "kunci_entri=%s" % str(d.keys())
			for key in ["p", "position", "pos"]:
				if d.has(key):
					pos_raw = d[key]
					has_pos = true
					break
		elif entry is Array:
			var a: Array = entry
			if a.size() < 3:
				continue
			ball_id = int(a[0])
			pos_raw = [float(a[1]), float(a[2])]
			has_pos = true
			detail = "entri_array=%s" % str(a)
		elif entry is Object:
			var o: Object = entry
			var id_value: Variant = o.get("id")
			if id_value == null:
				id_value = o.get("ball_id")
			if id_value == null:
				continue
			ball_id = int(id_value)
			pos_raw = o.get("position")
			has_pos = pos_raw != null
			detail = "entri_objek=%s" % str(o.get_class())
		else:
			continue

		if ball_id != 0:
			continue
		if not has_pos:
			return [false, Vector2.ZERO,
					"entri bola cue (id 0) tanpa posisi terbaca (%s)" % detail]
		if pos_raw is Vector2:
			return [true, pos_raw, ""]
		if pos_raw is Array:
			var p: Array = pos_raw
			if p.size() == 2:
				return [true, Vector2(float(p[0]), float(p[1])), ""]
			return [false, Vector2.ZERO,
					"posisi bola cue berbentuk Array tak dikenal (%s)" % detail]
		return [false, Vector2.ZERO,
				"posisi bola cue bertipe tak dikenal %s (%s)"
				% [str(typeof(pos_raw)), detail]]

	return [false, Vector2.ZERO,
			"tidak ada entri bola cue id 0 dalam %d entri" % snapshot.size()]
