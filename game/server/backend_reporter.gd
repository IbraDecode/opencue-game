class_name BackendReporter
extends Node
## Pelapor hasil pertandingan dari dedicated server Godot ke backend.
##
## Kelas ini adalah producer jalur internal hasil server: ia mengirim
## POST {base_url}/internal/matches/{match_id}/result dengan header
## X-Server-Token (bila token non-kosong) dan body {"winner_id": ...,
## "replay_hash": ..., "replay_signature": ..., "config_version": ...}
## plus "replay_json" hanya bila replay_json yang diserahkan pemanggil
## non-kosong (lihat report_result_async()).
## ke endpoint internal backend (docs/07-BACKEND.md, ADR 0003).
## replay_signature adalah HMAC-SHA256 atas
## "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version]
## dengan kunci token server (lihat sign_result()); backend kini
## mewajibkan kedua field tambahan itu pada jalur internal. Kelas ini
## juga mengambil payload assignment pertandingan lewat
## GET {base_url}/internal/matches/{match_id}/assignment (header token
## yang sama) untuk pengikatan sesi server <-> peserta backend.
## Ia TIDAK mensimulasikan bola,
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
## Kontrak assignment: fetch_assignment_async(match_id) mengambil
## payload assignment lewat GET /internal/matches/{id}/assignment dan
## memancarkan assignment_fetched(data, error) tepat satu kali:
## data adalah body JSON assignment utuh bila sukses (error == ""),
## Dictionary kosong bila gagal (error berisi alasannya). Kelas ini
## hanya meneruskan data; validasi field assignment adalah urusan
## pemanggil (server_main.gd).
##
## Token server: header X-Server-Token hanya dikirim bila
## server_token non-kosong. Bila kosong, request TETAP dikirim tanpa
## header itu — backend akan membalas 503 bila token env backend
## kosong (endpoint internal nonaktif) atau 401 bila backend punya
## token; perilaku itu disengaja untuk diagnosis, bukan kegagalan
## diam-diam di sisi reporter.
##
## Request laporan, request assignment, dan request atestasi
## verifikasi masing-masing memakai satu HTTPRequest child terpisah
## yang dipakai ulang, sehingga fetch assignment saat startup tidak
## pernah bentrok dengan laporan hasil, dan atestasi tidak pernah
## bentrok dengan keduanya: bila request sejenisnya masih berjalan,
## panggilan baru untuk jalur itu diabaikan dan sinyalnya segera
## dipancarkan dengan error deskriptif, sehingga pemanggil tidak
## pernah menunggu dua hasil sekaligus pada jalur yang sama. Jalur
## atestasi memakai child terpisah (bukan child laporan bergantian)
## karena atestasi sengaja dipanggil dari handler report_completed
## pemanggil sesudah laporan selesai; child sendiri membuat status
## in-flight laporan tidak pernah tercampur dengan atestasi.
## Nilai token tidak pernah dicetak oleh kelas ini.
##
## Kontrak atestasi: attest_verification_async(match_id, verdict,
## verifier_instance_id) mengirim POST
## {base_url}/internal/matches/{match_id}/verify dengan header
## X-Server-Token yang sama dan body persis
## {"verdict": ..., "verifier_instance_id": ...}; selesai dilaporkan
## tepat satu kali lewat attestation_completed(result) dengan bentuk
## yang sama persis dengan report_completed
## ({"ok", "status", "data", "error"}). Kelas ini tidak menilai
## verdict dan tidak mensimulasikan apa pun: pemanggil yang sudah
## menjalankan verifikasi lokal menyerahkan verdict-nya.

signal report_completed(result: Dictionary)
signal assignment_fetched(data: Dictionary, error: String)
signal attestation_completed(result: Dictionary)

var base_url: String = "http://127.0.0.1:8080"
var server_token: String = ""

var _http: HTTPRequest = null
var _in_flight: bool = false
var _pending_url: String = ""

