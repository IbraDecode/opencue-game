extends Node
## Probe integrasi BackendClient melawan backend HTTP hidup (Phase 6).
##
## Alur yang diuji terhadap kontrak API /api/v1:
##   register A -> fetch_me cocok email -> update_display_name ->
##   register B (instance BackendClient kedua) -> A queue "ranked" ->
##   B queue "ranked" -> A poll status (maks 20x, jeda 0,5 detik)
##   sampai matched dan match_id A sama seperti B ->
##   A report_result(match_id, winner=A) ->
##   fetch_rankings: A ada di daftar dan rating A > 1000 (menang ranked
##   pertama dari rating awal 1000; K=32 melawan 1000 yang seimbang
##   memberi +16, jadi 1016 bila server memang memakai aturan itu).
## Sukses mencetak "PROBE_BACKEND_OK ..." lalu quit(0); kegagalan apa
## pun mencetak alasan lalu quit(1). Token dan password TIDAK pernah
## dicetak.
##
## Base URL dari env OPENCUE_BACKEND_URL (default http://127.0.0.1:8080).
## Suffix email/username unik dari Time (detik unix) agar probe dapat
## diulang pada database yang sama tanpa tabrakan akun lama.
##
## Timeout global mandiri memakai frame counter di _process seperti
## probe server (tests/server/probe_client.gd): >3600 frame tanpa
## selesai berarti tahap yang sedang ditunggu tidak pernah tiba.
## Engine.max_fps dipasang 60 di _ready agar counter frame itu setara
## kasar 60 detik apa pun laju iterasi headless.
##
## Pola async GDScript: _run() adalah coroutine yang dipanggil tanpa
## await dari _ready; di dalamnya setiap metode BackendClient
## DIPANGGIL DENGAN await (klien sudah awaitable), bukan menunggu
## sinyal request_completed secara manual. Sesudah setiap await,
## _finished diperiksa agar kegagalan/timeout di tengah jalan tidak
## melanjutkan tahap berikutnya.

var _stage: String = "mulai"
var _frames: int = 0
var _finished: bool = false
var _client_a: BackendClient
var _client_b: BackendClient


func _ready() -> void:
	Engine.max_fps = 60
	_run()


func _process(_delta: float) -> void:
	if _finished:
		return
	_frames += 1
	# Timeout mandiri: >3600 frame proses (~60 detik pada 60 fps)
	# tanpa penyelesaian berarti tahap yang sedang ditunggu tidak
	# pernah tiba (mis. server tidak membalas sama sekali).
	if _frames > 3600:
		print("PROBE_BACKEND_TIMEOUT tahap=%s frame=%d" % [_stage, _frames])
		_fail("timeout mandiri: 3600 frame terlampaui pada tahap '%s'"
			% _stage)


