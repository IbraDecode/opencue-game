extends SceneTree
## Suite pengujian format kanonik replay_signature (sisi konsumen murni).
## Jalankan lewat tools/run-signature-tests.sh. Exit 0 bila semua lulus.
##
## Kontrak sprint ini yang dikunci suite ini:
##   replay_hash      = SHA-256(replay_json) hex lowercase 64 karakter
##   replay_signature = HMAC-SHA256(key=token server,
##       pesan="%d|%d|%s|%d" % [match_id, winner_id, replay_hash,
##       config_version]) hex lowercase 64 karakter
##
## Suite ini SENGAJA menghitung SHA-256 dan HMAC langsung di sini
## (HashingContext dan Crypto.hmac_digest) TANPA memanggil
## BackendReporter atau kode produksi penanda tangan mana pun.
## Tujuannya mengunci konstruksi pesan lintas implementasi: bila
## implementasi produsen (sprint paralel) menyimpang dari formula
## di atas, suite konsumen ini dan implementasi itu tidak akan
## sepakat. Suite ini tidak melakukan HTTP, tidak memakai token
## sungguhan selain kunci uji loopback tetap di bawah, dan tidak
## membuktikan penerimaan backend — itu di luar cakupan berkas ini.
##
## Kasus:
## 1. Vektor uji tetap: key="kunci-uji-loopback", match_id=7,
##    winner_id=3, replay_hash=SHA-256("opencue-replay-uji")
##    dihitung di tes, config_version=1. Pesan harus persis
##    "7|3|<replay_hash>|1"; signature dihitung langsung dengan
##    Crypto.hmac_digest, dihitung ulang dengan konstruksi yang
##    identik, dan harus sama serta berformat 64-hex lowercase.
## 2. Pertandingan mini lewat MatchRecorder: break tetap lalu satu
##    tembakan lagi. replay_hash = SHA-256(to_json()) dihitung di
##    tes; signature memakai config_version dari rekaman itu
##    sendiri. Mengubah winner_id di pesan harus menghasilkan
##    signature berbeda. Mengubah speed tembakan pertama pada
##    actions rekaman harus mengubah hash, dan signature atas
##    hash baru harus berbeda dari signature atas hash lama.
## 3. config_version ikut pesan: signature untuk
##    config_version=2 harus berbeda dari versi 1 dengan seluruh
##    field lain tetap sama.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite replay_signature OpenCue (konsumen murni) ===")
	_test_fixed_vector()
	_test_mini_match_signature()
	_test_config_version_bound()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## SHA-256 atas text.to_utf8_buffer() sebagai hex lowercase 64
## karakter, dihitung langsung di tes (HashingContext), sama persis
## dengan konstruksi replay_hash yang dikunci suite ini. Mengembalikan
## "" hanya bila HashingContext gagal dimulai.
func _sha256_hex(text: String) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if ctx.update(text.to_utf8_buffer()) != OK:
		return ""
	return ctx.finish().hex_encode().to_lower()


## replay_signature menurut kontrak sprint ini, dihitung langsung
## di tes dengan Crypto.hmac_digest. Formula pesan disalin persis:
## "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version].
## Konstanta HashType SHA-256 diakses lewat HashingContext karena
## pada build Godot 4.7.2 konstanta itu tidak tersedia sebagai
## anggota kelas Crypto (terbukti saat suite pertama gagal parse).
func _sign(key: String, match_id: int, winner_id: int,
		replay_hash: String, config_version: int) -> String:
	var pesan := "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version]
	var crypto := Crypto.new()
	var digest: PackedByteArray = crypto.hmac_digest(
		HashingContext.HASH_SHA256, key.to_utf8_buffer(), pesan.to_utf8_buffer())
	return digest.hex_encode().to_lower()


## True hanya bila text tepat 64 karakter dan semuanya hex lowercase.
func _is_64_hex_lowercase(text: String) -> bool:
	if text.length() != 64:
		return false
	for i in range(text.length()):
		var ch := text.substr(i, 1)
		if not "0123456789abcdef".contains(ch):
			return false
	return true


