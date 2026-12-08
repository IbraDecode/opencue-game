class_name MatchRecorder
extends RefCounted
## Recorder replay persisten satu pertandingan sesi (format JSON, ADR 0002).
##
## Desain rekaman versi 2 (Dictionary yang diserialisasi lewat to_json()):
##
##   {
##       "format": "opencue-replay",
##       "version": 2,
##       "config_version": int,          # dari sesi saat begin()
##       "physics_config": {...},        # SEMUA field PhysicsConfig
##                                       # sesi (23 field, lihat
##                                       # PHYSICS_CONFIG_FIELDS)
##       "initial_state": Dictionary,    # snapshot_state_data() sesi
##                                       # tepat setelah reset_match()
##       "actions": [                    # satu entri per aksi sukses,
##           {"type": "shot",            #   tembakan dari hasil
##            "canonical": {...}},       #   canonical_shot sesi
##           {"type": "place",           #   penempatan bola cue
##            "pos": [x, y]}, ...        #   ball-in-hand sukses
##       ],
##       "final_state": Dictionary,      # snapshot_state_data() terkini
##                                       # saat to_json() dipanggil
##   }
##
## Alur pakai:
##   1. Pemanggil WAJIB me-reset sesi lebih dulu (session.reset_match()),
##      lalu memanggil begin(session). Recorder menyimpan referensi kuat
##      ke sesi (cukup untuk prototype; sesi dan recorder hidup bersama
##      dalam satu pertandingan), menyalin snapshot_state_data() sesi
##      saat itu sebagai initial_state, config_version-nya, dan seluruh
##      PhysicsConfig sesi (session.config, yang sudah dibekukan sesi
##      per pertandingan) sebagai physics_config.
##   2. Setiap tembakan HANYA lewat submit_and_record(params), yang
##      mendelegasikan ke session.submit_shot(params). Bila berhasil,
##      canonical_shot dari hasil submit_shot dicatat sebagai aksi
##      {"type": "shot", "canonical": ...}; params mentah tidak pernah
##      ditulis, sehingga replay mewarisi kuantisasi grid kanonik
##      ADR 0002 persis seperti yang benar-benar dipukul sesi.
##   3. Penempatan bola cue ball-in-hand HANYA lewat
##      place_and_record(pos), yang mendelegasikan ke
##      session.place_cue_ball(pos). Bila berhasil, aksi
##      {"type": "place", "pos": [x, y]} dicatat. Tanpa aksi place
##      ini, replay pertandingan yang memuat foul + ball-in-hand
##      akan berhenti karena submit_shot berikutnya ditolak sesi
##      replay (ball-in-hand masih tertunda).
##   4. to_json() menghasilkan string JSON lengkap termasuk final_state
##      terkini. Persistensi ke berkas (menulis/membaca file) adalah
##      urusan pemanggil; recorder sendiri hanya menyimpan rekaman di
##      memori sesi dan tidak menyentuh filesystem.
##   5. replay(json) membangun MatchSession baru dengan PhysicsConfig
##      dari rekaman (versi 2), memuat initial_state lewat
##      load_state_data() (harus berhasil), mengulang tiap aksi secara
##      berurutan — shot lewat pukul kanonik persis seperti
##      terekam (_submit_canonical_exact — bukan submit_shot(),
##      lihat komentar helper tsb), place lewat
##      place_cue_ball(Vector2 dari array) — lalu membandingkan
##      snapshot_state_data() akhir dengan final_state rekaman sebagai
##      Dictionary per kunci utama. Ketidakcocokan dilaporkan dengan
##      nama kunci pertama yang berbeda. Keberhasilan replay hanya
##      diklaim dalam satu build/proses yang sama, sesuai ADR 0002;
##      kesamaan lintas platform BELUM TERVERIFIKASI.
##   6. verify_replay_text(json, match_id, key, expected_signature)
##      adalah verifier bukti mandiri (static; replay() di atas tidak
##      berubah): ia menolak v1 untuk bukti, memutar ulang v2,
##      mewajibkan final_state game-over (winner slot 1/2 di level atas
##      snapshot sesi), menghitung SHA-256 atas string persis yang
##      diberikan, dan menghitung HMAC-SHA256 tuple
##      "%d|%d|%s|%d" % [match_id, winner, replay_hash,
##      config_version] -- tuple persis BackendReporter.sign_result().
##      Selain itu ia menerapkan gerbang manifest config: physics_config
##      rekaman yang lengkap+finite+dalam rentang wajib menghasilkan
##      sidik jari (config_fingerprint) yang sama dengan
##      CONFIG_MANIFEST[config_version]; tidak cocok adalah penolakan
##      tersendiri, terpisah dari keberhasilan replay().
##
## Kompatibilitas versi 1: replay() juga menerima rekaman lama
## {"version": 1, "shots": [canonical_shot, ...]} tanpa
## physics_config; untuk versi 1 dipakai PhysicsConfig default dan
## tiap entri shots diperlakukan sebagai aksi shot. Rekaman yang
## ditulis to_json() sekarang selalu versi 2.

## Nama format rekaman di kunci "format".
const FORMAT_NAME: String = "opencue-replay"

## Versi format rekaman yang ditulis to_json() di kunci "version".
const FORMAT_VERSION: int = 2

## Versi format lama yang masih diterima replay() (hanya dibaca).
const FORMAT_VERSION_V1: int = 1

## Seluruh field PhysicsConfig yang wajib terekam pada format v2,
## dalam urutan berkas game/physics/physics_config.gd. Daftar ini
## harus mencakup semua var PhysicsConfig: menambah field baru di
## PhysicsConfig tanpa menambahkannya di sini akan membuat replay
## v2 dari pertandingan dengan config baru itu tidak lengkap.
const PHYSICS_CONFIG_FIELDS: Array = [
	"gravity", "table_width", "table_height", "ball_radius",
	"ball_mass", "sliding_friction", "rolling_friction",
	"ball_restitution", "ball_friction", "cushion_restitution",
	"cushion_friction", "cushion_spin_retention", "spin_decay",
	"stop_speed", "slip_threshold", "max_strike_offset",
	"substep_dt", "pocket_capture_radius", "corner_pocket_mouth",
	"side_pocket_mouth", "corner_jaw_angle_deg", "side_jaw_angle_deg",
	"jaw_length",
]