func _run() -> void:
	var base_url := OS.get_environment("OPENCUE_BACKEND_URL").strip_edges()
	if base_url == "":
		base_url = "http://127.0.0.1:8080"
	print("PROBE_BACKEND_MULAI base_url=%s" % base_url)

	var suffix := str(int(Time.get_unix_time_from_system()))
	var email_a := "probe_a_%s@example.com" % suffix
	var username_a := "probe_a_%s" % suffix
	var email_b := "probe_b_%s@example.com" % suffix
	var username_b := "probe_b_%s" % suffix
	var password := "password-probe-%s" % suffix
	var display_name_a := "probe_a_updated_%s" % suffix

	_stage = "buat_klien_a_dan_register_a"
	_client_a = BackendClient.new()
	_client_a.configure(base_url)
	add_child(_client_a)
	var res_a: Dictionary = await _client_a.register(
		email_a, username_a, password)
	if _finished:
		return
	if not _require_ok(res_a, "register A"):
		return
	var data_a := _data_dict(res_a)
	if str(data_a.get("token", "")) == "" or _client_a.token == "":
		_fail("register A membalas ok tetapi token kosong "
			+ "(token di respons dan di klien harus terisi)")
		return
	if _client_a.player_id <= 0:
		_fail("register A membalas ok tetapi player_id klien <= 0 "
			+ "(terbaca %d)" % _client_a.player_id)
		return
	var player_a_id := _client_a.player_id
	print("PROBE_BACKEND_REGISTER_A_OK id=%d" % player_a_id)

	_stage = "fetch_me_a"
	var res_me: Dictionary = await _client_a.fetch_me()
	if _finished:
		return
	if not _require_ok(res_me, "fetch_me A"):
		return
	var me := _player_dict(_data_dict(res_me))
	if str(me.get("email", "")) != email_a:
		_fail("fetch_me A: email tidak cocok (diharapkan %s, diterima %s, kunci=%s)"
			% [email_a, str(me.get("email", "")), str(me.keys())])
		return
	if _int_value(me.get("id", 0)) != player_a_id:
		_fail("fetch_me A: id tidak cocok (klien %d, fetch_me %s)"
			% [player_a_id, str(me.get("id", "?"))])
		return
	print("PROBE_BACKEND_FETCH_ME_OK id=%d" % player_a_id)

	_stage = "update_display_name_a"
	var res_upd: Dictionary = await _client_a.update_display_name(display_name_a)
	if _finished:
		return
	if not _require_ok(res_upd, "update_display_name A"):
		return
	var updated := _player_dict(_data_dict(res_upd))
	if str(updated.get("display_name", "")) != display_name_a:
		_fail("update_display_name A: display_name tidak berubah "
			+ "(diharapkan %s, diterima %s, kunci=%s)"
			% [display_name_a, str(updated.get("display_name", "")),
				str(updated.keys())])
		return
	print("PROBE_BACKEND_UPDATE_DISPLAY_NAME_OK id=%d" % player_a_id)

	_stage = "register_b"
	_client_b = BackendClient.new()
	_client_b.configure(base_url)
	add_child(_client_b)
	var res_b: Dictionary = await _client_b.register(
		email_b, username_b, password)
	if _finished:
		return
	if not _require_ok(res_b, "register B"):
		return
	var data_b := _data_dict(res_b)
	if str(data_b.get("token", "")) == "" or _client_b.token == "":
		_fail("register B membalas ok tetapi token kosong "
			+ "(token di respons dan di klien harus terisi)")
		return
	if _client_b.player_id <= 0:
		_fail("register B membalas ok tetapi player_id klien <= 0 "
			+ "(terbaca %d)" % _client_b.player_id)
		return
	var player_b_id := _client_b.player_id
	if player_b_id == player_a_id:
		_fail("register B memberi id yang sama dengan A (%d)" % player_a_id)
		return
	print("PROBE_BACKEND_REGISTER_B_OK id=%d" % player_b_id)

	_stage = "queue_a_ranked"
	var res_qa: Dictionary = await _client_a.queue_matchmaking("ranked")
	if _finished:
		return
	if not _require_ok(res_qa, "queue matchmaking A"):
		return
	var queue_a_data := _data_dict(res_qa)
	print("PROBE_BACKEND_QUEUE_A_OK status=%s match_id=%d"
		% [_status_from(queue_a_data), _match_id_from(queue_a_data)])

	_stage = "queue_b_ranked"
	var res_qb: Dictionary = await _client_b.queue_matchmaking("ranked")
	if _finished:
		return
	if not _require_ok(res_qb, "queue matchmaking B"):
		return
	var queue_b_data := _data_dict(res_qb)
	var match_id_b := _match_id_from(queue_b_data)
	print("PROBE_BACKEND_QUEUE_B_OK status=%s match_id=%d"
		% [_status_from(queue_b_data), match_id_b])

	_stage = "poll_status_a_sampai_matched"
	var match_id_a := 0
	var matched := false
	for attempt in range(20):
		if _finished:
			return
		var res_status: Dictionary = await _client_a.fetch_matchmaking_status()
		if _finished:
			return
		if not _require_ok(res_status,
				"poll status matchmaking A percobaan %d" % (attempt + 1)):
			return
		var status_data := _data_dict(res_status)
		var status_text := _status_from(status_data)
		var status_match_id := _match_id_from(status_data)
		print("PROBE_BACKEND_STATUS_A attempt=%d status=%s match_id=%d"
			% [attempt + 1, status_text, status_match_id])
		if _is_matched_status(status_text) or status_match_id != 0:
			if status_match_id == 0:
				_fail("status matchmaking A '%s' tetapi match_id kosong/0 "
					% status_text
					+ "(kunci respons: %s)" % str(status_data.keys()))
				return
			match_id_a = status_match_id
			matched = true
			break
		if attempt < 19:
			await get_tree().create_timer(0.5).timeout
			if _finished:
				return
	if not matched:
		_fail("matchmaking A tidak matched setelah 20x poll status")
		return

	# match_id B terutama dari respons queue B; bila di sana belum ada
	# (match terbentuk sesudah queue B), baca sekali dari status B
	# sesudah A matched agar perbandingan "match_id sama" tetap bukti.
	if match_id_b == 0:
		_stage = "status_b_sesudah_a_matched"
		var res_sb: Dictionary = await _client_b.fetch_matchmaking_status()
		if _finished:
			return
		if not _require_ok(res_sb, "status matchmaking B sesudah A matched"):
			return
		var status_b_data := _data_dict(res_sb)
		match_id_b = _match_id_from(status_b_data)
		print("PROBE_BACKEND_STATUS_B_OK status=%s match_id=%d"
			% [_status_from(status_b_data), match_id_b])
		if match_id_b == 0:
			_fail("match_id B tidak terbaca dari queue/status B "
				+ "(status B terakhir '%s'); match_id sama tidak bisa "
				% _status_from(status_b_data)
				+ "dibuktikan")
			return
	if match_id_a != match_id_b:
		_fail("match_id A (%d) != match_id B (%d)" % [match_id_a, match_id_b])
		return
	var match_id := match_id_a
	print("PROBE_BACKEND_MATCHED_OK match_id=%d" % match_id)

	_stage = "report_result_a"
	var res_report: Dictionary = await _client_a.report_result(
		match_id, player_a_id)
	if _finished:
		return
	if not _require_ok(res_report, "report_result A"):
		return
	print("PROBE_BACKEND_REPORT_RESULT_OK match_id=%d winner=%d"
		% [match_id, player_a_id])

	# Konfirmasi dua pihak: laporan kedua dari B dengan winner yang
	# sama baru menerapkan Elo di server.
	_stage = "report_result_b"
	var res_report_b: Dictionary = await _client_b.report_result(
		match_id, player_a_id)
	if _finished:
		return
	if not _require_ok(res_report_b, "report_result B konfirmasi"):
		return
	print("PROBE_BACKEND_REPORT_RESULT_B_OK match_id=%d winner=%d"
		% [match_id, player_a_id])

	_stage = "fetch_rankings"
	var res_rank: Dictionary = await _client_a.fetch_rankings()
	if _finished:
		return
	if not _require_ok(res_rank, "fetch_rankings"):
		return
	var rating_a := _rating_from_rankings(res_rank, player_a_id)
	if rating_a < 0:
		# Jalur utama di atas memakai limit default 10 sesuai kontrak.
		# Bila database dipakai ulang oleh banyak run probe, A yang
		# seri rating-nya dapat terdesak keluar dari 10 besar oleh
		# pemenang probe sebelumnya; satu percobaan limit lebih besar
		# membedakan "A hilang dari top-10" dari "rating tidak naik".
		print("PROBE_BACKEND_RANKINGS_A_DI_LUAR_TOP10 mencoba_limit_100")
		var res_rank100: Dictionary = await _client_a.fetch_rankings(100)
		if _finished:
			return
		if bool(res_rank100.get("ok", false)):
			rating_a = _rating_from_rankings(res_rank100, player_a_id)
			res_rank = res_rank100
		else:
			print("PROBE_BACKEND_RANKINGS_LIMIT100_GAGAL error=%s"
				% str(res_rank100.get("error", "")))
	if rating_a < 0:
		_fail("A id=%d tidak ada di daftar rankings (kunci respons=%s)"
			% [player_a_id, str(_data_dict(res_rank).keys())])
		return
	if rating_a <= 1000:
		_fail("rating A harus > 1000 sesudah menang ranked pertama "
			+ "dari 1000, terbaca %d" % rating_a)
		return
	print("PROBE_BACKEND_RANKINGS_OK id=%d rating=%d"
		% [player_a_id, rating_a])

	_stage = "send_friend_request_a_ke_b"
	var res_fr: Dictionary = await _client_a.send_friend_request(player_b_id)
	if _finished:
		return
	if not _require_ok(res_fr, "send_friend_request A ke B"):
		return
	print("PROBE_BACKEND_FRIEND_REQUEST_A_OK a_id=%d b_id=%d status=%s" % [player_a_id, player_b_id, str(res_fr.get("status", "?"))])

	_stage = "list_friend_requests_b"
	var res_reqs_b: Dictionary = await _client_b.list_friend_requests()
	if _finished:
		return
	if not _require_ok(res_reqs_b, "list_friend_requests B"):
		return
	var friend_request := _find_friend_request_from(res_reqs_b, player_a_id, player_b_id)
	if friend_request.is_empty():
		_fail("list_friend_requests B tidak berisi permintaan dari A id=%d (kunci=%s data=%s)" % [player_a_id, str(_data_dict(res_reqs_b).keys()), str(_data_dict(res_reqs_b))])
		return
	var friend_request_id := _friend_request_id_from(friend_request)
	if friend_request_id <= 0:
		_fail("permintaan teman dari A di daftar B tidak mempunyai id terbaca (kunci entri=%s)" % str(friend_request.keys()))
		return
	print("PROBE_BACKEND_FRIEND_REQUESTS_B_OK request_id=%d" % friend_request_id)

	_stage = "accept_friend_request_b"
	var res_accept: Dictionary = await _client_b.accept_friend_request(friend_request_id)
	if _finished:
		return
	if not _require_ok(res_accept, "accept_friend_request B"):
		return
	print("PROBE_BACKEND_FRIEND_ACCEPT_B_OK request_id=%d" % friend_request_id)

	_stage = "list_friends_a"
	var res_friends: Dictionary = await _client_a.list_friends()
	if _finished:
		return
	if not _require_ok(res_friends, "list_friends A"):
		return
	if not _friends_contains(res_friends, player_b_id):
		_fail("list_friends A tidak berisi B id=%d (kunci=%s data=%s)" % [player_b_id, str(_data_dict(res_friends).keys()), str(_data_dict(res_friends))])
		return
	print("PROBE_BACKEND_FRIENDS_OK a_id=%d b_id=%d request_id=%d" % [player_a_id, player_b_id, friend_request_id])
	_stage = "selesai"
	_succeed("PROBE_BACKEND_OK a_id=%d b_id=%d match_id=%d rating_a=%d"
		% [player_a_id, player_b_id, match_id, rating_a])