## 1. Vektor uji tetap: hitungan langsung dan hitungan ulang dengan
## konstruksi identik harus sama, pesan harus persis seperti
## kontrak, dan hasilnya 64-hex lowercase.
func _test_fixed_vector() -> void:
	var key := "kunci-uji-loopback"
	var match_id := 7
	var winner_id := 3
	var config_version := 1
	var replay_hash := _sha256_hex("opencue-replay-uji")
	var pesan := "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, config_version]
	var pesan_diharapkan := "7|3|" + replay_hash + "|1"

	var crypto := Crypto.new()
	var signature_langsung := crypto.hmac_digest(
		HashingContext.HASH_SHA256, key.to_utf8_buffer(),
		pesan.to_utf8_buffer()).hex_encode().to_lower()
	var signature_ulang := _sign(key, match_id, winner_id, replay_hash, config_version)

	_check("1 vektor tetap: SHA-256 string uji dan HMAC-SHA256 pesan \"7|3|<hash>|1\" deterministik sama pada hitung ulang dan berformat 64-hex lowercase",
		replay_hash != "" and pesan == pesan_diharapkan
			and signature_langsung == signature_ulang
			and _is_64_hex_lowercase(replay_hash)
			and _is_64_hex_lowercase(signature_langsung),
		"replay_hash=%s pesan=%s signature=%s signature_ulang=%s"
			% [replay_hash, pesan, signature_langsung, signature_ulang])


## Coba kandidat tembakan tetap berurutan lewat recorder sampai satu
## diterima. Mengembalikan true bila ada kandidat yang diterima.
## Kandidat yang ditolak tidak tercatat dan tidak me-mutasi sesi.
## (Pola yang sama dengan suite recorder; kandidat pertama
## RIGHT speed 3 terbukti diterima sesudah break tetap.)
func _submit_first_accepted(recorder: MatchRecorder, candidates: Array) -> bool:
	for params_variant in candidates:
		var params: Dictionary = params_variant
		var res := recorder.submit_and_record(params)
		if bool(res.get("ok", false)):
			return true
	return false


