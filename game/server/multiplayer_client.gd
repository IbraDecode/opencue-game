class_name MultiplayerClient
extends Node
## Klien multiplayer loopback Phase 5 (satu pertandingan, dua pemain).
##
## Kelas ini hanya lapisan jaringan klien: membuat peer ENet,
## mengirim parameter tembakan/penempatan ke server, dan meneruskan
## hasil dari server sebagai sinyal. Ia TIDAK mensimulasikan bola,
## tidak mengevaluasi rules, dan tidak menentukan hasil pertandingan
## (server-authoritative, lihat docs/06-MULTIPLAYER.md). Satu proses
## hanya boleh memakai satu peer multiplayer global; proses probe
## QA terpisah memakai kelas ini di prosesnya sendiri.
##
## Protokol RPC (dikunci bersama server_main.gd):
##   C->S reliable: client_hello(token), submit_shot_rpc(dir_x, dir_y,
##     speed, off_x, off_y), place_cue_rpc(x, y)
##   S->C reliable: slot_assigned(player, token),
##     match_started(snapshot_json),
##     shot_result(snapshot_json, result_json, shooter),
##     place_result(ok, error, snapshot_json), opponent_left(),
##     match_state(state_json), error_notice(message)
## Snapshot JSON adalah array 16 dict
## {"id", "p": [x, y], "v": [x, y], "s": [sx, sy, sz], "a", "pocketed"}.
## match_state adalah snapshot state v2 JSON dari server (kunci
## antara lain version/config_version/shot_index/current_player/
## groups_assigned/group_of/rules_pocketed/game_over/winner/
## ball_in_hand_pending/next_is_break/balls) untuk sinkronisasi
## ulang saat reconnect; token dari slot_assigned disimpan di
## reconnect_token dan dikirim lagi lewat client_hello(token).
## Bila pemanggil mengisi join_token (token gabung per-pemain dari
## assignment backend) sebelum connect, join_token itulah yang
## dikirim lewat client_hello dan menentukan slot di server mode
## assignment; reconnect_token hanya dipakai bila join_token kosong.
##
## CATATAN NAMA SINYAL/RPC: slot_assigned, match_started, dan
## match_state adalah nama fungsi penerima RPC persis seperti
## protokol, sekaligus diminta sebagai nama sinyal. GDScript
## menolak fungsi dan sinyal deklaratif dengan nama sama dalam
## satu kelas, jadi ketiga sinyal itu didaftarkan sebagai user
## signal lewat add_user_signal() di _init() dan di-emit lewat
## emit_signal(). Pemanggil menghubungkan ketiganya dengan
## bentuk string:
##   client.connect("slot_assigned", _on_slot_assigned)
##   client.connect("match_started", _on_match_started)
##   client.connect("match_state", _on_match_state)
## Bentuk properti client.slot_assigned.connect(...) TIDAK bekerja
## karena nama itu ter-resolve ke fungsi RPC-nya. Sinyal lain
## (connected_to_server, disconnected_from_server, shot_resolved,
## place_resolved, opponent_gone, server_error) adalah sinyal
## deklaratif biasa dan boleh memakai bentuk properti .connect().
##
## CATATAN PATH RPC: Server memanggil RPC dari node root
## server_main.tscn bernama "ServerMain" (path /root/ServerMain),
## dan Godot mencocokkan RPC berdasarkan path relatif terhadap
## multiplayer.root_path. Agar klien tetap bekerja walau node ini
## menjadi anak node lain (mis. anak playable_game atau anak root
## scene probe QA), _enter_tree() mengganti nama node ini menjadi
## "ServerMain" dan mengatur multiplayer.root_path ke path
## induknya, sehingga path relatif node ini selalu "ServerMain" di
## kedua sisi. Node ini tidak boleh dicari lewat nama aslinya
## sesudah masuk tree, dan satu proses hanya boleh memiliki satu
## instance kelas ini di dalam tree.

## Sinyal deklaratif biasa (lihat catatan nama di atas soal
## slot_assigned, match_started, dan match_state yang menjadi
## user signal).
signal connected_to_server
signal disconnected_from_server
signal shot_resolved(snapshot: Array, result: Dictionary, shooter: int)
signal place_resolved(ok: bool, error: String, snapshot: Array)
signal opponent_gone
signal server_error(message: String)

## Nama node root server_main.tscn; path RPC relatif server adalah
## nama ini, jadi node klien wajib memakai nama yang sama.
const SERVER_NODE_NAME := "ServerMain"

## Slot pemain dari server (1/2), 0 bila belum mendapat slot atau
## ditolak. Diperbarui oleh RPC slot_assigned() dan dibersihkan
## oleh disconnect_client(); pemanggil juga bisa memakai sinyal
## slot_assigned untuk mengetahuinya.
var my_player: int = 0

