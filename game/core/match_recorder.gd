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
##      berurutan — shot lewat submit_shot({direction: Vector2 dari
##      array, speed, strike_offset}), place lewat
##      place_cue_ball(Vector2 dari array) — lalu membandingkan
##      snapshot_state_data() akhir dengan final_state rekaman sebagai
##      Dictionary per kunci utama. Ketidakcocokan dilaporkan dengan
##      nama kunci pertama yang berbeda. Keberhasilan replay hanya
##      diklaim dalam satu build/proses yang sama, sesuai ADR 0002;
##      kesamaan lintas platform BELUM TERVERIFIKASI.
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
			var result: Dictionary = session.submit_shot({
				"direction": Vector2(float(dir_arr[0]), float(dir_arr[1])),
				"speed": float(speed_raw),
				"strike_offset": Vector2(float(off_arr[0]), float(off_arr[1])),
			})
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
