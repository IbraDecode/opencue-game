class_name BackendClient
extends Node
## Klien HTTP backend OpenCue (Phase 6) — profil, match, matchmaking, ranking.
##
## Kelas ini hanya lapisan HTTP klien untuk layanan backend akuntansi
## pertandingan (docs/07-BACKEND.md): autentikasi, profil pemain, data
## pertandingan, antrean matchmaking, dan papan ranking. Ia TIDAK
## mensimulasikan bola, tidak mengevaluasi rules 8-ball, dan tidak
## menentukan hasil pertandingan secara lokal; hasil kompetitif tetap
## urusan server authoritative. Pemisahan ini sesuai AGENTS.md: backend
## bukan modul fisika, rules, maupun networking multiplayer ENet
## (game/server/multiplayer_client.gd tetap domainnya sendiri).
##
## Kontrak API (base_url default http://127.0.0.1:8080):
##   POST   /api/v1/auth/register            {"email","password","username"}
##   POST   /api/v1/auth/login               {"email","password"}
##   GET    /api/v1/players/me               (Bearer) -> player
##   PATCH  /api/v1/players/me               {"display_name"} (Bearer)
##   GET    /api/v1/players/{id}             (Bearer) -> player
##   POST   /api/v1/matches                  {"opponent_id","mode"}
##   POST   /api/v1/matches/{id}/result      {"winner_id"}
##   GET    /api/v1/players/{id}/matches     -> {"matches":[...]}
##   GET    /api/v1/rankings?limit=10        -> {"players":[...]}
##   POST   /api/v1/matchmaking/queue        {"mode"}
##   GET    /api/v1/matchmaking/status
##   DELETE /api/v1/matchmaking/queue
##   POST   /api/v1/friends/requests         {"addressee_id"} (Bearer)
##   GET    /api/v1/friends/requests         (Bearer)
##   POST   /api/v1/friends/requests/{id}/accept   (Bearer)
##   POST   /api/v1/friends/requests/{id}/decline  (Bearer)
##   GET    /api/v1/friends                  (Bearer)
##   DELETE /api/v1/friends/{player_id}      (Bearer)
## Register/login membalas {"token","player":{...}}; error membalas
## {"error":{"code","message"}} dengan HTTP status terkait.
##
## Semua metode publik bersifat ASYNC: pemanggil wajib memakai await,
## mis. `var res: Dictionary = await client.register(...)`.
## Setiap metode mengembalikan Dictionary bentuk tetap dari _request():
##   {"ok": bool, "status": int, "data": Dictionary, "error": String}
## `ok` hanya true bila transport HTTP sukses DAN status 2xx DAN body
## JSON (bila ada) ter-parse sebagai objek. `data` adalah body JSON
## server; {} bila body kosong/tidak terpakai. `error` berisi pesan
## deskriptif (termasuk pesan server bila tersedia) bila `ok` false,
## dan "" bila sukses.
##
## SATU HTTPRequest child dipakai ulang secara BERURUTAN: permintaan
## dari satu instance TIDAK boleh paralel (HTTPRequest hanya melayani
## satu request aktif). Karena semua metode publik di-await pemanggil,
## urutan itu terjaga selama pemanggil tidak menembak metode klien ini
## tanpa await; _request() juga menolak memulai request kedua selagi
## yang pertama masih berjalan dengan error deskriptif. Untuk profil
## berbeda, buat instance BackendClient kedua (seperti probe).
##
## register()/login() yang sukses menyimpan token dan player_id dari
## respons ke var token/player_id instance ini. Token HANYA disimpan
## di memori: kelas ini TIDAK melakukan retry otomatis dan TIDAK
## menyimpan token ke disk (persistensi adalah urusan UI sprint
## berikutnya).

var base_url: String = "http://127.0.0.1:8080"
var token: String = ""
var player_id: int = 0

var _http: HTTPRequest = null


func _ready() -> void:
	_ensure_http()


## Atur base URL backend, misalnya dari env OPENCUE_BACKEND_URL.
## Spasi di tepi dan garis miring penutup dibuang agar penggabungan
## dengan path "/api/v1/..." tidak menghasilkan "//".
func configure(p_base_url: String) -> void:
	var url := p_base_url.strip_edges()
	while url.ends_with("/"):
		url = url.left(url.length() - 1)
	if url != "":
		base_url = url


## Registrasi pemain baru. Sukses: token + player_id tersimpan.
func register(email: String, username: String, password: String) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST,
		"/api/v1/auth/register",
		{"email": email, "password": password, "username": username},
		false)
	_capture_auth(res)
	return res