## Token reconnect dari RPC slot_assigned(player, token) terbaru.
## Kosong sampai server memberi slot; dikirim ulang ke server
## lewat client_hello(token) saat terhubung (termasuk percobaan
## reconnect). Sengaja TIDAK dibersihkan disconnect_client() agar
## reconnect dalam proses yang sama tetap dapat memakainya;
## persistensi antar-proses adalah tanggung jawab pemanggil
## (playable_game.gd menyimpan token ini ke ConfigFile user://).
var reconnect_token: String = ""

## Token gabung (join token) per-pemain dari assignment backend.
## Diisi pemanggil sebelum connect_to_server(); bila non-empty,
## nilai inilah yang dikirim lewat client_hello(token) saat
## terhubung sehingga slot ditentukan token oleh server (bukan
## urutan connect), dan reconnect_token diabaikan untuk hello
## tersebut. Bila kosong, client_hello memakai reconnect_token
## seperti perilaku semula. Token pada argumen RPC
## slot_assigned(player, token) adalah token reconnect lobby dan
## hanya disimpan ke reconnect_token; join_token TIDAK pernah
## ditimpa dari sana.
var join_token: String = ""


func _init() -> void:
	# User signal bernama persis slot_assigned/match_started/
	# match_state karena nama itu tidak bisa menjadi sinyal
	# deklaratif (bentrok dengan fungsi penerima RPC di bawah).
	add_user_signal("slot_assigned", [
		{"name": "player", "type": TYPE_INT},
	])
	add_user_signal("match_started", [
		{"name": "snapshot", "type": TYPE_ARRAY},
	])
	add_user_signal("match_state", [
		{"name": "state", "type": TYPE_DICTIONARY},
	])


func _enter_tree() -> void:
	# Samakan path RPC relatif dengan sisi server (lihat catatan
	# path di header kelas), lalu arahkan root_path multiplayer ke
	# induk agar lookup path "ServerMain" menemukan node ini.
	if name != SERVER_NODE_NAME:
		name = SERVER_NODE_NAME
	_apply_root_path()


## Arahkan multiplayer.root_path ke induk node ini supaya path
## relatif RPC node ini adalah "ServerMain", sama seperti path
## relatif node root server_main di sisi server.
func _apply_root_path() -> void:
	if not is_inside_tree():
		return
	var parent := get_parent()
	if parent == null:
		return
	multiplayer.root_path = parent.get_path()


## Buat peer klien ENet ke server di address:port, pasang sebagai
## multiplayer_peer global proses ini, dan hubungkan sinyal
## multiplayer connected/disconnected. Saat benar-benar terhubung,
## _on_connected_to_server memanggil client_hello ke peer 1.
## Mengembalikan Error dari create_client (OK bila peer dibuat;
## koneksi jaringan sendiri selesai asinkron setelahnya).
func connect_to_server(address: String = "127.0.0.1",
		port: int = 7000) -> int:
	_apply_root_path()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		server_error.emit("Gagal membuat peer klien ENet (error %d)."
			% err)
		return err
	multiplayer.multiplayer_peer = peer
	if not multiplayer.connected_to_server.is_connected(
			_on_connected_to_server):
		multiplayer.connected_to_server.connect(_on_connected_to_server)
	# Nama sinyal SceneMultiplayer untuk "server terputus" adalah
	# server_disconnected (bukan disconnected_from_server).
	if not multiplayer.server_disconnected.is_connected(
			_on_disconnected_from_server):
		multiplayer.server_disconnected.connect(
			_on_disconnected_from_server)
	if not multiplayer.connection_failed.is_connected(
			_on_connection_failed):
		multiplayer.connection_failed.connect(_on_connection_failed)
	return err


## Kirim parameter tembakan ke server (peer 1). Client tidak pernah
## menentukan hasil: server memvalidasi dan mensimulasikan, lalu
## membroadcast shot_result ke kedua klien.
func send_shot(direction: Vector2, speed: float, offset: Vector2) -> void:
	if not _is_connected():
		server_error.emit(
			"Tembakan tidak dikirim: belum terhubung ke server.")
		return
	rpc_id(1, "submit_shot_rpc", direction.x, direction.y, speed,
		offset.x, offset.y)


## Kirim permintaan penempatan bola cue saat ball-in-hand ke server.
func send_place(pos: Vector2) -> void:
	if not _is_connected():
		server_error.emit(
			"Penempatan tidak dikirim: belum terhubung ke server.")
		return
	rpc_id(1, "place_cue_rpc", pos.x, pos.y)


## Putuskan peer klien. Peer yang sudah ditutup dibiarkan terpasang
## sesaat agar sinyal disconnected_from_server masih bisa tiba;
## connect_to_server berikutnya menggantinya dengan peer baru.
func disconnect_client() -> void:
	my_player = 0
	var peer := multiplayer.multiplayer_peer
	if peer != null:
		peer.close()


