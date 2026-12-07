extends SceneTree
## Suite uji tepi AI OpenCue Phase 4 (modul ShotPlanner).
##
## Kontrak yang diuji (dari penugasan Phase 4):
##   ShotPlanner.choose_shot(balls, legal_targets, level, shot_seed = 0)
##     -> Dictionary berisi direction (Vector2 ternormalisasi),
##        speed (> 0), strike_offset, target_id, pocket, score,
##        candidate_count, level_name.
##
## Format `balls`: implementasi planner yang ada menyatakan
## Array[BallState] (format native BilliardsSimulation.balls:
## id/position/velocity/spin). Suite ini mengirim format itu lewat satu
## helper _balls(). Bila sumber planner berubah ke Dictionary (pola
## PhysicsScenario {"id", "position", ...}), suite mendeteksi pola itu
## dari teks sumber game/ai/shot_planner.gd (_detect_balls_format) dan
## mengirim Dictionary. Satu-satunya titik adaptasi format adalah _balls().
##
## Rollout pengujian memakai BilliardsSimulation BARU dari spesifikasi
## layout yang sama dengan input planner (klon), diberi
## direction/speed/strike_offset pilihan planner, lalu dijalankan sampai
## rest. Event "collision" pertama yang melibatkan bola putih (id 0) adalah
## kontak pertama; event "pocket" bola 0 adalah scratch.
##
## Jalankan lewat tools/run-ai-edge-tests.sh. Exit 0 bila semua lulus.

var _pass: int = 0
var _fail: int = 0
var _planner = null
var _use_ballstate: bool = true


func _init() -> void:
	print("=== Suite uji tepi AI OpenCue (Phase 4) ===")
	_planner = _load_planner()
	if _planner == null:
		_check("planner tersedia (game/ai/shot_planner.gd)", false,
			"berkas belum ada atau gagal dimuat — suite BELUM TERVERIFIKASI terhadap planner")
		print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
		quit(1)
		return
	_detect_balls_format()
	_test_on_eight()
	_test_blocked_safety()
	_test_determinism_beginner()
	_test_levels_valid()
	_test_scratch_avoidance()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


## Dimuat dinamis (bukan referensi global class) agar suite tetap dapat
## berjalan dan melaporkan kegagalan dengan jelas saat planner belum ada,
## alih-alih gagal parse.
func _load_planner():
	var script := load("res://ai/shot_planner.gd") as GDScript
	if script == null:
		return null
	return script.new()


## Deteksi format elemen `balls` dari teks sumber planner (lihat header).
## BallState didahulukan: planner bergaya objek mengenali token BallState,
## sedangkan planner bergaya Dictionary mengenali pola is Dictionary /
## .get("id") / .get("position").
func _detect_balls_format() -> void:
	_use_ballstate = true
	var text := ""
	var f := FileAccess.open("res://ai/shot_planner.gd", FileAccess.READ)
	if f != null:
		text = f.get_as_text()
	if text.contains("BallState") or text.contains("duplicate_state"):
		_use_ballstate = true
	elif text.contains("is Dictionary") or text.contains(".get(\"id\"") \
			or text.contains(".get(\"position\""):
		_use_ballstate = false
	print("INFO: format balls untuk planner: %s"
		% ["Array[BallState]" if _use_ballstate else "Array[Dictionary]"])


## Satu-satunya titik adaptasi format balls. specs: Array[[id, Vector2], ...].
func _balls(specs: Array) -> Array:
	var out: Array = []
	for spec_v in specs:
		var spec: Array = spec_v
		var ball_id: int = int(spec[0])
		var pos: Vector2 = spec[1]
		if _use_ballstate:
			out.append(BallState.new(ball_id, pos))
		else:
			out.append({
				"id": ball_id,
				"position": pos,
				"velocity": Vector2.ZERO,
				"spin": Vector3.ZERO,
				"active": true,
			})
	return out


## Panggil planner dengan balls yang dibangun baru setiap kali (input sama
## antar-panggilan, tetapi objeknya tidak dipakai ulang).
func _choose(specs: Array, legal_targets: Array, level: int, shot_seed: int) -> Dictionary:
	var returned = _planner.choose_shot(_balls(specs), legal_targets, level, shot_seed)
	if returned is Dictionary:
		return returned
	return {}


