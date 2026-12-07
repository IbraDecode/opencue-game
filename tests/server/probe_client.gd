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
## Peran p2 (OPENCUE_ROLE=p2): slot harus 2, match_started dicatat lalu
## menunggu shot_resolved broadcast yang sama tanpa menembak.
## Lihat tools/run-loopback-test.sh.
##
## Keterbatasan yang disengaja: jalur place/disconnect tidak dicakup
## probe ini. Peran p2 bersifat pasif (tidak menembak).

var _client: MultiplayerClient
var _stage: String = "mulai"
var _frames: int = 0
var _finished: bool = false
var _player: int = -1
var _has_initial_cue_pos: bool = false
var _initial_cue_pos: Vector2 = Vector2.ZERO
var _shot_sent: bool = false
var _role: String = "p1"
var _expected_slot: int = 1


func _ready() -> void:
	_role = OS.get_environment("OPENCUE_ROLE").strip_edges()
	if _role == "p2":
		_expected_slot = 2
	elif _role == "" or _role == "p1":
		_role = "p1"
	else:
		_fail("OPENCUE_ROLE tidak sah: '%s' (harap p1 atau p2)" % _role)
		return
	print("PROBE_MULAI tahap=%s peran=%s slot_diharapkan=%d" % [_stage, _role, _expected_slot])

	_client = MultiplayerClient.new()
	add_child(_client)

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
	# Timeout mandiri: >3600 frame proses (~60 detik pada 60 fps) tanpa
	# penyelesaian berarti tahap yang sedang ditunggu tidak pernah tiba.
	if _frames > 3600:
		print("PROBE_TIMEOUT tahap=%s frame=%d slot=%d" % [_stage, _frames, _player])
		_fail("timeout mandiri: 3600 frame terlampaui pada tahap '%s' (slot=%d, tembakan_terkirim=%s)" % [_stage, _player, str(_shot_sent)])


func _probe_port() -> int:
	var raw := OS.get_environment("OPENCUE_PORT").strip_edges()
	if raw == "":
		return 17000
	var port := int(raw)
	if port <= 0 or port > 65535:
		_fail("nilai OPENCUE_PORT tidak sah: '%s'" % raw)
		return -1
	return port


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
	return ok


func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	print("PROBE_GAGAL tahap=%s alasan=%s" % [_stage, reason])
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
	_stage = "slot_assigned"
	print("PROBE_CONNECTED tahap=terhubung menunggu_slot")


func _on_disconnected_from_server() -> void:
	if _finished:
		return
	_fail("disconnected_from_server diterima sebelum probe selesai")


func _on_slot_assigned(player) -> void:
	if _finished:
		return
	var slot := int(player)
	print("PROBE_SLOT player=%s my_player=%s"
			% [str(player), str(_client.get("my_player"))])
	if slot != _expected_slot:
		_fail("slot_assigned harus %d untuk peran %s, diterima %s"
				% [_expected_slot, _role, str(player)])
		return
	_player = slot
	_stage = "match_started"
	print("PROBE_SLOT_OK player=%d menunggu_match_started" % slot)


func _on_match_started(snapshot) -> void:
	if _finished:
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
		_stage = "shot_resolved"
		print("PROBE_P2_MENUNGGU_SHOT_RESOLVED")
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

	_stage = "selesai"
	_succeed("PROBE_OK slot=%d jumlah_bola_awal=16 jumlah_bola_akhir=%d shooter=%s foul=%s next_player=%s cue_awal=%s cue_akhir=%s cue_bergeser=%f" % [_player, balls.size(), str(shooter), str(res.get("foul")), str(res.get("next_player")), str(_initial_cue_pos), str(cue_final), moved])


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
	_fail("opponent_gone diterima sebelum probe selesai")


func _on_server_error(message) -> void:
	_fail("server_error: %s" % str(message))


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