## Manifest config manual: config_version -> sidik jari PhysicsConfig
## default build ini (config_fingerprint). Kunci 1 adalah
## MatchSession.CONFIG_VERSION kini. Nilai hex-nya dihitung dari
## PhysicsConfig.new() pada build yang sama lewat representasi
## str(value) GDScript. Cara menghitung ulang / memperbarui:
## jalankan skrip SceneTree headless sementara di luar repo
## (mis. /tmp) dengan --path game/ yang mencetak
## MatchRecorder.config_fingerprint(PhysicsConfig.new()), lalu
## baktikan hex hasilnya sebagai nilai kunci yang sesuai.
## BATAS: manifest hanya berlaku dalam satu build (ADR 0002) --
## representasi str(float) tidak dijamin stabil lintas build,
## platform, atau versi engine. Setiap perubahan default
## PhysicsConfig (beserta pengujian regresinya) atau perubahan
## build yang mengubah representasi itu wajib menghitung ulang
## nilai ini pada build yang sama; kegagalan mencocokkan adalah
## fail-closed di gerbang manifest verify_replay_text().
const CONFIG_MANIFEST: Dictionary = {1: "9268f7e2115f5b4b5c0de8c2651fd6bd9f21a6f8ba22ed342ebb35df1cb63d4e"}

var _session: MatchSession = null
var _begun: bool = false
var _config_version: int = 0
var _physics_config: Dictionary = {}
var _initial_state: Dictionary = {}
var _actions: Array = []


## Mulai merekam sesi yang SUDAH di-reset pemanggil (reset_match()
## harus dipanggil sebelum ini; MatchSession baru dari _init juga
## sudah ter-reset, tetapi urutan reset -> begin tetap kontraknya).
## Menyimpan initial_state = session.snapshot_state_data() saat ini
## (salinan dalam), config_version dari snapshot tersebut, dan
## seluruh PhysicsConfig sesi saat ini sebagai physics_config.
## Memanggil begin() lagi memulai rekaman baru dari nol.
func begin(session: MatchSession) -> void:
	if session == null:
		_session = null
		_begun = false
		_config_version = 0
		_physics_config = {}
		_initial_state = {}
		_actions = []
		return
	_session = session
	_physics_config = _physics_config_data(session.config)
	_initial_state = session.snapshot_state_data().duplicate(true)
	_config_version = int(
		_initial_state.get("config_version", MatchSession.CONFIG_VERSION))
	_actions = []
	_begun = true


## Delegasikan satu tembakan ke session.submit_shot(params) dan
## kembalikan hasil sesi apa adanya. Bila berhasil (ok == true) dan
## hasil memuat canonical_shot Dictionary, salinan canonical_shot
## itu ditambahkan sebagai aksi {"type": "shot", "canonical": ...}
## ke daftar actions rekaman; params mentah tidak dicatat. Tembakan
## yang ditolak sesi tidak mengubah rekaman dan tidak me-mutasi
## sesi (jaminan submit_shot).
func submit_and_record(params: Dictionary) -> Dictionary:
	if _session == null or not _begun:
		return {
			"ok": false,
			"error": "Recorder belum begin(sesi); panggil begin() setelah reset_match() lebih dulu.",
		}
	var result: Dictionary = _session.submit_shot(params)
	if bool(result.get("ok", false)):
		var canonical: Variant = result.get("canonical_shot", null)
		if canonical is Dictionary:
			_actions.append({
				"type": "shot",
				"canonical": (canonical as Dictionary).duplicate(true),
			})
	return result


## Delegasikan satu penempatan bola cue ball-in-hand ke
## session.place_cue_ball(pos) dan kembalikan hasil sesi apa
## adanya. Bila berhasil (ok == true), aksi
## {"type": "place", "pos": [x, y]} ditambahkan ke daftar actions
## rekaman. Penempatan yang ditolak sesi tidak mengubah rekaman
## dan tidak me-mutasi sesi (jaminan place_cue_ball).
func place_and_record(pos: Vector2) -> Dictionary:
	if _session == null or not _begun:
		return {
			"ok": false,
			"error": "Recorder belum begin(sesi); panggil begin() setelah reset_match() lebih dulu.",
		}
	var result: Dictionary = _session.place_cue_ball(pos)
	if bool(result.get("ok", false)):
		_actions.append({
			"type": "place",
			"pos": [pos.x, pos.y],
		})
	return result


## Serialisasi rekaman lengkap versi 2 ke JSON, dengan final_state
## dihitung dari sesi terkini pada saat panggilan ini. Recorder
## yang belum pernah begin() menghasilkan rekaman kosong berformat
## sama dengan initial_state/final_state/physics_config Dictionary
## kosong dan config_version 0.
func to_json() -> String:
	# full_precision = true: angka state adalah double, dan presisi
	# bawaan JSON.stringify memotongnya sehingga nilai posisi dapat
	# berubah jauh di bawah presisi float. Dengan presisi penuh
	# teks JSON tetap JSON biasa dengan digit sebanyak mungkin;
	# perbandingan replay() menormalkan kedua sisi lewat round-trip
	# JSON yang sama untuk meniadakan sisa artefak parse (lihat
	# replay()), jadi klaimnya bukan round-trip double yang persis.
	return JSON.stringify(_current_record(), "", true, true)


