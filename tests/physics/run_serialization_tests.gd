extends SceneTree
## Suite serialisasi BallState (to_data/from_data) untuk snapshot
## jaringan Phase 5. Format terkunci:
## {"id": int, "p": [x, y], "v": [x, y], "s": [sx, sy, sz],
##  "a": bool, "pocketed": bool}
## Jalankan lewat tools/run-serialization-tests.sh. Exit 0 bila semua lulus.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite serialisasi BallState OpenCue (Phase 5) ===")
	_test_format_and_direct_roundtrip()
	_test_json_roundtrip()
	_test_extreme_precision_json()
	_test_bad_data_rejected()
	_test_rack_snapshot_roundtrip()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## True bila semua field sama persis (== per field, tanpa toleransi).
func _same_ball(a: BallState, b: BallState) -> bool:
	if a == null or b == null:
		return false
	return a.id == b.id and a.position == b.position \
		and a.velocity == b.velocity and a.spin == b.spin \
		and a.active == b.active and a.pocketed == b.pocketed


func _describe(b: BallState) -> String:
	if b == null:
		return "null"
	return "id=%d p=%s v=%s s=%s a=%s pocketed=%s" \
		% [b.id, str(b.position), str(b.velocity), str(b.spin),
			str(b.active), str(b.pocketed)]


## Bola beragam nilai: posisi/velocity/spin negatif dan nol,
## active=false, pocketed=true.
func _varied_ball() -> BallState:
	var b := BallState.new(13, Vector2(-0.75, 0.0), Vector2(0.0, -2.5),
		Vector3(-3.25, 0.0, 4.5))
	b.active = false
	b.pocketed = true
	return b


## Data sah segar (dibuat ulang tiap kasus agar mutasi tidak bocor).
func _valid_data() -> Dictionary:
	return {
		"id": 7,
		"p": [0.5, -1.25],
		"v": [0.0, 2.5],
		"s": [1.0, -2.0, 3.5],
		"a": true,
		"pocketed": false,
	}


func _test_format_and_direct_roundtrip() -> void:
	var orig := _varied_ball()
	var data := orig.to_data()
	var keys_ok := data.size() == 6 and data.has("id") and data.has("p") \
		and data.has("v") and data.has("s") and data.has("a") \
		and data.has("pocketed")
	var values_ok := false
	if keys_ok:
		values_ok = typeof(data["id"]) == TYPE_INT and int(data["id"]) == 13 \
			and data["p"] is Array and (data["p"] as Array).size() == 2 \
			and data["v"] is Array and (data["v"] as Array).size() == 2 \
			and data["s"] is Array and (data["s"] as Array).size() == 3 \
			and typeof(data["a"]) == TYPE_BOOL and bool(data["a"]) == false \
			and typeof(data["pocketed"]) == TYPE_BOOL \
			and bool(data["pocketed"]) == true \
			and data["p"] == [-0.75, 0.0] and data["v"] == [0.0, -2.5] \
			and data["s"] == [-3.25, 0.0, 4.5]
	_check("format to_data persis: 6 kunci, tipe dan nilai sesuai kunci terkunci",
		keys_ok and values_ok, "data=%s" % str(data))

	var restored := BallState.from_data(data)
	_check("round-trip langsung: from_data(to_data()) sama persis per field",
		restored != null and _same_ball(orig, restored),
		"asli=[%s] hasil=[%s]" % [_describe(orig), _describe(restored)])


func _test_json_roundtrip() -> void:
	var orig := _varied_ball()
	var json_text := JSON.stringify(orig.to_data())
	var parsed: Variant = JSON.parse_string(json_text)
	var restored: BallState = null
	if parsed is Dictionary:
		restored = BallState.from_data(parsed)
	_check("round-trip JSON: stringify lalu parse_string sama persis per field",
		restored != null and _same_ball(orig, restored),
		"json=%s asli=[%s] hasil=[%s]" \
			% [json_text, _describe(orig), _describe(restored)])