func _is_connected() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and peer.get_connection_status() \
		== MultiplayerPeer.CONNECTION_CONNECTED


func _on_connected_to_server() -> void:
	connected_to_server.emit()
	# Prioritas hello: join_token assignment bila terisi,
	# selainnya reconnect_token (perilaku lama).
	var hello_token := join_token if join_token != "" else reconnect_token
	rpc_id(1, "client_hello", hello_token)


func _on_disconnected_from_server() -> void:
	disconnected_from_server.emit()


func _on_connection_failed() -> void:
	server_error.emit(
		"Gagal terhubung ke server multiplayer. Pastikan server "
		+ "loopback berjalan (godot --headless --path game "
		+ "res://server/server_main.tscn).")
	disconnected_from_server.emit()


## Parse JSON dari server secara aman. Mengembalikan data JSON,
## atau null (dan mengeluarkan server_error) bila gagal parse.
func _parse_json(text: String, konteks: String) -> Variant:
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		server_error.emit("JSON %s dari server tidak sah: %s"
			% [konteks, json.get_error_message()])
		return null
	return json.data


## --- RPC C->S (stub protokol; badan tidak dijalankan lokal karena
## mode call_remote bawaan anotasi, server yang mengeksekusi) ---

@rpc("any_peer", "reliable")
func client_hello(token: String) -> void:
	pass


@rpc("any_peer", "reliable")
func submit_shot_rpc(dir_x: float, dir_y: float, speed: float,
		off_x: float, off_y: float) -> void:
	pass


@rpc("any_peer", "reliable")
func place_cue_rpc(x: float, y: float) -> void:
	pass


## --- RPC S->C (callback persis protokol; hanya server authority
## yang boleh memanggilnya) ---

@rpc("authority", "reliable")
func slot_assigned(player: int, token: String) -> void:
	if player == 0:
		# Lobby penuh/ditolak: beritahu pemanggil lalu putus.
		server_error.emit(
			"Lobby penuh: koneksi ditolak server (slot 0).")
		disconnect_client()
		return
	my_player = player
	# Simpan token reconnect untuk client_hello berikutnya.
	# Sinyal slot_assigned tetap satu argumen (player) seperti
	# semula; pemanggil membaca token lewat reconnect_token.
	# Token argumen ini adalah token reconnect lobby; JANGAN
	# timpa join_token assignment dari sini.
	reconnect_token = token
	emit_signal("slot_assigned", player)


@rpc("authority", "reliable")
func match_started(snapshot_json: String) -> void:
	var parsed: Variant = _parse_json(snapshot_json, "match_started")
	if not (parsed is Array):
		if parsed != null:
			server_error.emit(
				"Snapshot match_started dari server bukan array.")
		return
	emit_signal("match_started", parsed)


@rpc("authority", "reliable")
func match_state(state_json: String) -> void:
	var parsed: Variant = _parse_json(state_json, "match_state")
	if parsed == null:
		# Gagal parse: _parse_json sudah mengeluarkan server_error.
		return
	if not (parsed is Dictionary):
		server_error.emit(
			"State match_state dari server bukan dictionary.")
		return
	# Sinyal match_state adalah user signal (namanya sama dengan
	# fungsi RPC ini, lihat _init), jadi di-emit lewat emit_signal.
	emit_signal("match_state", parsed)


@rpc("authority", "reliable")
func shot_result(snapshot_json: String, result_json: String,
		shooter: int) -> void:
	var snapshot: Variant = _parse_json(snapshot_json, "shot_result")
	var result: Variant = _parse_json(result_json, "shot_result")
	if not (snapshot is Array):
		if snapshot != null:
			server_error.emit(
				"Snapshot shot_result dari server bukan array.")
		return
	if not (result is Dictionary):
		if result != null:
			server_error.emit(
				"Hasil shot_result dari server bukan dictionary.")
		return
	shot_resolved.emit(snapshot, result, shooter)


@rpc("authority", "reliable")
func place_result(ok: bool, error: String, snapshot_json: String) -> void:
	var parsed: Variant = _parse_json(snapshot_json, "place_result")
	var snapshot: Array = []
	if parsed is Array:
		snapshot = parsed
	elif ok:
		# Penempatan diterima server tetapi snapshotnya tidak
		# terpakai; jangan laporkan sukses tanpa snapshot.
		if parsed != null:
			server_error.emit(
				"Snapshot place_result dari server bukan array.")
		return
	place_resolved.emit(ok, error, snapshot)


@rpc("authority", "reliable")
func opponent_left() -> void:
	opponent_gone.emit()


@rpc("authority", "reliable")
func error_notice(message: String) -> void:
	server_error.emit(message)