## Putar ulang string JSON rekaman pada MatchSession baru dan
## verifikasi hasil akhirnya terhadap final_state rekaman.
## Menerima format versi 2 (physics_config lengkap + actions) dan
## format versi 1 lama (shots canonical langsung, tanpa
## physics_config — dipakai PhysicsConfig default).
##
## Mengembalikan Dictionary:
##   {"ok": bool, "reason": String, "error": String (sama dengan
##    reason bila gagal), "final_state": Dictionary}
## "final_state" adalah snapshot_state_data() sesi replay sesudah
## semua aksi (Dictionary kosong bila JSON/initial_state gagal
## dimuat sebelum sesi replay dapat berjalan).
##
## Kegagalan berhenti pada tahap pertama yang gagal, tanpa crash:
## parse JSON, bentuk/format/version/config_version rekaman,
## kelengkapan physics_config (v2), muat initial_state, bentuk
## aksi/canonical_shot/pos, penolakan submit_shot atau
## place_cue_ball saat replay (reason menyebut indeks aksi yang
## gagal), atau beda nilai final_state (reason menyebut kunci
## utama pertama yang berbeda).
static func replay(replay_json: String) -> Dictionary:
	# Batas ukuran masukan tak tepercaya (audit arsitek): rekaman
	# pertandingan loopback jauh di bawah batas ini.
	if replay_json.length() > 10000000:
		return _failure("JSON replay melebihi batas ukuran 10 juta karakter.", {})
	var parsed: Variant = JSON.parse_string(replay_json)
	if parsed == null:
		return _failure("Gagal parse JSON replay.", {})
	if not (parsed is Dictionary):
		return _failure("JSON replay harus berupa object/Dictionary di tingkat atas.", {})
	var record: Dictionary = parsed

	if str(record.get("format", "")) != FORMAT_NAME:
		return _failure(
			"Format replay tidak dikenal pada kunci 'format': %s (diharapkan '%s')."
				% [str(record.get("format", "<kosong>")), FORMAT_NAME], {})
	var version_conv := _int_value(record.get("version", null))
	if not bool(version_conv[0]) \
			or (int(version_conv[1]) != FORMAT_VERSION_V1 \
				and int(version_conv[1]) != FORMAT_VERSION):
		return _failure(
			"Versi replay pada kunci 'version' tidak didukung: %s (diharapkan %d atau %d)."
				% [str(record.get("version", "<kosong>")),
					FORMAT_VERSION_V1, FORMAT_VERSION], {})
	var version := int(version_conv[1])
	var config_conv := _int_value(record.get("config_version", null))
	if not bool(config_conv[0]) \
			or int(config_conv[1]) != MatchSession.CONFIG_VERSION:
		return _failure(
			"config_version replay pada kunci 'config_version' tidak cocok: %s (sesi kini %d)."
				% [str(record.get("config_version", "<kosong>")),
					MatchSession.CONFIG_VERSION], {})
	if not (record.get("initial_state", null) is Dictionary):
		return _failure("Kunci 'initial_state' replay harus berupa Dictionary.", {})
	if not (record.get("final_state", null) is Dictionary):
		return _failure("Kunci 'final_state' replay harus berupa Dictionary.", {})

	# Bangun daftar aksi yang dinormalkan ke bentuk v2 dan config
	# yang dipakai sesi replay, sesuai versi rekaman.
	var actions_key := "actions"
	var actions_to_run: Array = []
	var record_config: PhysicsConfig = null
	if version == FORMAT_VERSION_V1:
		if not (record.get("shots", null) is Array):
			return _failure("Kunci 'shots' replay versi 1 harus berupa Array.", {})
		actions_key = "shots"
		record_config = PhysicsConfig.new()
		for entry_variant in record["shots"]:
			actions_to_run.append({
				"type": "shot",
				"canonical": entry_variant,
			})
	else:
		var cfg_conv := _physics_config_from_data(
			record.get("physics_config", null))
		if not bool(cfg_conv[0]):
			return _failure(
				"Kunci 'physics_config' replay versi 2 tidak lengkap atau tidak valid pada field '%s'."
					% str(cfg_conv[2]), {})
		record_config = cfg_conv[1]
		if not (record.get("actions", null) is Array):
			return _failure("Kunci 'actions' replay versi 2 harus berupa Array.", {})
		actions_to_run = record["actions"]

	var session := MatchSession.new(record_config)
	if not session.load_state_data(record["initial_state"]):
		return _failure(
			"initial_state replay tidak dapat dimuat ke MatchSession baru (kunci 'initial_state').",
			{})

	for index in actions_to_run.size():
		var entry: Variant = actions_to_run[index]
		if not (entry is Dictionary):
			return _failure(
				"Aksi ke-%d (%s[%d]) replay harus berupa Dictionary."
					% [index + 1, actions_key, index],
				session.snapshot_state_data())
		var action: Dictionary = entry
		var action_type := str(action.get("type", ""))
		if action_type == "shot":
			var canonical_raw: Variant = action.get("canonical", null)
			if not (canonical_raw is Dictionary):
				return _failure(
					"Aksi ke-%d (%s[%d], shot) tidak valid: 'canonical' harus berupa Dictionary canonical_shot."
						% [index + 1, actions_key, index],
					session.snapshot_state_data())
			var shot: Dictionary = canonical_raw
			var dir_conv := _number_array(shot.get("direction", null), 2)
			if not bool(dir_conv[0]):
				return _failure(
					"Aksi ke-%d (%s[%d], shot) tidak valid: 'direction' harus array [x, y] berisi dua angka finite."
						% [index + 1, actions_key, index],
					session.snapshot_state_data())
			var off_conv := _number_array(shot.get("strike_offset", null), 2)
			if not bool(off_conv[0]):
				return _failure(
					"Aksi ke-%d (%s[%d], shot) tidak valid: 'strike_offset' harus array [x, y] berisi dua angka finite."
						% [index + 1, actions_key, index],
					session.snapshot_state_data())
			var speed_raw: Variant = shot.get("speed", null)
			if not _is_finite_number(speed_raw):
				return _failure(
					"Aksi ke-%d (%s[%d], shot) tidak valid: 'speed' harus angka yang finite."
						% [index + 1, actions_key, index],
					session.snapshot_state_data())
			var dir_arr: Array = dir_conv[1]
			var off_arr: Array = off_conv[1]
			# Pukul kanonik PERSIS seperti terekam, tanpa melewati
			# kuantisasi submit_shot(): kuantisasi sesi (normalisasi
			# arah lalu pembulatan komponen ke grid 0,0001) TIDAK
			# idempoten untuk sebagian arah kanonik — vektor kanonik
			# panjangnya bukan tepat 1 karena pembulatan grid awal,
			# sehingga normalisasi ulang dapat menggeser komponen
			# melewati batas grid (terbukti pada suite pertandingan
			# penuh: kanonik [-0,9518, -0,3069] berubah menjadi
			# [-0,9517, -0,3069] dan replay menyimpang). Helper di
			# bawah memvalidasi dengan syarat yang sama seperti
			# submit_shot lalu memukul skalar kanonik yang
			# direkonstruksi persis dari gridnya.
			var result: Dictionary = _submit_canonical_exact(session,
				dir_arr, float(speed_raw), off_arr)
			if not bool(result.get("ok", false)):
				return _failure(
					"Aksi ke-%d (%s[%d], shot) ditolak saat replay: %s"
						% [index + 1, actions_key, index,
							str(result.get("error", "penolakan tanpa pesan"))],
					session.snapshot_state_data())
		elif action_type == "place":
			var pos_conv := _number_array(action.get("pos", null), 2)
			if not bool(pos_conv[0]):
				return _failure(
					"Aksi ke-%d (%s[%d], place) tidak valid: 'pos' harus array [x, y] berisi dua angka finite."
						% [index + 1, actions_key, index],
					session.snapshot_state_data())
			var pos_arr: Array = pos_conv[1]
			var place_result: Dictionary = session.place_cue_ball(
				Vector2(float(pos_arr[0]), float(pos_arr[1])))
			if not bool(place_result.get("ok", false)):
				return _failure(
					"Aksi ke-%d (%s[%d], place) ditolak saat replay: %s"
						% [index + 1, actions_key, index,
							str(place_result.get("error", "penolakan tanpa pesan"))],
					session.snapshot_state_data())
		else:
			return _failure(
				"Aksi ke-%d (%s[%d]) replay tidak dikenal: type='%s' (diharapkan 'shot' atau 'place')."
					% [index + 1, actions_key, index, action_type],
				session.snapshot_state_data())

	var actual: Dictionary = session.snapshot_state_data()
	# Bandingkan kedua sisi setelah dinormalkan lewat round-trip JSON
	# yang sama (stringify full precision lalu parse_string): teks
	# final_state rekaman memang sudah melewati jalur itu, sedangkan
	# snapshot sesi langsung membawa int (id 0) dan double asli.
	# Tanpa normalisasi bersama, artefak representasi JSON — parse
	# mengubah angka bulat menjadi float, dan parser JSON tidak
	# selalu mengembalikan double terdekat untuk teks 17 digit
	# (selisih 1 ulp double teramati pada posisi bola) — dilaporkan
	# sebagai beda nilai. Setelah normalisasi, yang dibandingkan
	# adalah representasi JSON persisten yang benar-benar disimpan
	# berkas; final_state yang dikembalikan tetap snapshot sesi
	# mentah (actual), bukan salinan ternormalisasi.
	var expected: Dictionary = _json_normalized(record["final_state"])
	var actual_normalized: Dictionary = _json_normalized(actual)
	var differing_key := _first_differing_key(expected, actual_normalized)
	if differing_key != "":
		return _failure(
			"final_state hasil replay berbeda pada kunci '%s'." % differing_key,
			actual)
	return {
		"ok": true,
		"reason": "Replay berhasil: final_state sama persis dengan rekaman.",
		"final_state": actual,
	}