## Ambil `data` dari hasil _request; {} bila bentuknya tak terduga.
func _data_dict(res: Dictionary) -> Dictionary:
	var data: Variant = res.get("data", {})
	if data is Dictionary:
		return data
	return {}


## Dict pemain dari body langsung, atau dari kunci "player" bila
## server membungkusnya (kontrak register memakai bentuk bungkus itu).
func _player_dict(data: Dictionary) -> Dictionary:
	var player: Variant = data.get("player", null)
	if player is Dictionary:
		return player
	return data


## match_id dari body status/queue: kunci match_id, atau match.id.
func _match_id_from(data: Dictionary) -> int:
	if data.has("match_id"):
		return _int_value(data.get("match_id"))
	var match_v: Variant = data.get("match", null)
	if match_v is Dictionary:
		return _int_value((match_v as Dictionary).get("id", 0))
	return 0


func _status_from(data: Dictionary) -> String:
	return str(data.get("status", "")).strip_edges().to_lower()


func _is_matched_status(status_text: String) -> bool:
	return status_text in ["matched", "match_found", "found", "paired",
		"completed", "complete"]


## Rating pemain dari respons rankings {"players":[...]}; -1 bila
## pemain tidak ada di daftar (dibedakan dari rating sah 0).
func _rating_from_rankings(res: Dictionary, p_player_id: int) -> int:
	var players: Variant = _data_dict(res).get("players", [])
	if not (players is Array):
		return -1
	for entry in players:
		if entry is Dictionary:
			var entry_dict: Dictionary = entry
			if _int_value(entry_dict.get("id", 0)) == p_player_id:
				return _int_value(entry_dict.get("rating", 0))
	return -1