func _test_extreme_precision_json() -> void:
	# 0.1+0.2 dan 1e-9 adalah kasus presisi ekstrem untuk teks JSON:
	# Godot menulis float sebagai teks dan parse_string membacanya lagi;
	# perbandingan == pada field vektor membuktikan tidak ada perubahan
	# makna setelah penyimpanan Vector2/Vector3. Detail mencetak JSON
	# dan nilai bila suatu saat Godot mengubahnya.
	var tricky := 0.1 + 0.2
	var tiny := 1e-9
	var orig := BallState.new(3, Vector2(tricky, tiny),
		Vector2(-tiny, -tricky), Vector3(tricky, -tiny, tiny))
	orig.active = true
	orig.pocketed = false
	var json_text := JSON.stringify(orig.to_data())
	var parsed: Variant = JSON.parse_string(json_text)
	var restored: BallState = null
	if parsed is Dictionary:
		restored = BallState.from_data(parsed)
	_check("presisi ekstrem JSON: 0.1+0.2 dan 1e-9 tetap == setelah round-trip",
		restored != null and _same_ball(orig, restored),
		"json=%s asli=[%s] hasil=[%s]" \
			% [json_text, _describe(orig), _describe(restored)])


func _expect_rejected(name: String, data: Variant) -> void:
	var restored := BallState.from_data(data)
	_check(name, restored == null, "hasil=[%s]" % _describe(restored))


func _test_bad_data_rejected() -> void:
	var d: Dictionary

	_expect_rejected("data buruk ditolak: bukan Dictionary (string)",
		"bukan dictionary")
	_expect_rejected("data buruk ditolak: bukan Dictionary (null)", null)

	d = _valid_data()
	d.erase("v")
	_expect_rejected("data buruk ditolak: hilang key \"v\"", d)

	d = _valid_data()
	d.erase("id")
	_expect_rejected("data buruk ditolak: hilang key \"id\"", d)

	d = _valid_data()
	d["p"] = [0.5, -1.25, 9.0]
	_expect_rejected("data buruk ditolak: \"p\" panjang 3", d)

	d = _valid_data()
	d["v"] = [0.0, "cepat"]
	_expect_rejected("data buruk ditolak: \"v\" berisi string", d)

	d = _valid_data()
	d["id"] = 1.5
	_expect_rejected("data buruk ditolak: id 1.5 (float non-integral)", d)

	d = _valid_data()
	d["s"] = [0.0, NAN, 1.0]
	_expect_rejected("data buruk ditolak: spin berisi NaN", d)

	d = _valid_data()
	d["a"] = 1
	_expect_rejected("data buruk ditolak: \"a\" bukan bool (int 1)", d)

	# Tambahan penguat di luar daftar minimum tugas:
	d = _valid_data()
	d["pocketed"] = "ya"
	_expect_rejected("data buruk ditolak: \"pocketed\" bukan bool (string)", d)

	d = _valid_data()
	d["s"] = [1.0, -2.0]
	_expect_rejected("data buruk ditolak: \"s\" panjang 2", d)

	d = _valid_data()
	d["p"] = [INF, 0.0]
	_expect_rejected("data buruk ditolak: \"p\" berisi INF", d)

	d = _valid_data()
	d["id"] = true
	_expect_rejected("data buruk ditolak: id bool (bukan int)", d)

	d = _valid_data()
	d["v"] = Vector2(0.0, 2.5)
	_expect_rejected("data buruk ditolak: \"v\" bukan Array (Vector2)", d)

	# Pasangan sahnya: float integral hasil JSON harus diterima sbg int.
	d = _valid_data()
	d["id"] = 7.0
	var restored := BallState.from_data(d)
	_check("id float integral (JSON) diterima dan menjadi int 7",
		restored != null and restored.id == 7,
		"hasil=[%s]" % _describe(restored))


func _test_rack_snapshot_roundtrip() -> void:
	var session := MatchSession.new()
	session.reset_match()
	var snapshot := session.snapshot_balls()
	var ok := snapshot.size() == 16
	var restored_count := 0
	var mismatch := ""
	for value in snapshot:
		var orig: BallState = value
		var restored := BallState.from_data(orig.to_data())
		if restored == null:
			ok = false
			mismatch = "id %d: from_data null" % orig.id
			continue
		restored_count += 1
		if restored.id != orig.id or restored.position != orig.position \
				or restored.velocity != orig.velocity \
				or restored.spin != orig.spin \
				or restored.active != orig.active \
				or restored.pocketed != orig.pocketed:
			ok = false
			mismatch = "id %d: asli=[%s] hasil=[%s]" \
				% [orig.id, _describe(orig), _describe(restored)]
	_check("rack 16 bola sesi: data -> from_data posisi identik semua id (semua field sama)",
		ok and restored_count == 16,
		"size=%d restored=%d mismatch=%s" % [snapshot.size(), restored_count, mismatch])