## SHA-256 atas text.to_utf8_buffer() sebagai hex lowercase 64
## karakter. Konstruksi dan cabang gagalnya meniru persis
## BackendReporter.sha256_hex(): "" hanya bila HashingContext gagal
## dimulai atau update ditolak engine.
static func sha256_hex(text: String) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if ctx.update(text.to_utf8_buffer()) != OK:
		return ""
	return ctx.finish().hex_encode().to_lower()

## Sidik jari kanonik satu PhysicsConfig: string "field=value;"
## untuk semua field PHYSICS_CONFIG_FIELDS terurut alfabetis nama
## field, nilai diformat dengan str(value) GDScript apa adanya,
## lalu SHA-256 hex (sha256_hex di atas). Daftar field diambil
## dari konstanta PHYSICS_CONFIG_FIELDS yang sama dengan daftar
## kelengkapan rekaman v2, agar daftar sidik jari ini tidak drift
## dari daftar field rekaman. cfg null diperlakukan sebagai
## PhysicsConfig.new() default.
## BATAS: representasi str(value) hanya stabil dalam satu build
## yang sama (ADR 0002), jadi sidik jari ini dan CONFIG_MANIFEST
## hanya berlaku untuk build yang menghitungnya; kesamaan lintas
## build/platform BELUM TERVERIFIKASI sama.
static func config_fingerprint(cfg: PhysicsConfig) -> String:
	var cfg_safe := cfg if cfg != null else PhysicsConfig.new()
	var fields: Array = []
	for field_variant in PHYSICS_CONFIG_FIELDS:
		fields.append(str(field_variant))
	fields.sort()
	var kanonik := ""
	for field_variant in fields:
		var field := str(field_variant)
		kanonik += "%s=%s;" % [field, str(cfg_safe.get(field))]
	return sha256_hex(kanonik)


## HMAC-SHA256 hex lowercase atas message dengan kunci key (keduanya
## byte UTF-8). Meniru BackendReporter.sign_result(): kunci kosong
## mengembalikan "" TANPA memanggil hmac_digest (engine menolak
## kunci kosong), dan digest kosong juga "".
static func _hmac_sha256_hex(key: String, message: String) -> String:
	if key == "":
		return ""
	var crypto := Crypto.new()
	var digest := crypto.hmac_digest(HashingContext.HASH_SHA256,
		key.to_utf8_buffer(), message.to_utf8_buffer())
	if digest.is_empty():
		return ""
	return digest.hex_encode().to_lower()


## Bandingkan dua hex secara lowercase tanpa berhenti pada karakter
## pertama yang beda: semua byte diakumulasi lewat XOR-OR, sehingga
## waktu tidak membocorkan posisi perbedaan pertama (constant-time-
## ish; GDScript tidak memberi jaminan constant-time penuh, dan
## panjang tetap terbaca dari hasil != lebih awal).
static func _signature_equal_lowercase(left: String, right: String) -> bool:
	var a := left.to_lower().to_utf8_buffer()
	var b := right.to_lower().to_utf8_buffer()
	if a.size() != b.size():
		return false
	var diff := 0
	for i in range(a.size()):
		diff |= a[i] ^ b[i]
	return diff == 0


static func _verify_result(ok: bool, reason: String, replay_hash: String,
		signature_expected: String, winner_id: int, config_version: int,
		shot_count: int, config_fingerprint: String = "") -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"replay_hash": replay_hash,
		"signature_expected": signature_expected,
		"winner_id": winner_id,
		"config_version": config_version,
		"shot_count": shot_count,
		"config_fingerprint": config_fingerprint,
	}