## HTTPRequest child terpisah khusus fetch assignment, plus status
## in-flight dan URL yang sedang berjalan untuk pesan error handler.
var _assignment_http: HTTPRequest = null
var _assignment_in_flight: bool = false
var _pending_assignment_url: String = ""

## HTTPRequest child terpisah khusus atestasi verifikasi, plus status
## in-flight dan URL yang sedang berjalan untuk pesan error handler.
var _attestation_http: HTTPRequest = null
var _attestation_in_flight: bool = false
var _pending_attestation_url: String = ""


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
## signature adalah replay_signature HMAC dari sign_result() dan
## config_version adalah versi config sesi; keduanya sekarang wajib
## di body. Default ""/0 hanya menjaga probe lama (tiga argumen)
## tetap dapat dikompilasi — backend baru akan menolak signature
## kosong itu, bukan menerimanya diam-diam.
## replay_json adalah string rekaman kanonik recorder pemanggil
## (string persis yang di-hash menjadi replay_hash); ia hanya
## disertakan sebagai field "replay_json" pada body bila non-kosong.
## Default "" menjaga pemanggil lama tetap dapat dikompilasi tanpa
## mengubah body yang mereka kirim.
func report_result_async(match_id: int, winner_id: int,
		replay_hash: String, signature: String = "",
		config_version: int = 0, replay_json: String = "") -> void:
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
	var body: Dictionary = {
		"winner_id": winner_id,
		"replay_hash": replay_hash,
		"replay_signature": signature,
		"config_version": config_version,
	}
	if replay_json != "":
		body["replay_json"] = replay_json
	var body_text := JSON.stringify(body)
	_in_flight = true
	_pending_url = url
	var start_err := http.request(url, headers, HTTPClient.METHOD_POST, body_text)
	if start_err != OK:
		_in_flight = false
		_pending_url = ""
		report_completed.emit(_make_result(false, 0, {},
			"gagal memulai request HTTP POST %s (Error=%d)"
			% [url, start_err]))


## Kirim atestasi verifikasi satu pertandingan secara asinkron:
## POST {base_url}/internal/matches/{match_id}/verify dengan header
## X-Server-Token yang sama dengan laporan hasil dan body persis
## {"verdict": verdict, "verifier_instance_id": verifier_instance_id}.
## Selesai (sukses, gagal HTTP, atau gagal memulai request) dilaporkan
## tepat satu kali lewat attestation_completed dengan bentuk result
## yang sama persis dengan report_completed. Bila request atestasi
## sebelumnya masih berjalan, panggilan ini diabaikan dan
## attestation_completed segera dipancarkan dengan ok=false
## deskriptif. Verdict ("verified"/"rejected") adalah hasil
## verifikasi lokal pemanggil; kelas ini hanya meneruskannya.
func attest_verification_async(match_id: int, verdict: String,
		verifier_instance_id: String) -> void:
	if base_url == "":
		attestation_completed.emit(_make_result(false, 0, {},
			"base_url BackendReporter kosong; panggil configure() terlebih dahulu."))
		return
	var http := _ensure_attestation_http()
	if _attestation_in_flight or http.get_http_client_status() == HTTPClient.STATUS_REQUESTING:
		attestation_completed.emit(_make_result(false, 0, {},
			"atestasi verifikasi lain masih berjalan pada instance BackendReporter "
			+ "ini; panggilan untuk match_id=%d diabaikan "
			+ "(satu instance hanya melayani satu atestasi aktif)."
			% match_id))
		return
	var url := base_url + "/internal/matches/%d/verify" % match_id
	var headers := PackedStringArray(["Content-Type: application/json"])
	if server_token != "":
		headers.append("X-Server-Token: " + server_token)
	var body := {
		"verdict": verdict,
		"verifier_instance_id": verifier_instance_id,
	}
	var body_text := JSON.stringify(body)
	_attestation_in_flight = true
	_pending_attestation_url = url
	var start_err := http.request(url, headers, HTTPClient.METHOD_POST, body_text)
	if start_err != OK:
		_attestation_in_flight = false
		_pending_attestation_url = ""
		attestation_completed.emit(_make_result(false, 0, {},
			"gagal memulai request HTTP POST %s (Error=%d)"
			% [url, start_err]))