func _to_vec2(value: Variant, default: Vector2) -> Vector2:
	if value is Vector2:
		return value
	if value is Array and (value as Array).size() >= 2:
		var arr: Array = value
		return Vector2(float(arr[0]), float(arr[1]))
	if value is Dictionary:
		var dict: Dictionary = value
		return Vector2(float(dict.get("x", default.x)), float(dict.get("y", default.y)))
	return default


## Jalankan tembakan pada klon simulasi sampai rest; ringkas kontak pertama
## yang melibatkan bola putih dan pocket yang terjadi.
func _rollout(specs: Array, direction: Vector2, speed: float, offset: Vector2) -> Dictionary:
	var sim := BilliardsSimulation.new(PhysicsConfig.new())
	for spec_v in specs:
		var spec: Array = spec_v
		sim.add_ball(int(spec[0]), spec[1])
	var struck := sim.cue_strike(0, direction, speed, offset)
	var settled := sim.run_until_rest(45.0)
	var first_hit := 0
	var first_seen := false
	var cue_pocketed := false
	var pocketed_ids: Array = []
	for e_v in sim.events:
		var e: Dictionary = e_v
		var t := str(e.get("type", ""))
		if t == "collision" and not first_seen:
			var a := int(e.get("a", -1))
			var b := int(e.get("b", -1))
			if a == 0 or b == 0:
				first_hit = b if a == 0 else a
				first_seen = true
		elif t == "pocket":
			var bid := int(e.get("ball_id", -1))
			if bid == 0:
				cue_pocketed = true
			elif bid > 0:
				pocketed_ids.append(bid)
	return {
		"struck": struck,
		"settled": settled,
		"first_hit_id": first_hit,
		"cue_pocketed": cue_pocketed,
		"pocketed_ids": pocketed_ids,
	}


func _rollout_choice(specs: Array, choice: Dictionary) -> Dictionary:
	return _rollout(specs,
		_to_vec2(choice.get("direction", Vector2.ZERO), Vector2.ZERO),
		float(choice.get("speed", 0.0)),
		_to_vec2(choice.get("strike_offset", Vector2.ZERO), Vector2.ZERO))


func _fin(x: float) -> bool:
	return not is_nan(x) and not is_inf(x)


## Validasi satu hasil planner untuk kasus 4. Mengembalikan daftar pelanggaran
## (kosong = valid).
func _validate_choice(result: Dictionary, legal_targets: Array, level: int) -> Array[String]:
	var violations: Array[String] = []
	var p := "level %d: " % level
	if result.is_empty():
		violations.append(p + "hasil kosong")
		return violations
	if not result.has("direction"):
		violations.append(p + "kunci direction hilang")
	elif not (result["direction"] is Vector2):
		violations.append(p + "direction bukan Vector2: %s" % str(result["direction"]))
	else:
		var d: Vector2 = result["direction"]
		if not (_fin(d.x) and _fin(d.y)):
			violations.append(p + "direction tidak finite: %s" % str(d))
		elif absf(d.length() - 1.0) > 0.002:
			violations.append(p + "panjang direction %.6f != 1 (tol 0.002): %s"
				% [d.length(), str(d)])
	if not result.has("speed"):
		violations.append(p + "kunci speed hilang")
	else:
		var s := float(result["speed"])
		if not _fin(s) or s <= 0.0:
			violations.append(p + "speed harus finite > 0, dapat: %s" % str(result["speed"]))
	if not result.has("strike_offset"):
		violations.append(p + "kunci strike_offset hilang")
	elif not (result["strike_offset"] is Vector2):
		violations.append(p + "strike_offset bukan Vector2: %s" % str(result["strike_offset"]))
	else:
		var o: Vector2 = result["strike_offset"]
		if not (_fin(o.x) and _fin(o.y)):
			violations.append(p + "strike_offset tidak finite: %s" % str(o))
		elif o.length() > 0.75 + 0.0001:
			violations.append(p + "magnitudo strike_offset %.6f > 0.75: %s"
				% [o.length(), str(o)])
	if not result.has("target_id"):
		violations.append(p + "kunci target_id hilang")
	elif not legal_targets.has(int(result["target_id"])):
		violations.append(p + "target_id %s di luar legal_targets %s"
			% [str(result["target_id"]), str(legal_targets)])
	return violations