## Verifikasi mandiri satu teks replay sebagai bukti hasil game-over.
##
## Berbeda dengan replay() (playback, yang tetap menerima v1), fungsi
## ini adalah gerbang bukti: rekaman v1 DITOLAK di sini karena v1
## tidak memuat physics_config penuh, sehingga tidak cukup kuat
## untuk dipakai sebagai bukti hasil pertandingan. Hanya format
## "opencue-replay" version 2 yang diterima, dan config_version
## rekaman wajib sama dengan MatchSession.CONFIG_VERSION sesi kini.
##
## Winner dibaca dari final_state["winner"] di LEVEL ATAS: final_state
## rekaman v2 adalah snapshot_state_data() sesi (match_session.gd),
## yang menaruh "winner" (rules.winner_player: 0 bila belum selesai,
## 1/2 bila game over), "game_over", dan "current_player" sebagai
## kunci level atas Dictionary snapshot -- jadi tidak perlu turunan
## dari current_player+game_over. Karena replay() yang sukses sudah
## membuktikan final_state rekaman sama persis dengan snapshot hasil
## putar ulang, winner rekaman ini sama dengan winner sesi replay.
## Untuk bukti game-over winner wajib 1 atau 2; winner 0 berarti
## rekaman belum game over dan ditolak.
##
## replay_hash adalah SHA-256 atas replay_json PERSIS string yang
## diberikan (whitespace dan urutan kunci ikut menentukan hash;
## jangan restringify sebelum memanggil fungsi ini bila hash harus
## cocok dengan hash producer atas string kanonik recorder).
## signature_expected adalah HMAC-SHA256 hex lowercase dengan kunci
## key atas pesan persis "%d|%d|%s|%d" % [match_id, winner,
## replay_hash, config_version] -- tuple yang sama persis dengan
## BackendReporter.sign_result(match_id, winner_id, replay_hash,
## config_version, server_token). PERHATIAN domain winner:
## sign_result() sendiri netral (menghitung tuple dari argumennya),
## tetapi pemanggilnya di server_main.gd mengisi winner_id dengan ID
## pemain backend hasil mapping dari slot sesi, sedangkan fungsi ini
## memakai winner slot sesi (1/2) dari final_state. Keduanya sama
## hanya bila mapping slot->ID backend itu identitas; lihat laporan
## tugas verifier untuk temuan ini. Kunci kosong menghasilkan
## signature_expected "" (meniru sign_result); bila expected_signature
## non-kosong, "" itu tidak akan cocok sehingga verifikasi gagal.
##
## Mengembalikan Dictionary berbentuk selalu sama:
##   {"ok": bool, "reason": String, "replay_hash": String,
##    "signature_expected": String, "winner_id": int,
##    "config_version": int, "shot_count": int,
##    "config_fingerprint": String}
## Bidang diisi sebaik mungkin mengikuti tahap yang tercapai:
## replay_hash terisi setelah batas ukuran lolos; config_version
## adalah nilai rekaman bila bilangan bulat yang sah (walau gagal di
## tahap versi/config); winner_id/shot_count/signature_expected
## terisi setelah versi 2 + config cocok dan winner final_state sah
## 0..2 terbaca. shot_count adalah jumlah entri actions rekaman.
## config_fingerprint terisi setelah physics_config rekaman lolos
## validasi lengkap+finite+rentang (helper _physics_config_from_data)
## dan sidik jarinya dihitung untuk gerbang manifest; ia ikut pada
## hasil sukses dan pada kegagalan sesudah tahap itu, dan kosong
## bila tahap itu belum tercapai. Gerbang manifest menolak
## (ok=false, alasan "physics_config rekaman tidak cocok manifest
## config_version <n> (sidik jari beda)") bila sidik jari rekaman
## tidak sama dengan CONFIG_MANIFEST[config_version]; manifest
## yang hilang untuk suatu config_version juga fail-closed.
## Kegagalan berhenti tanpa crash dengan alasan Bahasa Indonesia.
static func verify_replay_text(replay_json: String, match_id: int,
		key: String, expected_signature: String = "",
		backend_winner_id: int = 0, allow_in_progress: bool = false) -> Dictionary:
	# Batas ukuran yang sama dengan replay(): teks tak tepercaya
	# tidak di-parse tanpa batas; rekor pertandingan loopback jauh
	# di bawah batas ini. Ditolak sebelum hash/parse agar kerja
	# verifier pada masukan raksasa tetap terbatas.
	if replay_json.length() > 10000000:
		return _verify_result(false,
			"JSON replay melebihi batas ukuran 10 juta karakter (batas yang sama dengan replay()); verifier menolak sebelum parse.",
			"", "", 0, 0, 0)
	var replay_hash := sha256_hex(replay_json)
	if replay_hash == "":
		return _verify_result(false,
			"Gagal menghitung SHA-256 replay.", "", "", 0, 0, 0)
	var parsed: Variant = JSON.parse_string(replay_json)
	if parsed == null:
		return _verify_result(false,
			"Gagal parse JSON replay.", replay_hash, "", 0, 0, 0)
	if not (parsed is Dictionary):
		return _verify_result(false,
			"JSON replay harus berupa object/Dictionary di tingkat atas.",
			replay_hash, "", 0, 0, 0)
	var record: Dictionary = parsed
	if str(record.get("format", "")) != FORMAT_NAME:
		return _verify_result(false,
			"Format replay tidak dikenal pada kunci 'format': %s (diharapkan '%s')."
				% [str(record.get("format", "<kosong>")), FORMAT_NAME],
			replay_hash, "", 0, 0, 0)
	var config_early_conv := _int_value(record.get("config_version", null))
	var config_early := int(config_early_conv[1]) \
		if bool(config_early_conv[0]) else 0
	var version_conv := _int_value(record.get("version", null))
	if not bool(version_conv[0]) or int(version_conv[1]) != FORMAT_VERSION:
		var version_is_v1 := bool(version_conv[0]) \
			and int(version_conv[1]) == FORMAT_VERSION_V1
		if version_is_v1:
			return _verify_result(false,
				"Versi replay v1 (version=1) ditolak untuk bukti: verifier hanya menerima version 2 yang memuat physics_config penuh.",
				replay_hash, "", 0, config_early, 0)
		return _verify_result(false,
			"Versi replay pada kunci 'version' tidak didukung untuk bukti: %s (diharapkan %d; v1 ditolak untuk bukti)."
				% [str(record.get("version", "<kosong>")), FORMAT_VERSION],
			replay_hash, "", 0, config_early, 0)
	var config_conv := _int_value(record.get("config_version", null))
	if not bool(config_conv[0]) \
			or int(config_conv[1]) != MatchSession.CONFIG_VERSION:
		return _verify_result(false,
			"config_version replay pada kunci 'config_version' tidak cocok: %s (sesi kini %d)."
				% [str(record.get("config_version", "<kosong>")),
					MatchSession.CONFIG_VERSION],
			replay_hash, "", 0, config_early, 0)
	var config_version := int(config_conv[1])
	var shot_count := 0
	var actions_value: Variant = record.get("actions", null)
	if actions_value is Array:
		shot_count = (actions_value as Array).size()
	var final_state_value: Variant = record.get("final_state", null)
	if not (final_state_value is Dictionary):
		return _verify_result(false,
			"Kunci 'final_state' replay harus berupa Dictionary untuk membaca winner.",
			replay_hash, "", 0, config_version, shot_count)
	var final_state: Dictionary = final_state_value
	var winner_conv := _int_value(final_state.get("winner", null))
	if not bool(winner_conv[0]) or int(winner_conv[1]) < 0 \
			or int(winner_conv[1]) > 2:
		return _verify_result(false,
			"winner pada final_state replay harus bilangan bulat 0..2 pada kunci level atas 'winner'; ditemukan: %s."
				% str(final_state.get("winner", "<kosong>")),
			replay_hash, "", 0, config_version, shot_count)
	var winner := int(winner_conv[1])
	# Domain tanda tangan adalah player_id BACKEND (yang diverifikasi
	# server backend), bukan slot sesi. Pemanggil bukti WAJIB
	# meneruskan backend_winner_id dari assignment; fallback diam-diam
	# ke winner slot dihapus (audit arsitek) karena dapat menyamarkan
	# pemetaan slot->peserta yang salah.
	if backend_winner_id <= 0:
		return _verify_result(false,
			"backend_winner_id wajib diteruskan pemanggil bukti (player_id backend dari assignment); fallback winner slot tidak diterima untuk bukti.",
			replay_hash, "", winner, config_version, shot_count)
	var effective_winner := backend_winner_id
	var signature_expected := _hmac_sha256_hex(key,
		"%d|%d|%s|%d" % [match_id, effective_winner, replay_hash, config_version])
	var signature_mismatch := false
	if expected_signature != "":
		signature_mismatch = not _signature_equal_lowercase(
			expected_signature, signature_expected)
	# Gerbang manifest config (terpisah dari replay()): physics_config
	# rekaman wajib lolos validasi lengkap+finite+rentang lewat helper
	# yang sama dengan replay(), lalu sidik jarinya wajib sama dengan
	# CONFIG_MANIFEST[config_version]. Bila config tidak valid, sidik
	# jari tetap "" dan replay() di bawah yang gagal dengan alasan
	# kelengkapan/rentang seperti sebelumnya; bila valid tetapi beda
	# manifest, ditolak di sini walau signature benar untuk teksnya
	# dan walau replay() sendiri lolos.
	var sidik_jari_config := ""
	var cfg_manifest_conv := _physics_config_from_data(
		record.get("physics_config", null))
	if bool(cfg_manifest_conv[0]):
		var cfg_rekaman: PhysicsConfig = cfg_manifest_conv[1]
		sidik_jari_config = config_fingerprint(cfg_rekaman)
		var manifest_expected := str(CONFIG_MANIFEST.get(config_version, ""))
		if manifest_expected == "" or sidik_jari_config != manifest_expected:
			return _verify_result(false,
				"physics_config rekaman tidak cocok manifest config_version %d (sidik jari beda)."
					% config_version,
				replay_hash, signature_expected, winner, config_version,
				shot_count, sidik_jari_config)
	var replay_result := replay(replay_json)
	if not bool(replay_result.get("ok", false)):
		var replay_reason := "Replay ulang gagal: %s" % str(
			replay_result.get("reason",
				replay_result.get("error", "penolakan tanpa pesan")))
		if signature_mismatch:
			replay_reason += " Tanda tangan juga tidak cocok untuk hash replay ini."
		return _verify_result(false, replay_reason, replay_hash,
			signature_expected, winner, config_version, shot_count,
			sidik_jari_config)
	if winner == 0 and not allow_in_progress:
		var belum_reason := "rekaman belum game over: winner=0 pada final_state replay (bukti game-over memerlukan winner 1 atau 2)."
		if signature_mismatch:
			belum_reason += " Tanda tangan juga tidak cocok untuk hash replay ini."
		return _verify_result(false, belum_reason, replay_hash,
			signature_expected, winner, config_version, shot_count,
			sidik_jari_config)
	if signature_mismatch:
		return _verify_result(false,
			"Tanda tangan tidak cocok: expected_signature bukan HMAC-SHA256 tuple match_id|winner|replay_hash|config_version dengan kunci yang diberikan.",
			replay_hash, signature_expected, winner, config_version,
			shot_count, sidik_jari_config)
	var alasan_sukses := "Verifikasi replay berhasil: putar ulang sama dengan final_state, winner game-over terkonfirmasi, dan tanda tangan cocok bila diberikan."
	if winner == 0:
		alasan_sukses = "Verifikasi replay in-progress berhasil: putar ulang sama dengan final_state; rekaman belum game over (diterima pemanggil via allow_in_progress)."
	var sukses := _verify_result(true, alasan_sukses,
		replay_hash, signature_expected, winner, config_version, shot_count,
		sidik_jari_config)
	sukses["backend_winner_id"] = effective_winner
	sukses["slot_winner_id"] = winner
	return sukses