## Ambil payload assignment satu pertandingan secara asinkron:
## GET {base_url}/internal/matches/{match_id}/assignment dengan
## header X-Server-Token bila token non-kosong. Selesai dilaporkan
## tepat satu kali lewat assignment_fetched(data, error): data body
## JSON assignment bila sukses; {} bila gagal (transport, status
## non-2xx, body kosong/bukan JSON/bukan objek, atau fetch sejenis
## masih berjalan). Fetch assignment hanya dimaksudkan sekali saat
## startup server dan memakai HTTPRequest child terpisah dari jalur
## laporan hasil sehingga keduanya tidak saling memblokir.
func fetch_assignment_async(match_id: int) -> void:
	if base_url == "":
		assignment_fetched.emit({}, "base_url BackendReporter kosong; panggil configure() terlebih dahulu.")
		return
	var http := _ensure_assignment_http()
	if _assignment_in_flight or http.get_http_client_status() == HTTPClient.STATUS_REQUESTING:
		assignment_fetched.emit({}, "fetch assignment lain masih berjalan pada instance BackendReporter "
			+ "ini; panggilan untuk match_id=%d diabaikan "
			+ "(satu instance hanya melayani satu fetch assignment aktif)."
			% match_id)
		return
	var url := base_url + "/internal/matches/%d/assignment" % match_id
	var headers := PackedStringArray()
	if server_token != "":
		headers.append("X-Server-Token: " + server_token)
	_assignment_in_flight = true
	_pending_assignment_url = url
	var start_err := http.request(url, headers, HTTPClient.METHOD_GET)
	if start_err != OK:
		_assignment_in_flight = false
		_pending_assignment_url = ""
		assignment_fetched.emit({}, "gagal memulai request HTTP GET %s (Error=%d)"
			% [url, start_err])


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


## Tanda tangan hasil HMAC-SHA256: pesan persis
## "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version]
## dengan kunci server_token.to_utf8_buffer(), keluaran hex lowercase
## 64 karakter. API Godot 4.7 terverifikasi headless: Crypto.new()
## lalu hmac_digest(HashingContext.HASH_SHA256, key_bytes, msg_bytes)
## menghasilkan jawaban yang sama dengan HMAC-SHA256 standar
## (vektor uji "key"/"The quick brown fox..." cocok). Token kosong
## mengembalikan "" TANPA memanggil hmac_digest karena engine
## menolak key kosong (digest kosong + log ERROR); pemanggil lalu
## mengirim/menyimpan signature kosong apa adanya dan backend yang
## menolaknya.
static func sign_result(match_id: int, winner_id: int,
		replay_hash: String, config_version: int,
		server_token: String) -> String:
	if server_token == "":
		return ""
	var crypto := Crypto.new()
	var digest := crypto.hmac_digest(HashingContext.HASH_SHA256,
		server_token.to_utf8_buffer(),
		("%d|%d|%s|%d" % [match_id, winner_id, replay_hash,
			config_version]).to_utf8_buffer())
	if digest.is_empty():
		return ""
	return digest.hex_encode().to_lower()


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