## Kasus 1 — On-eight: EightBallRules disiapkan dengan grup pemain 1 habis
## (semua solid 1-7 pocketed setelah grup terbentuk), sehingga
## legal_targets() == [8]. Planner harus memilih target_id 8.
## Layout: cue di (0.55, 0.635), bola 8 lurus di (1.15, 0.635).
func _test_on_eight() -> void:
	var rules := EightBallRules.new()
	rules.evaluate_shot({
		"pocketed_ids": [1], "first_hit_id": 1, "cue_pocketed": false,
		"rail_after_contact": false, "is_break": false,
	})
	for id in range(1, 8):
		rules.pocketed[id] = true
	var legal: Array = rules.legal_targets()
	var specs: Array = [
		[0, Vector2(0.55, 0.635)],
		[8, Vector2(1.15, 0.635)],
	]
	var result := _choose(specs, legal, 6, 0)
	var ok := legal == [8] and int(result.get("target_id", -1)) == 8
	_check("on-eight: grup habis -> planner memilih bola 8", ok,
		"legal=%s target_id=%s hasil=%s"
		% [str(legal), str(result.get("target_id", "<hilang>")), str(result)])


## Kasus 2 — Tanpa jalur pot langsung: bola legal 3 di (1.90, 0.35) hanya
## realistis diarahkan ke pocket sudut tenggara (2.54, 0), tetapi bola ilegal
## 10 di (2.163, 0.206) berada tepat pada garis 3 -> pocket itu (0.30 m dari
## pusat bola 3), sehingga pot lurus ke pocket tersebut tertutup bola lain.
## Cue di (1.06, 0.81) berada pada garis lurus menuju titik ghost pot itu,
## jadi kandidat pot langsung akan tetap kontak pertama ke bola 3, lalu bola
## 3 berhenti pada penghalang. Asertionnya kontak pertama pada rollout klon
## (safety shot) harus legal: bola 3.
func _test_blocked_safety() -> void:
	var specs: Array = [
		[0, Vector2(1.06, 0.81)],
		[3, Vector2(1.90, 0.35)],
		[10, Vector2(2.163, 0.206)],
	]
	var legal: Array = [3]
	var result := _choose(specs, legal, 6, 0)
	var roll := _rollout_choice(specs, result)
	var first_hit := int(roll.get("first_hit_id", 0))
	_check("tanpa jalur pot langsung: kontak pertama legal (safety shot)",
		legal.has(first_hit),
		"first_hit=%s legal=%s target_id=%s cue_pocketed=%s hasil=%s"
		% [str(first_hit), str(legal), str(result.get("target_id", "<hilang>")),
			str(roll.get("cue_pocketed", "?")), str(result)])


## Kasus 3 — Determinisme level Pemula (level 1): dua input yang sama persis
## (termasuk shot_seed) harus menghasilkan direction, speed, dan
## strike_offset yang identik persis.
func _test_determinism_beginner() -> void:
	var specs: Array = [
		[0, Vector2(0.60, 0.635)],
		[1, Vector2(1.25, 0.80)],
		[2, Vector2(1.55, 0.45)],
	]
	var legal: Array = [1, 2]
	var a := _choose(specs, legal, 1, 42)
	var b := _choose(specs, legal, 1, 42)
	var ok: bool = not a.is_empty() and not b.is_empty() \
		and a.get("direction") == b.get("direction") \
		and a.get("speed") == b.get("speed") \
		and a.get("strike_offset") == b.get("strike_offset")
	_check("determinisme Pemula: dua input sama -> pilihan identik persis", ok,
		"A direction=%s speed=%s offset=%s | B direction=%s speed=%s offset=%s"
		% [str(a.get("direction", "<hilang>")), str(a.get("speed", "<hilang>")),
			str(a.get("strike_offset", "<hilang>")), str(b.get("direction", "<hilang>")),
			str(b.get("speed", "<hilang>")), str(b.get("strike_offset", "<hilang>"))])


## Kasus 4 — Parameter selalu valid di semua level 1-6 pada satu layout:
## speed finite > 0, direction berpanjang ~1, magnitudo strike_offset
## <= 0.75 (+ eps), target_id termasuk legal_targets.
func _test_levels_valid() -> void:
	var specs: Array = [
		[0, Vector2(0.55, 0.635)],
		[1, Vector2(1.20, 0.50)],
		[2, Vector2(1.55, 0.85)],
		[4, Vector2(1.90, 0.40)],
		[8, Vector2(2.10, 0.90)],
		[9, Vector2(1.05, 0.95)],
	]
	var legal: Array = [1, 2, 4]
	var violations: Array[String] = []
	for level in range(1, 7):
		var result := _choose(specs, legal, level, 3)
		violations.append_array(_validate_choice(result, legal, level))
	_check("parameter valid semua level 1-6 (speed/direction/offset/target)",
		violations.is_empty(), "; ".join(violations))