## Pukul satu canonical_shot terekam pada sesi replay PERSIS dengan
## skalar kanoniknya, tanpa kuantisasi ulang submit_shot().
##
## Mengapa tidak lewat session.submit_shot()? Kuantisasi sesi
## menormalisasi arah yang diserahkan lalu membulatkan komponennya
## ke grid 0,0001. Vektor kanonik hasil pembulatan itu panjangnya
## bukan tepat 1 (galat pembulatan komponen), sehingga menyerahkan
## vektor kanonik ke submit_shot() lagi menormalisasi ulang dan
## dapat menggeser komponen melewati batas grid — kuantisasi itu
## TIDAK idempoten. Bukti kegagalan (suite pertandingan penuh):
## kanonik tembakan ke-7 [-0,9518, -0,3069] berubah menjadi
## [-0,9517, -0,3069] pada replay, lintasan menyimpang, dan replay
## berhenti di tembakan berikutnya karena rules replay menyatakan
## foul yang tidak terjadi pada sesi asal. Recorder menyimpan
## kanonik dengan benar; jalur replay-lah yang harus memukul
## kanonik itu apa adanya, seperti yang dipukul sesi asal.
##
## Skalar kanonik direkonstruksi dengan kuantisasi grid mentah per
## komponen (direction 0,0001; speed/strike_offset 0,01 — persis
## grid MatchSession, TANPA normalisasi arah): untuk rekaman sah
## hasilnya identik dengan skalar kanonik asal (dan meniadakan
## selisih 1 ulp parse JSON pada angka grid), lalu vektor yang
## sama persis dengan yang dibangun sesi asal diteruskan ke
## sim.cue_strike() (yang menormalisasi internal, sama seperti
## jalur asal). Validasi penolakan meniru begin_shot()/
## submit_shot() satu per satu (game_over, ball-in-hand tertunda,
## tembakan aktif, direction finite/panjang minimum, rentang
## speed, magnitudo strike_offset, cue aktif, semua settled)
## dengan pesan yang sama, sehingga rekaman rusak tetap gagal
## replay beralasan, bukan diterima diam-diam. Langkah sesudah
## pukulan meniru submit_shot() persis: step_once() sampai
## settled dengan batas substep yang sama, lalu complete_shot().
## Field privat sesi (_canonical_shot, _shot_event_start,
## _shot_is_break, _shot_active, _frame_accumulator) ditulis
## seperti yang dilakukan begin_shot() sesudah cue_strike
## berhasil; GDScript tidak menegakkan privasi, dan penulisan ini
## terkurung di helper replay ini.
static func _submit_canonical_exact(session: MatchSession, dir_arr: Array,
		speed_raw: float, off_arr: Array) -> Dictionary:
	if session.sim == null or session.rules == null:
		return {"ok": false, "error": "Sesi pertandingan belum dimulai."}
	if session.rules.game_over:
		return {"ok": false, "error": "Pertandingan sudah selesai; tembakan ditolak."}
	if session.has_ball_in_hand_pending():
		return {"ok": false, "error": "Bola di tangan: tempatkan bola cue dengan place_cue_ball() sebelum menembak."}
	if session._shot_active:
		return {"ok": false, "error": "Tembakan masih aktif; selesaikan tembakan dengan complete_shot() sebelum menembak lagi."}
	var dir_x := _quantize_grid_exact(float(dir_arr[0]), 10000.0)
	var dir_y := _quantize_grid_exact(float(dir_arr[1]), 10000.0)
	var direction := Vector2(dir_x, dir_y)
	if not direction.is_finite():
		return {"ok": false, "error": "Direction wajib berupa Vector2 yang finite."}
	if direction.length() <= MatchSession.MIN_DIRECTION_LENGTH:
		return {"ok": false, "error": "Panjang direction harus lebih dari 0,001."}
	var speed := _quantize_grid_exact(speed_raw, 100.0)
	if not _is_finite_number(speed) or speed <= 0.0 \
			or speed > MatchSession.MAX_SHOT_SPEED:
		return {"ok": false, "error": "Speed harus lebih dari 0 dan paling tinggi 12,0."}
	var off_x := _quantize_grid_exact(float(off_arr[0]), 100.0)
	var off_y := _quantize_grid_exact(float(off_arr[1]), 100.0)
	var strike_offset := Vector2(off_x, off_y)
	if not strike_offset.is_finite():
		return {"ok": false, "error": "Strike offset wajib berupa Vector2 yang finite."}
	if strike_offset.length() > session.config.max_strike_offset + 1e-9:
		return {"ok": false, "error": "Magnitudo strike offset melebihi batas yang diizinkan."}
	var cue: BallState = session.sim.get_ball(0)
	if cue == null or not cue.active:
		return {"ok": false, "error": "Bola cue tidak aktif; tembakan ditolak."}
	if not session.sim.all_settled():
		return {"ok": false, "error": "Bola masih bergerak; tembakan ditolak."}
	var shot_is_break: bool = session.is_next_shot_break()
	var event_start: int = session.sim.events.size()
	if not session.sim.cue_strike(0, direction, speed, strike_offset):
		return {"ok": false, "error": "Bola cue tidak dapat dipukul."}
	session._canonical_shot = {
		"direction": [dir_x, dir_y],
		"speed": speed,
		"strike_offset": [off_x, off_y],
	}
	session._shot_event_start = event_start
	session._shot_is_break = shot_is_break
	session._shot_active = true
	session._frame_accumulator = 0.0
	var max_steps := 0
	if session.config != null and session.config.substep_dt > 0.0:
		max_steps = int(ceil(MatchSession.MAX_SHOT_SECONDS
			/ session.config.substep_dt))
	var steps_done := 0
	while steps_done < max_steps and not session.sim.all_settled():
		session.step_once()
		steps_done += 1
	return session.complete_shot()