## Penerima request_completed atestasi verifikasi: parse body JSON
## secara aman lalu pancarkan attestation_completed tepat satu kali.
## Pola sama persis dengan _on_request_completed jalur laporan:
## body yang bukan JSON sah atau bukan objek dilaporkan sebagai
## error deskriptif, bukan sukses diam-diam dengan data kosong.
func _on_attestation_request_completed(result_code: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if not _attestation_in_flight:
		return
	_attestation_in_flight = false
	var url := _pending_attestation_url
	_pending_attestation_url = ""
	var status := response_code
	var text := body.get_string_from_utf8()
	var data: Dictionary = {}
	if text.strip_edges() != "":
		var json := JSON.new()
		var parse_err := json.parse(text)
		if parse_err != OK:
			attestation_completed.emit(_make_result(false, status, {},
				"body respons bukan JSON sah dari POST %s "
				% url
				+ "(status=%d, result=%d): %s"
				% [status, result_code, json.get_error_message()]))
			return
		if json.data is Dictionary:
			data = json.data
		else:
			attestation_completed.emit(_make_result(false, status, {},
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
		attestation_completed.emit(_make_result(false, status, data, transport_error))
		return
	if status < 200 or status >= 300:
		var message := _server_error_message(data)
		if message == "":
			message = "HTTP %d dari server" % status
		else:
			message = "HTTP %d: %s" % [status, message]
		attestation_completed.emit(_make_result(false, status, data, message))
		return
	attestation_completed.emit(_make_result(true, status, data, ""))


## Penerima request_completed fetch assignment: parse body JSON
## secara aman lalu pancarkan assignment_fetched tepat satu kali.
## Kegagalan transport/status/parse dilaporkan lewat error deskriptif
## dengan data kosong, bukan sukses diam-diam. Body kosong juga
## error: assignment sah wajib membawa field peserta dan hash token.
func _on_assignment_request_completed(result_code: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if not _assignment_in_flight:
		return
	_assignment_in_flight = false
	var url := _pending_assignment_url
	_pending_assignment_url = ""
	var status := response_code
	var text := body.get_string_from_utf8()
	if text.strip_edges() == "":
		assignment_fetched.emit({}, "body respons assignment kosong dari GET %s "
			% url + "(status=%d, result=%d)" % [status, result_code])
		return
	var json := JSON.new()
	var parse_err := json.parse(text)
	if parse_err != OK:
		assignment_fetched.emit({}, "body respons bukan JSON sah dari GET %s "
			% url
			+ "(status=%d, result=%d): %s"
			% [status, result_code, json.get_error_message()])
		return
	if not (json.data is Dictionary):
		assignment_fetched.emit({}, "body JSON respons bukan objek dari GET %s "
			% url
			+ "(status=%d, result=%d, tipe=%s)"
			% [status, result_code, typeof(json.data)])
		return
	var data: Dictionary = json.data
	if result_code != HTTPRequest.RESULT_SUCCESS:
		var transport_error := ("request HTTP gagal dari GET %s "
			% url
			+ "(result=%d, status=%d)" % [result_code, status])
		var server_msg := _server_error_message(data)
		if server_msg != "":
			transport_error += ": " + server_msg
		assignment_fetched.emit({}, transport_error)
		return
	if status < 200 or status >= 300:
		var message := _server_error_message(data)
		if message == "":
			message = "HTTP %d dari server" % status
		else:
			message = "HTTP %d: %s" % [status, message]
		assignment_fetched.emit({}, message)
		return
	assignment_fetched.emit(data, "")


## Buat satu HTTPRequest child terpisah untuk atestasi verifikasi
## (timeout 30 detik) dan pakai ulang.
func _ensure_attestation_http() -> HTTPRequest:
	if _attestation_http == null:
		_attestation_http = HTTPRequest.new()
		_attestation_http.timeout = 30.0
		_attestation_http.request_completed.connect(
			_on_attestation_request_completed)
		add_child(_attestation_http)
	return _attestation_http


## Buat satu HTTPRequest child terpisah untuk fetch assignment
## (timeout 30 detik) dan pakai ulang.
func _ensure_assignment_http() -> HTTPRequest:
	if _assignment_http == null:
		_assignment_http = HTTPRequest.new()
		_assignment_http.timeout = 30.0
		_assignment_http.request_completed.connect(_on_assignment_request_completed)
		add_child(_assignment_http)
	return _assignment_http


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