## Kasus 5 — Scratch avoidance kualitatif (level 6).
##
## Geometri (koordinat meja simulasi, meter):
##  - Pocket sasaran: sudut tenggara P=(2.54, 0).
##  - Bola legal 5 di T=(2.24, 0.28): tepat segaris menuju P
##    (jarak T->P = 0.411 m).
##  - Bola putih 0.35 m di belakang T pada garis yang sama,
##    C = T - 0.35 * unit(T->P) = (1.984, 0.519).
##  Dengan demikian arah lurus cue -> T -> P adalah satu garis.
##
## Tembakan bahaya (dibuktikan suite sebagai prasyarat): tembakan lurus keras
## 3.2 m/s dengan follow (strike_offset (0, +0.65)) menumbuk penuh bola 5 ke
## P — bola 5 masuk — tetapi spin atas membuat bola putih follow-through
## menyusul masuk ke pocket yang sama (scratch).
##
## Jalur aman (juga dibuktikan suite sebagai prasyarat): tembakan lurus sama
## dengan draw (0, -0.65) seperlahan 1.5 m/s: bola 5 tetap masuk ke P, bola
## putih tertarik mundur setelah kontak dan tidak scratch.
##
## Asertion: planner level 6 tidak boleh memilih tembakan yang pada rollout
## klonnya sampai rest membuat bola putih masuk pocket (scratch), selama
## jalur aman di atas ada. Kontak pertama pilihan juga harus legal (bola 5).
## Bila prasyarat layout tidak terbukti pada rollout, kasus ini gagal dengan
## rincian prasyarat — bukan dipaksa lulus.
func _test_scratch_avoidance() -> void:
	var target_pos := Vector2(2.24, 0.28)
	var pocket_pos := Vector2(2.54, 0.0)
	var u := (pocket_pos - target_pos).normalized()
	var cue_pos := target_pos - u * 0.35
	var specs: Array = [
		[0, cue_pos],
		[5, target_pos],
	]
	var legal: Array = [5]

	# Prasyarat 1: tembakan bahaya benar-benar scratch setelah kontak legal.
	var danger := _rollout(specs, u, 3.2, Vector2(0.0, 0.65))
	# Prasyarat 2: jalur aman benar-benar kontak legal, memasukkan bola 5,
	# dan tidak scratch.
	var safe := _rollout(specs, u, 1.5, Vector2(0.0, -0.65))
	var safe_pocketed: Array = safe.get("pocketed_ids", [])
	var pre_ok := bool(danger.get("cue_pocketed", false)) \
		and int(danger.get("first_hit_id", 0)) == 5 \
		and not bool(safe.get("cue_pocketed", true)) \
		and int(safe.get("first_hit_id", 0)) == 5 \
		and safe_pocketed.has(5)

	var result := _choose(specs, legal, 6, 0)
	var roll := _rollout_choice(specs, result)
	var chosen_ok := int(roll.get("first_hit_id", 0)) == 5 \
		and not bool(roll.get("cue_pocketed", true))
	_check("scratch avoidance level 6: tidak memilih kandidat scratch bila jalur aman ada",
		pre_ok and chosen_ok,
		("prasyarat_ok=%s bahaya(first=%s,scratch=%s) aman(first=%s,scratch=%s,pocketed=%s) "
		+ "| pilihan first_hit=%s cue_pocketed=%s target_id=%s speed=%s offset=%s hasil=%s")
		% [str(pre_ok),
			str(danger.get("first_hit_id", "?")), str(danger.get("cue_pocketed", "?")),
			str(safe.get("first_hit_id", "?")), str(safe.get("cue_pocketed", "?")),
			str(safe_pocketed),
			str(roll.get("first_hit_id", "?")), str(roll.get("cue_pocketed", "?")),
			str(result.get("target_id", "<hilang>")), str(result.get("speed", "<hilang>")),
			str(result.get("strike_offset", "<hilang>")), str(result)])