## Masuk dengan email/password. Sukses: token + player_id tersimpan.
func login(email: String, password: String) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST,
		"/api/v1/auth/login",
		{"email": email, "password": password},
		false)
	_capture_auth(res)
	return res


## Ambil profil pemain yang sedang masuk (GET /players/me).
func fetch_me() -> Dictionary:
	return await _request(HTTPClient.METHOD_GET, "/api/v1/players/me",
		{}, true)


## Ganti display_name pemain yang sedang masuk (PATCH /players/me).
func update_display_name(display_name: String) -> Dictionary:
	return await _request(HTTPClient.METHOD_PATCH, "/api/v1/players/me",
		{"display_name": display_name}, true)


## Ambil profil pemain lain berdasarkan id (GET /players/{id}).
func fetch_player(p_player_id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/players/%d" % p_player_id, {}, true)


## Buat pertandingan langsung melawan opponent_id (POST /matches).
func create_match(opponent_id: int, mode: String) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST, "/api/v1/matches",
		{"opponent_id": opponent_id, "mode": mode}, true)


## Laporkan pemenang suatu pertandingan (POST /matches/{id}/result).
## Server yang menghitung perubahan rating/Elo; klien hanya mengirim id.
func report_result(match_id: int, winner_id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST,
		"/api/v1/matches/%d/result" % match_id,
		{"winner_id": winner_id}, true)


## Ambil riwayat pertandingan seorang pemain (GET /players/{id}/matches).
func fetch_matches(p_player_id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/players/%d/matches" % p_player_id, {}, true)


## Ambil papan ranking teratas (GET /rankings?limit=...).
func fetch_rankings(limit: int = 10) -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/rankings?limit=%d" % limit, {}, true)


## Masuk antrean matchmaking untuk mode tertentu (mis. "ranked").
func queue_matchmaking(mode: String) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST,
		"/api/v1/matchmaking/queue", {"mode": mode}, true)


## Periksa status antrean/match pemain yang sedang masuk.
func fetch_matchmaking_status() -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/matchmaking/status", {}, true)


## Keluar dari antrean matchmaking (DELETE /matchmaking/queue).
func leave_matchmaking() -> Dictionary:
	return await _request(HTTPClient.METHOD_DELETE,
		"/api/v1/matchmaking/queue", {}, true)

## Kirim permintaan pertemanan ke addressee_id
## (POST /friends/requests, Bearer).
func send_friend_request(addressee_id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST,
		"/api/v1/friends/requests",
		{"addressee_id": addressee_id}, true)

## Ambil daftar permintaan pertemanan masuk pemain yang sedang
## masuk (GET /friends/requests, Bearer).
func list_friend_requests() -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/friends/requests", {}, true)

## Terima permintaan pertemanan berdasarkan id permintaan
## (POST /friends/requests/{id}/accept, Bearer).
func accept_friend_request(id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST,
		"/api/v1/friends/requests/%d/accept" % id, {}, true)

## Tolak permintaan pertemanan berdasarkan id permintaan
## (POST /friends/requests/{id}/decline, Bearer).
func decline_friend_request(id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST,
		"/api/v1/friends/requests/%d/decline" % id, {}, true)

## Ambil daftar teman pemain yang sedang masuk
## (GET /friends, Bearer). Respons server berisi profil publik
## pemain (PublicPlayer) tanpa email.
func list_friends() -> Dictionary:
	return await _request(HTTPClient.METHOD_GET,
		"/api/v1/friends", {}, true)

## Hapus teman berdasarkan player_id
## (DELETE /friends/{player_id}, Bearer).
func remove_friend(player_id: int) -> Dictionary:
	return await _request(HTTPClient.METHOD_DELETE,
		"/api/v1/friends/%d" % player_id, {}, true)