## Bulatkan value ke grid 1/scale (round(value * scale) / scale)
## seperti kuantisasi kanonik MatchSession; -0,0 dinormalisasi
## menjadi 0,0. Dipakai hanya untuk merekonstruksi skalar
## kanonik terekam dari hasil parse JSON (lihat
## _submit_canonical_exact).
static func _quantize_grid_exact(value: float, scale: float) -> float:
	var quantized := roundf(value * scale) / scale
	if quantized == 0.0:
		return 0.0
	return quantized


## Rekaman Dictionary saat ini; final_state selalu snapshot sesi
## terkini (bukan cache saat submit terakhir).
func _current_record() -> Dictionary:
	var final_state: Dictionary = {}
	if _session != null and _begun:
		final_state = _session.snapshot_state_data()
	elif _begun:
		final_state = _initial_state.duplicate(true)
	return {
		"format": FORMAT_NAME,
		"version": FORMAT_VERSION,
		"config_version": _config_version,
		"physics_config": _physics_config.duplicate(true),
		"initial_state": _initial_state.duplicate(true),
		"actions": _actions.duplicate(true),
		"final_state": final_state,
	}


## Seluruh field PhysicsConfig sebagai Dictionary data polos.
## Urutan kunci mengikuti PHYSICS_CONFIG_FIELDS; nilai dibaca
## eksplisit per field agar nama field yang salah langsung gagal
## saat kompilasi GDScript, bukan diam-diam hilang dari rekaman.
static func _physics_config_data(config: PhysicsConfig) -> Dictionary:
	var cfg := config if config != null else PhysicsConfig.new()
	return {
		"gravity": cfg.gravity,
		"table_width": cfg.table_width,
		"table_height": cfg.table_height,
		"ball_radius": cfg.ball_radius,
		"ball_mass": cfg.ball_mass,
		"sliding_friction": cfg.sliding_friction,
		"rolling_friction": cfg.rolling_friction,
		"ball_restitution": cfg.ball_restitution,
		"ball_friction": cfg.ball_friction,
		"cushion_restitution": cfg.cushion_restitution,
		"cushion_friction": cfg.cushion_friction,
		"cushion_spin_retention": cfg.cushion_spin_retention,
		"spin_decay": cfg.spin_decay,
		"stop_speed": cfg.stop_speed,
		"slip_threshold": cfg.slip_threshold,
		"max_strike_offset": cfg.max_strike_offset,
		"substep_dt": cfg.substep_dt,
		"pocket_capture_radius": cfg.pocket_capture_radius,
		"corner_pocket_mouth": cfg.corner_pocket_mouth,
		"side_pocket_mouth": cfg.side_pocket_mouth,
		"corner_jaw_angle_deg": cfg.corner_jaw_angle_deg,
		"side_jaw_angle_deg": cfg.side_jaw_angle_deg,
		"jaw_length": cfg.jaw_length,
	}