## Array dari respons daftar server: kunci terlaris dulu, lalu
## kunci "data" berisi array, lalu array pertama apa pun di body.
func _array_from_response_data(res: Dictionary, preferred_keys: Array) -> Array:
	var data := _data_dict(res)
	for key in preferred_keys:
		var value: Variant = data.get(key, null)
		if value is Array:
			return value
	var nested: Variant = data.get("data", null)
	if nested is Array:
		return nested
	for value in data.values():
		if value is Array:
			return value
	return []

## Nilai int pertama yang non-nol dari daftar kunci sebuah dict.
func _first_int_from_dict(entry: Dictionary, keys: Array) -> int:
	for key in keys:
		if entry.has(key):
			var v := _int_value(entry.get(key))
			if v != 0:
				return v
	return 0

## Id pemain dari dict bersarang (requester/addressee/player/...).
func _nested_player_id(entry: Dictionary, keys: Array) -> int:
	for key in keys:
		var value: Variant = entry.get(key, null)
		if value is Dictionary:
			var pid := _first_int_from_dict(value, ["id", "player_id"])
			if pid != 0:
				return pid
	return 0

## True bila wanted muncul sebagai nilai id di dict/array bersarang.
func _dict_contains_id_value(entry: Dictionary, wanted: int) -> bool:
	if wanted == 0:
		return false
	for value in entry.values():
		if _int_value(value) == wanted:
			return true
		if value is Dictionary:
			if _dict_contains_id_value(value, wanted):
				return true
		if value is Array:
			for element in value:
				if _int_value(element) == wanted:
					return true
				if element is Dictionary:
					if _dict_contains_id_value(element, wanted):
						return true
	return false