## Helper privat: satu request HTTP JSON, dipakai ulang berurutan
## pada satu HTTPRequest child. Mengembalikan bentuk tetap
## {"ok","status","data","error"} (lihat catatan header kelas).
## Header Content-Type selalu application/json; Authorization Bearer
## hanya bila auth=true dan token instance tidak kosong. Body kosong
## (Dictionary {}) dikirim sebagai body kosong, bukan "{}", sehingga
## GET/DELETE tidak membawa muatan yang tak perlu.
func _request(method: int, path: String, body: Dictionary,
		auth: bool) -> Dictionary:
	if base_url == "":
		return _make_result(false, 0, {},
			"base_url BackendClient kosong; panggil configure() terlebih dahulu.")
	var http := _ensure_http()
	if http.get_http_client_status() == HTTPClient.STATUS_REQUESTING:
		return _make_result(false, 0, {},
			"request HTTP lain masih berjalan pada instance BackendClient "
			+ "ini; satu instance hanya boleh dipakai berurutan "
			+ "(await setiap metode, jangan tembak paralel).")
	var url := base_url + path
	var headers := PackedStringArray(["Content-Type: application/json"])
	if auth and token != "":
		headers.append("Authorization: Bearer " + token)
	var body_text := ""
	if not body.is_empty():
		body_text = JSON.stringify(body)
	var start_err := http.request(url, headers, method, body_text)
	if start_err != OK:
		return _make_result(false, 0, {},
			"gagal memulai request HTTP %s %s (Error=%d)"
			% [_method_name(method), url, start_err])
	var result: Array = await http.request_completed
	if result.size() < 4:
		return _make_result(false, 0, {},
			"hasil request_completed HTTP tidak lengkap dari %s %s "
			% [_method_name(method), url]
			+ "(jumlah elemen=%d)" % result.size())
	var result_code: int = int(result[0])
	var status: int = int(result[1])
	var body_bytes: PackedByteArray = result[3]
	var text := body_bytes.get_string_from_utf8()

	# Parse body JSON bila ada; kegagalan parse adalah error deskriptif
	# tersendiri, bukan sukses diam-diam dengan data kosong.
	var data: Dictionary = {}
	if text.strip_edges() != "":
		var json := JSON.new()
		var parse_err := json.parse(text)
		if parse_err != OK:
			return _make_result(false, status, {},
				"body respons bukan JSON sah dari %s %s "
				% [_method_name(method), url]
				+ "(status=%d, result=%d): %s"
				% [status, result_code, json.get_error_message()])
		if json.data is Dictionary:
			data = json.data
		else:
			return _make_result(false, status, {},
				"body JSON respons bukan objek dari %s %s "
				% [_method_name(method), url]
				+ "(status=%d, result=%d, tipe=%s)"
				% [status, result_code, typeof(json.data)])

	if result_code != HTTPRequest.RESULT_SUCCESS:
		var transport_error := ("request HTTP gagal dari %s %s "
			% [_method_name(method), url]
			+ "(result=%d, status=%d)" % [result_code, status])
		var server_msg := _server_error_message(data)
		if server_msg != "":
			transport_error += ": " + server_msg
		return _make_result(false, status, data, transport_error)
	if status < 200 or status >= 300:
		var message := _server_error_message(data)
		if message == "":
			message = "HTTP %d dari server" % status
		else:
			message = "HTTP %d: %s" % [status, message]
		return _make_result(false, status, data, message)
	return _make_result(true, status, data, "")


## Buat satu HTTPRequest child (timeout 30 detik) dan pakai ulang.
func _ensure_http() -> HTTPRequest:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = 30.0
		add_child(_http)
	return _http


## Simpan token + player_id dari respons register/login yang sukses.
## Respons gagal tidak mengubah state autentikasi instance.
func _capture_auth(res: Dictionary) -> void:
	if not bool(res.get("ok", false)):
		return
	var data: Variant = res.get("data", {})
	if not (data is Dictionary):
		return
	var data_dict: Dictionary = data
	var new_token := str(data_dict.get("token", ""))
	if new_token != "":
		token = new_token
	var player: Variant = data_dict.get("player", null)
	if player is Dictionary:
		var pid := int((player as Dictionary).get("id", 0))
		if pid != 0:
			player_id = pid


## Ekstrak pesan/kode error server dari body berbentuk
## {"error":{"code","message"}} bila ada; "" bila tidak terbaca.
func _server_error_message(data: Dictionary) -> String:
	var err: Variant = data.get("error", null)
	if err is Dictionary:
		var err_dict: Dictionary = err
		var code := str(err_dict.get("code", ""))
		var message := str(err_dict.get("message", ""))
		if message != "" and code != "":
			return "%s: %s" % [code, message]
		if message != "":
			return message
		if code != "":
			return code
		return ""
	if err is String and str(err) != "":
		return str(err)
	var direct_message := str(data.get("message", ""))
	if direct_message != "":
		return direct_message
	return ""


func _make_result(ok: bool, status: int, data: Dictionary,
		error: String) -> Dictionary:
	return {"ok": ok, "status": status, "data": data, "error": error}


func _method_name(method: int) -> String:
	match method:
		HTTPClient.METHOD_GET:
			return "GET"
		HTTPClient.METHOD_POST:
			return "POST"
		HTTPClient.METHOD_PATCH:
			return "PATCH"
		HTTPClient.METHOD_DELETE:
			return "DELETE"
		HTTPClient.METHOD_PUT:
			return "PUT"
		_:
			return "method=%d" % method
