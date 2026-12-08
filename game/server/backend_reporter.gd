class_name BackendReporter
extends Node
## Pelapor hasil pertandingan dari dedicated server Godot ke backend.
##
## Kelas ini adalah producer jalur internal hasil server: ia mengirim
## POST {base_url}/internal/matches/{match_id}/result dengan header
## X-Server-Token (bila token non-kosong) dan body
## {"winner_id": ..., "replay_hash": ...} ke endpoint internal backend
## (docs/07-BACKEND.md, ADR 0003). Ia TIDAK mensimulasikan bola,
## mengevaluasi rules, atau menentukan hasil pertandingan: pemanggil
## (server_main.gd) menyerahkan winner_id dari sesi server dan
## replay_hash yang dihitung dari recorder server. Backend Go juga
## tidak mensimulasikan apa pun di jalur ini; ia hanya menerapkan
## hasil yang dikirim server pertandingan.
##
## Kontrak sinyal: report_completed(result) dengan bentuk tetap
##   {"ok": bool, "status": int, "data": Dictionary, "error": String}
## `ok` hanya true bila transport HTTP sukses DAN status 2xx DAN body
## JSON (bila ada) ter-parse sebagai objek. `data` adalah body JSON
## server; {} bila body kosong/tidak terpakai atau gagal parse.
## `error` berisi pesan deskriptif (termasuk pesan server bila
## tersedia) bila `ok` false, dan "" bila sukses.
##
## Token server: header X-Server-Token hanya dikirim bila
## server_token non-kosong. Bila kosong, request TETAP dikirim tanpa
## header itu — backend akan membalas 503 bila token env backend
## kosong (endpoint internal nonaktif) atau 401 bila backend punya
## token; perilaku itu disengaja untuk diagnosis, bukan kegagalan
## diam-diam di sisi reporter.
##
## Satu HTTPRequest child dipakai ulang: bila request sebelumnya
## masih berjalan, panggilan report_result_async baru diabaikan dan
## report_completed segera dipancarkan dengan error deskriptif,
## sehingga pemanggil tidak pernah menunggu dua hasil sekaligus.
## Nilai token tidak pernah dicetak oleh kelas ini.

signal report_completed(result: Dictionary)

var base_url: String = "http://127.0.0.1:8080"
var server_token: String = ""

var _http: HTTPRequest = null
var _in_flight: bool = false
var _pending_url: String = ""


func _ready() -> void:
	_ensure_http()


## Atur base URL backend dan token server, misalnya dari env
## OPENCUE_BACKEND_URL dan GODOT_SERVER_TOKEN. Spasi di tepi pada
## base_url dan garis miring penutup dibuang agar penggabungan
## dengan path "/internal/..." tidak menghasilkan "//". Bila
## p_base_url kosong setelah dibuang spasinya, base_url lama
## dipertahankan (pola yang sama dengan BackendClient.configure()).
## Token diterapkan setelah strip_edges.
func configure(p_base_url: String, p_token: String) -> void:
	var url := p_base_url.strip_edges()
	while url.ends_with("/"):
		url = url.left(url.length() - 1)
	if url != "":
		base_url = url
	server_token = p_token.strip_edges()


## Kirim hasil satu pertandingan ke endpoint internal backend secara
## asinkron. Selesai (sukses, gagal HTTP, atau gagal memulai request)
## dilaporkan tepat satu kali lewat report_completed. Bila request
## sebelumnya masih berjalan, panggilan ini diabaikan dan
## report_completed segera dipancarkan dengan ok=false deskriptif.
func report_result_async(match_id: int, winner_id: int,
		replay_hash: String) -> void:
	if base_url == "":
		report_completed.emit(_make_result(false, 0, {},
			"base_url BackendReporter kosong; panggil configure() terlebih dahulu."))
		return
	var http := _ensure_http()
	if _in_flight or http.get_http_client_status() == HTTPClient.STATUS_REQUESTING:
		report_completed.emit(_make_result(false, 0, {},
			"laporan hasil lain masih berjalan pada instance BackendReporter "
			+ "ini; panggilan untuk match_id=%d diabaikan "
			+ "(satu instance hanya melayani satu request aktif)."
			% match_id))
		return
	var url := base_url + "/internal/matches/%d/result" % match_id
	var headers := PackedStringArray(["Content-Type: application/json"])
	if server_token != "":
		headers.append("X-Server-Token: " + server_token)
	var body_text := JSON.stringify({
		"winner_id": winner_id,
		"replay_hash": replay_hash,
	})
	_in_flight = true
	_pending_url = url
	var start_err := http.request(url, headers, HTTPClient.METHOD_POST, body_text)
	if start_err != OK:
		_in_flight = false
		_pending_url = ""
		report_completed.emit(_make_result(false, 0, {},
			"gagal memulai request HTTP POST %s (Error=%d)"
			% [url, start_err]))


## SHA-256 atas text.to_utf8_buffer() sebagai hex lowercase 64
## karakter. Dipakai untuk replay_hash dari JSON recorder server;
## backend memvalidasi bentuk persis ini sebelum menerima hasil
## jalur internal. Mengembalikan "" hanya bila HashingContext gagal
## dimulai (tidak seharusnya terjadi untuk SHA-256 bawaan).
static func sha256_hex(text: String) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if ctx.update(text.to_utf8_buffer()) != OK:
		return ""
	return ctx.finish().hex_encode().to_lower()


## Penerima request_completed HTTPRequest: parse body JSON secara
## aman lalu pancarkan report_completed tepat satu kali. Body yang
## bukan JSON sah atau bukan objek dilaporkan sebagai error
## deskriptif, bukan sukses diam-diam dengan data kosong.
func _on_request_completed(result_code: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if not _in_flight:
		return
	_in_flight = false
	var url := _pending_url
	_pending_url = ""
	var status := response_code
	var text := body.get_string_from_utf8()
	var data: Dictionary = {}
	if text.strip_edges() != "":
		var json := JSON.new()
		var parse_err := json.parse(text)
		if parse_err != OK:
			report_completed.emit(_make_result(false, status, {},
				"body respons bukan JSON sah dari POST %s "
				% url
				+ "(status=%d, result=%d): %s"
				% [status, result_code, json.get_error_message()]))
			return
		if json.data is Dictionary:
			data = json.data
		else:
			report_completed.emit(_make_result(false, status, {},
				"body JSON respons bukan objek dari POST %s "
				% url
				+ "(status=%d, result=%d, tipe=%s)"
				% [status, result_code, typeof(json.data)]))
			return
	if result_code != HTTPRequest.RESULT_SUCCESS:
		var transport_error := ("request HTTP gagal dari POST %s "
			% url
			+ "(result=%d, status=%d)" % [result_code, status])
		var server_msg := _server_error_message(data)
		if server_msg != "":
			transport_error += ": " + server_msg
		report_completed.emit(_make_result(false, status, data, transport_error))
		return
	if status < 200 or status >= 300:
		var message := _server_error_message(data)
		if message == "":
			message = "HTTP %d dari server" % status
		else:
			message = "HTTP %d: %s" % [status, message]
		report_completed.emit(_make_result(false, status, data, message))
		return
	report_completed.emit(_make_result(true, status, data, ""))


## Buat satu HTTPRequest child (timeout 30 detik) dan pakai ulang.
func _ensure_http() -> HTTPRequest:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = 30.0
		_http.request_completed.connect(_on_request_completed)
		add_child(_http)
	return _http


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