## Id permintaan teman dari satu entri daftar (id/request_id/...).
func _friend_request_id_from(entry: Dictionary) -> int:
	return _first_int_from_dict(entry, ["id", "request_id", "friend_request_id"])

## Id peminta dari satu entri permintaan teman; 0 bila tak terbaca.
func _friend_request_from_id(entry: Dictionary) -> int:
	var direct := _first_int_from_dict(entry, ["requester_id", "requester_player_id", "sender_id", "sender_player_id", "from_player_id", "from_id", "initiator_id", "originator_id"])
	if direct != 0:
		return direct
	return _nested_player_id(entry, ["requester", "sender", "from_player", "from", "initiator"])

## Id tujuan dari satu entri permintaan teman; 0 bila tak terbaca.
func _friend_request_to_id(entry: Dictionary) -> int:
	var direct := _first_int_from_dict(entry, ["addressee_id", "addressee_player_id", "recipient_id", "recipient_player_id", "to_player_id", "to_id"])
	if direct != 0:
		return direct
	return _nested_player_id(entry, ["addressee", "recipient", "to_player", "to"])

## Entri permintaan teman dari from_id untuk to_id di respons
## list_friend_requests; {} bila tidak ada. Kunci nama peminta/
## tujuan yang tak dikenal ditoleransi lewat pencarian nilai.
func _find_friend_request_from(res: Dictionary, from_id: int, to_id: int) -> Dictionary:
	var entries := _array_from_response_data(res, ["requests", "friend_requests", "pending_requests", "incoming_requests", "items", "results"])
	for entry_value in entries:
		if not (entry_value is Dictionary):
			continue
		var entry: Dictionary = entry_value
		var req_to := _friend_request_to_id(entry)
		if req_to != 0 and req_to != to_id:
			continue
		if _friend_request_from_id(entry) == from_id:
			return entry
		if _friend_request_from_id(entry) == 0 and _dict_contains_id_value(entry, from_id):
			return entry
	return {}

## Id pemain dari satu entri daftar teman (PublicPlayer: id
## adalah player id; email tidak diasumsikan ada).
func _friend_entry_player_id(entry: Dictionary) -> int:
	var direct := _first_int_from_dict(entry, ["player_id", "friend_player_id", "id", "friend_id", "user_id"])
	if direct != 0:
		return direct
	return _nested_player_id(entry, ["player", "friend", "user", "profile"])

## True bila respons list_friends berisi pemain dengan id itu.
func _friends_contains(res: Dictionary, p_player_id: int) -> bool:
	var entries := _array_from_response_data(res, ["friends", "players", "items", "results"])
	for entry_value in entries:
		if not (entry_value is Dictionary):
			continue
		var entry: Dictionary = entry_value
		if _friend_entry_player_id(entry) == p_player_id:
			return true
		if _friend_entry_player_id(entry) == 0 and _dict_contains_id_value(entry, p_player_id):
			return true
	return false


func _int_value(value: Variant) -> int:
	if value == null:
		return 0
	if value is float or value is int:
		return int(value)
	if value is String:
		return int(str(value))
	return 0


## True bila hasil request sukses; bila tidak, gagalkan probe dengan
## status/error/data dari klien (pesan jelas juga tanpa server hidup).
func _require_ok(res: Dictionary, tahap: String) -> bool:
	if bool(res.get("ok", false)):
		return true
	_fail("%s gagal: status=%s error=%s data=%s"
		% [tahap, str(res.get("status", "?")),
			str(res.get("error", "")), str(res.get("data", {}))])
	return false


func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	print("PROBE_BACKEND_GAGAL tahap=%s alasan=%s" % [_stage, reason])
	get_tree().quit(1)


func _succeed(message: String) -> void:
	if _finished:
		return
	_finished = true
	print(message)
	get_tree().quit(0)