## 2. Pertandingan mini lewat MatchRecorder: hash atas to_json()
## dan signature-nya; winner diubah harus beda signature; speed di
## actions diubah harus mengubah hash dan signature atas hash baru.
func _test_mini_match_signature() -> void:
	var key := "kunci-uji-loopback"
	var match_id := 7
	var winner_id := 1
	var winner_alt := 2

	var session := MatchSession.new()
	session.reset_match()
	var recorder := MatchRecorder.new()
	recorder.begin(session)

	var break_result := recorder.submit_and_record({
		"direction": Vector2.RIGHT,
		"speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var break_ok := bool(break_result.get("ok", false))
	var second_ok := _submit_first_accepted(recorder, [
		{
			"direction": Vector2.RIGHT, "speed": 3.0,
			"strike_offset": Vector2.ZERO,
		},
		{
			"direction": Vector2(0.25, 1.0), "speed": 2.0,
			"strike_offset": Vector2(0.2, 0.0),
		},
		{
			"direction": Vector2.LEFT, "speed": 2.0,
			"strike_offset": Vector2.ZERO,
		},
	])

	var replay_json := recorder.to_json()
	var replay_hash := _sha256_hex(replay_json)
	var parsed: Variant = JSON.parse_string(replay_json)
	var config_version := -1
	var recorded_actions: Array = []
	var corrupted_hash := ""
	var corrupted_ok := false
	if parsed is Dictionary:
		var record: Dictionary = parsed
		config_version = int(record.get("config_version", -1))
		var actions_value: Variant = record.get("actions", null)
		if actions_value is Array:
			recorded_actions = actions_value
		# Korupsi deterministik: speed tembakan pertama di actions
		# dinaikkan 1,0 (tetap dalam batas sah), lalu serialisasi
		# ulang. Hash atas string hasil korupsilah yang dibandingkan.
		if recorded_actions.size() > 0 and recorded_actions[0] is Dictionary:
			var first_action: Dictionary = recorded_actions[0]
			var canon_value: Variant = first_action.get("canonical", null)
			if canon_value is Dictionary:
				var canon: Dictionary = canon_value
				canon["speed"] = float(canon.get("speed", 6.0)) + 1.0
				var corrupted_json := JSON.stringify(record)
				corrupted_hash = _sha256_hex(corrupted_json)
				corrupted_ok = corrupted_json != "" and corrupted_hash != ""

	var signature := _sign(key, match_id, winner_id, replay_hash, config_version)
	var signature_ulang := _sign(key, match_id, winner_id, replay_hash, config_version)
	var signature_winner_lain := _sign(
		key, match_id, winner_alt, replay_hash, config_version)
	var signature_atas_hash_baru := _sign(
		key, match_id, winner_id, corrupted_hash, config_version)

	_check("2a pertandingan mini: break + satu tembakan lagi terekam lewat MatchRecorder, config_version rekaman sama dengan sesi, SHA-256(to_json()) dan signature-nya 64-hex lowercase dan deterministik",
		break_ok and second_ok and recorded_actions.size() >= 2
			and config_version == MatchSession.CONFIG_VERSION
			and _is_64_hex_lowercase(replay_hash)
			and _is_64_hex_lowercase(signature)
			and signature == signature_ulang,
		"break=%s second=%s recorded=%d config_version=%s (sesi %d) replay_hash=%s signature=%s signature_ulang=%s"
			% [str(break_ok), str(second_ok), recorded_actions.size(),
				str(config_version), MatchSession.CONFIG_VERSION,
				replay_hash, signature, signature_ulang])

	_check("2b pertandingan mini: winner_id diubah pada pesan -> signature berbeda (tetap 64-hex lowercase)",
		_is_64_hex_lowercase(signature_winner_lain)
			and signature_winner_lain != signature,
		"winner=%d signature=%s winner_alt=%d signature_winner_lain=%s"
			% [winner_id, signature, winner_alt, signature_winner_lain])

	_check("2c pertandingan mini: speed pada actions diubah -> replay_hash berubah dan signature atas hash baru berbeda dari signature atas hash lama",
		corrupted_ok
			and corrupted_hash != replay_hash
			and _is_64_hex_lowercase(corrupted_hash)
			and signature_atas_hash_baru != signature,
		"corrupted_ok=%s replay_hash=%s corrupted_hash=%s signature=%s signature_atas_hash_baru=%s"
			% [str(corrupted_ok), replay_hash, corrupted_hash, signature,
				signature_atas_hash_baru])


## 3. config_version ikut pesan: versi 2 berbeda dari versi 1
## dengan match_id/winner_id/replay_hash yang sama persis.
func _test_config_version_bound() -> void:
	var key := "kunci-uji-loopback"
	var match_id := 7
	var winner_id := 3
	var replay_hash := _sha256_hex("opencue-replay-uji")
	var pesan_v1 := "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, 1]
	var pesan_v2 := "%d|%d|%s|%d" % [match_id, winner_id, replay_hash, 2]

	var signature_v1 := _sign(key, match_id, winner_id, replay_hash, 1)
	var signature_v2 := _sign(key, match_id, winner_id, replay_hash, 2)

	_check("3 config_version ikut pesan: signature config_version=2 berbeda dari versi 1 (pesan dan signature sama-sama 64-hex lowercase untuk hash)",
		pesan_v1 == "7|3|" + replay_hash + "|1"
			and pesan_v2 == "7|3|" + replay_hash + "|2"
			and pesan_v1 != pesan_v2
			and _is_64_hex_lowercase(signature_v1)
			and _is_64_hex_lowercase(signature_v2)
			and signature_v2 != signature_v1,
		"pesan_v1=%s pesan_v2=%s signature_v1=%s signature_v2=%s"
			% [pesan_v1, pesan_v2, signature_v1, signature_v2])
