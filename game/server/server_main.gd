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
##   C->S reliable: client_hello(),
##     submit_shot_rpc(dir_x, dir_y, speed, off_x, off_y),
##     place_cue_rpc(x, y)
##   S->C reliable: slot_assigned(player)  # 0 = lobby penuh/ditolak
##     match_started(snapshot_json),
##     shot_result(snapshot_json, result_json, shooter),
##     place_result(ok, error, snapshot_json), opponent_left(),
##     error_notice(message)  # tambahan: semua penolakan pra-sesi
## Snapshot JSON adalah JSON.stringify(session.snapshot_balls_data()).
##
## Keterbatasan yang disengaja: satu MatchSession global untuk satu
## pertandingan saja (tanpa antrean/matchmaking/reconnect/pemisahan
## banyak ruangan), dan penolakan peer berlebih memakai
## disconnect_peer segera setelah slot_assigned(0) dikirim, sehingga
## pesan itu best-effort (bisa tidak sempat terkirim sebelum peer
## diputus). Backend Go tidak terlibat di sini dan tidak boleh
## mensimulasikan bola; simulasi hanya di proses server ini.

var lobby: Lobby
var session: MatchSession

var _started: bool = false
var _port: int = 7000


func _ready() -> void:
	lobby = Lobby.new()
	session = MatchSession.new()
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


func _snapshot_json() -> String:
	if session == null:
		return "[]"
	return JSON.stringify(session.snapshot_balls_data())


func _on_peer_connected(peer_id: int) -> void:
	var slot := lobby.join(peer_id)
	if slot == 0:
		rpc_id(peer_id, "slot_assigned", 0)
		# Keterbatasan: disconnect segera setelah rpc di atas,
		# jadi slot_assigned(0) bersifat best-effort.
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)
		return
	rpc_id(peer_id, "slot_assigned", slot)
	if lobby.both_connected() and not _started:
		session.reset_match()
		_started = true
		rpc("match_started", _snapshot_json())


func _on_peer_disconnected(peer_id: int) -> void:
	var slot_before := lobby.player_of(peer_id)
	lobby.leave(peer_id)
	# Peer yang ditolak lobby (tanpa slot) tidak mengganggu
	# pertandingan yang sedang berjalan saat ia diputus.
	if slot_before == 0 or not _started:
		return
	_started = false
	rpc("opponent_left")
	session.reset_match()
	# Slot pemain yang tersisa dipertahankan; pertandingan baru
	# dimulai lagi (reset + match_started) begitu lawan baru join
	# dan lobby penuh kembali.


## --- RPC C->S (client memanggil server) ---

@rpc("any_peer", "reliable")
func client_hello() -> void:
	# Slot sudah ditentukan saat peer_connected; hello tidak wajib
	# mengubah state apa pun di lobby loopback ini.
	pass


@rpc("any_peer", "reliable")
func submit_shot_rpc(dir_x: float, dir_y: float, speed: float,
		off_x: float, off_y: float) -> void:
	var sender_id := multiplayer.get_remote_sender_id()
	var check := _check_can_act(sender_id)
	if not bool(check["ok"]):
		rpc_id(sender_id, "error_notice", str(check["error"]))
		return
	var shooter_slot := int(check["slot"])
	var result := session.submit_shot({
		"direction": Vector2(dir_x, dir_y),
		"speed": speed,
		"strike_offset": Vector2(off_x, off_y),
	})
	if bool(result.get("ok", false)):
		# Kontrak klien: result_json adalah hasil rules (bukan amplop
		# sesi) ditambah config_version sesi untuk record replay.
		var rules_result: Variant = result.get("result", result)
		var payload: Dictionary = {}
		if rules_result is Dictionary:
			payload = (rules_result as Dictionary).duplicate()
		payload["config_version"] = MatchSession.CONFIG_VERSION
		rpc("shot_result", _snapshot_json(), JSON.stringify(payload),
			shooter_slot)
	else:
		rpc_id(sender_id, "error_notice",
			str(result.get("error", "Tembakan ditolak.")))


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
	var result := session.place_cue_ball(Vector2(x, y))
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
func slot_assigned(player: int) -> void:
	pass


@rpc("authority", "reliable")
func match_started(snapshot_json: String) -> void:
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
