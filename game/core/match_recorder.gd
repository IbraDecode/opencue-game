class_name MatchRecorder
extends RefCounted
## Recorder replay persisten satu pertandingan sesi (format JSON, ADR 0002).
##
## Desain rekaman (Dictionary yang diserialisasi lewat to_json()):
##
##   {
##       "format": "opencue-replay",
##       "version": 1,
##       "config_version": int,          # dari sesi saat begin()
##       "initial_state": Dictionary,    # snapshot_state_data() sesi
##                                       # tepat setelah reset_match()
##       "shots": [canonical_shot, ...], # satu entri per submit sukses,
##                                       # diambil dari
##                                       # hasil["canonical_shot"], BUKAN
##                                       # params mentah pemanggil
##       "final_state": Dictionary,      # snapshot_state_data() terkini
##                                       # saat to_json() dipanggil
##   }
##
## Alur pakai:
##   1. Pemanggil WAJIB me-reset sesi lebih dulu (session.reset_match()),
##      lalu memanggil begin(session). Recorder menyimpan referensi kuat
##      ke sesi (cukup untuk prototype; sesi dan recorder hidup bersama
##      dalam satu pertandingan) dan menyalin snapshot_state_data()
##      sesi saat itu sebagai initial_state serta config_version-nya.
##   2. Setiap tembakan HANYA lewat submit_and_record(params), yang
##      mendelegasikan ke session.submit_shot(params). Bila berhasil,
##      canonical_shot dari hasil submit_shot dicatat; params mentah
##      tidak pernah ditulis, sehingga replay mewarisi kuantisasi grid
##      kanonik ADR 0002 persis seperti yang benar-benar dipukul sesi.
##   3. to_json() menghasilkan string JSON lengkap termasuk final_state
##      terkini. Persistensi ke berkas (menulis/membaca file) adalah
##      urusan pemanggil; recorder sendiri hanya menyimpan rekaman di
##      memori sesi dan tidak menyentuh filesystem.
##   4. replay(json) membangun MatchSession baru, memuat initial_state
##      lewat load_state_data() (harus berhasil), mengulang tiap
##      canonical_shot lewat submit_shot({direction: Vector2 dari array,
##      speed, strike_offset}), lalu membandingkan snapshot_state_data()
##      akhir dengan final_state rekaman sebagai Dictionary per kunci
##      utama. Ketidakcocokan dilaporkan dengan nama kunci pertama yang
##      berbeda. Keberhasilan replay hanya diklaim dalam satu
##      build/proses yang sama, sesuai ADR 0002; kesamaan lintas
##      platform BELUM TERVERIFIKASI.

## Nama format rekaman di kunci "format".
const FORMAT_NAME: String = "opencue-replay"

## Versi format rekaman di kunci "version".
const FORMAT_VERSION: int = 1

var _session: MatchSession = null
var _begun: bool = false
var _config_version: int = 0
var _initial_state: Dictionary = {}
var _shots: Array = []


## Mulai merekam sesi yang SUDAH di-reset pemanggil (reset_match()
## harus dipanggil sebelum ini; MatchSession baru dari _init juga
## sudah ter-reset, tetapi urutan reset -> begin tetap kontraknya).
## Menyimpan initial_state = session.snapshot_state_data() saat ini
## (salinan dalam) dan config_version dari snapshot tersebut.
## Memanggil begin() lagi memulai rekaman baru dari nol.
func begin(session: MatchSession) -> void:
	if session == null:
		_session = null
		_begun = false
		_config_version = 0
		_initial_state = {}
		_shots = []
		return
	_session = session
	_initial_state = session.snapshot_state_data().duplicate(true)
	_config_version = int(
		_initial_state.get("config_version", MatchSession.CONFIG_VERSION))
	_shots = []
	_begun = true


## Delegasikan satu tembakan ke session.submit_shot(params) dan
## kembalikan hasil sesi apa adanya. Bila berhasil (ok == true) dan
## hasil memuat canonical_shot Dictionary, salinan canonical_shot
## itu ditambahkan ke daftar shots rekaman; params mentah tidak
## dicatat. Tembakan yang ditolak sesi tidak mengubah rekaman dan
## tidak me-mutasi sesi (jaminan submit_shot).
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
			_shots.append((canonical as Dictionary).duplicate(true))
	return result