## Bangun PhysicsConfig dari Dictionary physics_config rekaman v2.
## Semua field PHYSICS_CONFIG_FIELDS wajib ada dan bernilai angka
## finite; field pertama yang hilang/rusak dilaporkan. Mengembalikan
## [berhasil, PhysicsConfig atau null, nama_field_salah_atau_""].
static func _physics_config_from_data(raw: Variant) -> Array:
	if not (raw is Dictionary):
		return [false, null, "<bukan Dictionary>"]
	var data: Dictionary = raw
	var cfg := PhysicsConfig.new()
	for field_variant in PHYSICS_CONFIG_FIELDS:
		var field := str(field_variant)
		if not data.has(field):
			return [false, null, field]
		var value_raw: Variant = data[field]
		if not _is_finite_number(value_raw):
			return [false, null, field]
		var value := float(value_raw)
		match field:
			"gravity":
				cfg.gravity = value
			"table_width":
				cfg.table_width = value
			"table_height":
				cfg.table_height = value
			"ball_radius":
				cfg.ball_radius = value
			"ball_mass":
				cfg.ball_mass = value
			"sliding_friction":
				cfg.sliding_friction = value
			"rolling_friction":
				cfg.rolling_friction = value
			"ball_restitution":
				cfg.ball_restitution = value
			"ball_friction":
				cfg.ball_friction = value
			"cushion_restitution":
				cfg.cushion_restitution = value
			"cushion_friction":
				cfg.cushion_friction = value
			"cushion_spin_retention":
				cfg.cushion_spin_retention = value
			"spin_decay":
				cfg.spin_decay = value
			"stop_speed":
				cfg.stop_speed = value
			"slip_threshold":
				cfg.slip_threshold = value
			"max_strike_offset":
				cfg.max_strike_offset = value
			"substep_dt":
				cfg.substep_dt = value
			"pocket_capture_radius":
				cfg.pocket_capture_radius = value
			"corner_pocket_mouth":
				cfg.corner_pocket_mouth = value
			"side_pocket_mouth":
				cfg.side_pocket_mouth = value
			"corner_jaw_angle_deg":
				cfg.corner_jaw_angle_deg = value
			"side_jaw_angle_deg":
				cfg.side_jaw_angle_deg = value
			"jaw_length":
				cfg.jaw_length = value
	# Validasi rentang masuk akal (audit arsitek): replay memproses
	# berkas tak tepercaya; substep_dt sangat kecil atau geometri
	# negatif akan menggantung/mengubah verifier.
	var rentang_ok := (
		cfg.gravity > 0.0 and cfg.gravity <= 30.0
		and cfg.table_width > 0.1 and cfg.table_width <= 10.0
		and cfg.table_height > 0.1 and cfg.table_height <= 10.0
		and cfg.ball_radius > 0.001 and cfg.ball_radius <= 0.2
		and cfg.ball_mass > 0.0 and cfg.ball_mass <= 10.0
		and cfg.sliding_friction >= 0.0 and cfg.sliding_friction <= 2.0
		and cfg.rolling_friction >= 0.0 and cfg.rolling_friction <= 2.0
		and cfg.ball_restitution >= 0.0 and cfg.ball_restitution <= 1.5
		and cfg.ball_friction >= 0.0 and cfg.ball_friction <= 2.0
		and cfg.cushion_restitution >= 0.0 and cfg.cushion_restitution <= 1.5
		and cfg.cushion_friction >= 0.0 and cfg.cushion_friction <= 2.0
		and cfg.cushion_spin_retention >= 0.0 and cfg.cushion_spin_retention <= 1.5
		and cfg.spin_decay >= 0.0 and cfg.spin_decay <= 1000.0
		and cfg.stop_speed >= 0.0 and cfg.stop_speed <= 1.0
		and cfg.slip_threshold >= 0.0 and cfg.slip_threshold <= 1.0
		and cfg.max_strike_offset > 0.0 and cfg.max_strike_offset <= 1.0
		and cfg.substep_dt >= 0.0001 and cfg.substep_dt <= 0.05
		and cfg.pocket_capture_radius > 0.0 and cfg.pocket_capture_radius <= 0.5
		and cfg.corner_pocket_mouth >= 0.0 and cfg.corner_pocket_mouth <= 1.0
		and cfg.side_pocket_mouth >= 0.0 and cfg.side_pocket_mouth <= 1.0
		and cfg.corner_jaw_angle_deg >= 0.0 and cfg.corner_jaw_angle_deg <= 90.0
		and cfg.side_jaw_angle_deg >= 0.0 and cfg.side_jaw_angle_deg <= 90.0
		and cfg.jaw_length >= 0.0 and cfg.jaw_length <= 1.0
	)
	if not rentang_ok:
		return [false, null, "<nilai di luar rentang masuk akal>"]
	return [true, cfg, ""]


static func _failure(reason: String, final_state: Dictionary) -> Dictionary:
	return {
		"ok": false,
		"reason": reason,
		"error": reason,
		"final_state": final_state,
	}


## Normalisasi Dictionary state lewat round-trip JSON yang sama
## yang dilewati final_state rekaman: serialisasi full precision,
## parse_string, lalu perubahan float integral kembali ke int
## (_normalize_json_numbers). Bila parse gagal (tidak seharusnya
## terjadi untuk data snapshot yang JSON-safe), kembalikan salinan
## ternormalisasi dari state asal.
static func _json_normalized(state: Dictionary) -> Dictionary:
	var parsed: Variant = JSON.parse_string(
		JSON.stringify(state, "", true, true))
	if parsed is Dictionary:
		return _normalize_json_numbers(parsed)
	return _normalize_json_numbers(state.duplicate(true))


## Salinan dalam nilai Variant dengan float integral hasil parse
## JSON (mis. 2.0) diubah kembali menjadi int (2). Dictionary dan
## Array direkursi; nilai lain dikembalikan apa adanya. Dipakai
## hanya untuk membandingkan final_state rekaman dengan snapshot
## sesi pada jalur replay().
static func _normalize_json_numbers(value: Variant) -> Variant:
	if value is Dictionary:
		var out: Dictionary = {}
		for key_variant in (value as Dictionary).keys():
			out[key_variant] = _normalize_json_numbers(value[key_variant])
		return out
	if value is Array:
		var out_arr: Array = []
		for element in value:
			out_arr.append(_normalize_json_numbers(element))
		return out_arr
	if typeof(value) == TYPE_FLOAT:
		var f := float(value)
		if f == floorf(f) and absf(f) <= 9007199254740991.0:
			return int(f)
	return value


## Nama kunci utama pertama yang berbeda antara dua Dictionary state,
## atau "" bila sama persis per kunci utama.
## Kunci diperiksa dalam urutan kunci expected lebih dulu, lalu
## kunci tambahan yang hanya ada di actual.
static func _first_differing_key(expected: Dictionary, actual: Dictionary) -> String:
	for key_variant in expected.keys():
		var key := str(key_variant)
		if not actual.has(key_variant) or actual[key_variant] != expected[key_variant]:
			return key
	for key_variant in actual.keys():
		if not expected.has(key_variant):
			return str(key_variant)
	return ""


## Ubah Variant menjadi array float tepat expected_size bila semua
## elemennya angka finite. Mengembalikan [berhasil, Array[float]].
static func _number_array(raw: Variant, expected_size: int) -> Array:
	if typeof(raw) != TYPE_ARRAY:
		return [false, []]
	var arr: Array = raw
	if arr.size() != expected_size:
		return [false, []]
	var out: Array = []
	for value in arr:
		if not _is_finite_number(value):
			return [false, []]
		out.append(float(value))
	return [true, out]


static func _is_finite_number(raw: Variant) -> bool:
	var t := typeof(raw)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var v := float(raw)
		return v == v and absf(v) != INF
	return false


## Nilai bilangan bulat dari Variant (int, atau float integral hasil
## JSON seperti 1.0). Mengembalikan [berhasil, int].
static func _int_value(raw: Variant) -> Array:
	if not _is_finite_number(raw):
		return [false, 0]
	var value := float(raw)
	if value != floorf(value) or absf(value) > 9007199254740991.0:
		return [false, 0]
	return [true, int(value)]