## Serialisasi rekaman lengkap ke JSON, dengan final_state dihitung
## dari sesi terkini pada saat panggilan ini. Recorder yang belum
## pernah begin() menghasilkan rekaman kosong berformat sama dengan
## initial_state/final_state Dictionary kosong dan config_version 0.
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
##
## Mengembalikan Dictionary:
##   {"ok": bool, "reason": String, "error": String (sama dengan
##    reason bila gagal), "final_state": Dictionary}
## "final_state" adalah snapshot_state_data() sesi replay sesudah
## semua tembakan (Dictionary kosong bila JSON/initial_state gagal
## dimuat sebelum sesi replay dapat berjalan).
##
## Kegagalan berhenti pada tahap pertama yang gagal, tanpa crash:
## parse JSON, bentuk/format/version/config_version rekaman, muat
## initial_state, bentuk canonical_shot, penolakan submit_shot saat
## replay, atau beda nilai final_state (reason menyebut kunci utama
## pertama yang berbeda).
static func replay(replay_json: String) -> Dictionary:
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
	if not bool(version_conv[0]) or int(version_conv[1]) != FORMAT_VERSION:
		return _failure(
			"Versi replay pada kunci 'version' tidak didukung: %s (diharapkan %d)."
				% [str(record.get("version", "<kosong>")), FORMAT_VERSION], {})
	var config_conv := _int_value(record.get("config_version", null))
	if not bool(config_conv[0]) \
			or int(config_conv[1]) != MatchSession.CONFIG_VERSION:
		return _failure(
			"config_version replay pada kunci 'config_version' tidak cocok: %s (sesi kini %d)."
				% [str(record.get("config_version", "<kosong>")),
					MatchSession.CONFIG_VERSION], {})
	if not (record.get("initial_state", null) is Dictionary):
		return _failure("Kunci 'initial_state' replay harus berupa Dictionary.", {})
	if not (record.get("shots", null) is Array):
		return _failure("Kunci 'shots' replay harus berupa Array.", {})
	if not (record.get("final_state", null) is Dictionary):
		return _failure("Kunci 'final_state' replay harus berupa Dictionary.", {})

	var session := MatchSession.new()
	if not session.load_state_data(record["initial_state"]):
		return _failure(
			"initial_state replay tidak dapat dimuat ke MatchSession baru (kunci 'initial_state').",
			{})

	var shots: Array = record["shots"]
	for index in shots.size():
		var entry: Variant = shots[index]
		if not (entry is Dictionary):
			return _failure(
				"shots[%d] replay harus berupa Dictionary canonical_shot." % index,
				session.snapshot_state_data())
		var shot: Dictionary = entry
		var dir_conv := _number_array(shot.get("direction", null), 2)
		if not bool(dir_conv[0]):
			return _failure(
				"shots[%d] tidak valid: 'direction' harus array [x, y] berisi dua angka finite." % index,
				session.snapshot_state_data())
		var off_conv := _number_array(shot.get("strike_offset", null), 2)
		if not bool(off_conv[0]):
			return _failure(
				"shots[%d] tidak valid: 'strike_offset' harus array [x, y] berisi dua angka finite." % index,
				session.snapshot_state_data())
		var speed_raw: Variant = shot.get("speed", null)
		if not _is_finite_number(speed_raw):
			return _failure(
				"shots[%d] tidak valid: 'speed' harus angka yang finite." % index,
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
				"Tembakan ke-%d (shots[%d]) ditolak saat replay: %s"
					% [index + 1, index,
						str(result.get("error", "penolakan tanpa pesan"))],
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
		"initial_state": _initial_state.duplicate(true),
		"shots": _shots.duplicate(true),
		"final_state": final_state,
	}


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


## Nama kunci utama pertama yang nilainya berbeda antara dua
## Dictionary state, atau "" bila sama persis per kunci utama.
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
