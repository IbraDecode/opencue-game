class_name ShotPlanner
extends RefCounted
## Perencana tembakan AI Phase 4 berbasis rollout simulasi fisika yang sama.
##
## Model (sederhana, satu tembakan, deterministik):
##  - Untuk tiap bola target yang legal & aktif, tiap pocket diurutkan
##    secara geometri (jarak target->pocket + penalti sudut potong).
##    Posisi bidik dihitung dengan geometri "ghost ball" klasik:
##    ghost = posisi target - arah(target->pocket) * 2R, dengan R jari-jari
##    bola. Kandidat dilewati bila ghost di luar area main atau bila
##    sudut potong (cue->ghost terhadap target->pocket) > 85 derajat.
##  - Tiap kandidat geometri divariasikan dengan beberapa pengali
##    kecepatan (skala terhadap jarak cue->ghost dan target->pocket)
##    serta titik pukul (strike_offset) sesuai level: Pemula/Mudah hanya
##    tengah, Normal menambah follow, Sulit ke atas menambah draw,
##    Pakar/Master menambah sidespin kecil. Bila suatu target tidak
##    punya kandidat pocket, dibuat kandidat safety: bidik langsung ke
##    pusat target dengan kecepatan lembut.
##  - Semua kandidat diberi pra-skor geometri murah (jarak, sudut potong,
##    halangan di lintasan, deviasi kecepatan/spin dari nilai tengah),
##    lalu hanya sejumlah kandidat terbaik yang di-rollout sesuai
##    anggaran per level (Pemula 8, Mudah 16, Normal 24, Sulit 36,
##    Pakar 32, Master 32 (dibatasi sampai biaya rollout terukur di perangkat)). Pemilihan rollout memakai bonus keragaman
##    antar pasangan (target, pocket) agar satu pasangan tidak
##    mengisi seluruh anggaran.
##  - Error bidik per level (sudut maksimum Pemula 6°, Mudah 3,5°,
##    Normal 2°, Sulit 1°, Pakar 0,5°, Master 0°) dan error kecepatan
##    proporsional diturunkan dari hash deterministik atas
##    (level, shot_seed, target, pocket, varian kecepatan, varian spin).
##    Tidak ada RNG global; input sama selalu menghasilkan pilihan sama.
##  - Rollout: BilliardsSimulation BARU dibangun dari klon bola
##    (duplicate_state(); input tidak pernah dimutasi), cue_strike pada
##    bola 0, lalu dijalankan sampai rest (batas 30 detik simulasi).
##    Skor dari event simulasi: pocket target +1000, pocket bola legal
##    lain +300, kontak pertama legal +200, scratch -800, pocket bola 8
##    yang bukan target legal saat itu -600, pocket bola nonlegal lain
##    -400, tanpa kontak -400. Tambahan di luar daftar itu, dinyatakan
##    eksplisit: kontak pertama ilegal -300. Bonus posisi akhir bola cue
##    terhadap target legal berikutnya berbobot naik per level, dan ada
##    penalti jarak akhir bola target ke pocket tujuan. Angka prakiraan
##    kecepatan awal adalah estimasi perencanaan kasar (campuran fase
##    sliding->rolling), BUKAN konstanta fisika baru: penilaian akhir
##    selalu memakai model simulasi Phase 1 yang sebenarnya.
##
## Keterbatasan (jujur):
##  - Ini perencana SATU tembakan yang serakah (greedy): tidak merencanakan
##    rangkaian beberapa tembakan, tidak memodelkan strategi bertahan
##    lanjutan, bola di tangan, break, atau aturan "rail setelah kontak".
##  - Level "Master" di sini hanya berarti anggaran kandidat terbesar dan
##    error bidik nol dalam model planner ini. Ini BUKAN klaim kekuatan
##    master: belum ada bukti dari permainan penuh melawan manusia/AI lain.
##  - Error bidik adalah model sintetis deterministik per kandidat, bukan
##    simulasi kegagalan manusia yang terkalibrasi.
##  - Bobot skor rollout adalah heuristik desain Phase 4, belum dikalibrasi
##    terhadap data pertandingan.
##  - Planner memakai PhysicsConfig default. Bila kelak permainan memakai
##    konfigurasi meja lain, planner harus diberi konfigurasi yang sama.
##
## Implementasi independen berdasarkan geometri ghost-ball yang umum;
## tidak ada kode dari referensi berlisensi GPL (tailuge/billiards) yang
## disalin — sesuai batas lisensi di docs/RESEARCH.md.

const ROLLOUT_MAX_SECONDS: float = 30.0
const MAX_CUT_DEG: float = 85.0
const MIN_SPEED: float = 0.08
const MAX_SPEED: float = 5.5


## Pilih satu tembakan untuk posisi saat ini.
## balls: Array[BallState] (tidak akan dimutasi).
## legal_targets: Array[int] id kontak pertama yang legal (mis. dari
## EightBallRules.legal_targets()).
## level: 1..6 (Pemula, Mudah, Normal, Sulit, Pakar, Master), di-clamp.
## shot_seed: benih deterministik tambahan untuk error bidik per kandidat.
## Mengembalikan Dictionary berisi direction, speed, strike_offset,
## target_id, pocket, score, candidate_count (jumlah rollout dievaluasi),
## dan level_name.
func choose_shot(balls: Array, legal_targets: Array, level: int,
		shot_seed: int = 0, p_config: PhysicsConfig = null) -> Dictionary:
	var lvl := clampi(level, 1, 6)
	var cfg: PhysicsConfig = p_config if p_config != null else PhysicsConfig.new()
	var cue := _find_ball(balls, 0)
	if cue == null or not cue.active:
		return _fallback_shot(lvl, _first_legal_id(legal_targets))

	var legal_active: Array[int] = []
	var seen: Dictionary = {}
	for lt in legal_targets:
		var tid := int(lt)
		if seen.has(tid):
			continue
		seen[tid] = true
		var tb := _find_ball(balls, tid)
		if tb != null and tb.active and not tb.pocketed:
			legal_active.append(tid)
	if legal_active.is_empty():
		return _fallback_shot(lvl, _first_legal_id(legal_targets))

	var candidates: Array[Dictionary] = []
	for tid in legal_active:
		var target_ball := _find_ball(balls, tid)
		_add_pocket_candidates(candidates, balls, cfg, cue, target_ball,
			lvl, shot_seed)
		# Safety hanya bila target ini tidak menghasilkan kandidat pocket.
		var has_pocket_candidate := false
		for c in candidates:
			if int(c["target_id"]) == tid and not bool(c["is_safety"]):
				has_pocket_candidate = true
				break
		if not has_pocket_candidate:
			_add_safety_candidates(candidates, balls, cfg, cue, target_ball,
				lvl, shot_seed)

	if candidates.is_empty():
		return _fallback_shot(lvl, legal_active[0], _aim_at(balls, 0, legal_active[0]))

	var selected := _select_for_rollout(candidates, _rollout_budget(lvl))
	var best: Dictionary = {}
	var best_score := -INF
	for cand in selected:
		var s := _rollout_score(balls, cfg, cand, lvl, legal_active)
		if s > best_score:
			best_score = s
			best = cand
	if best.is_empty():
		return _fallback_shot(lvl, legal_active[0], _aim_at(balls, 0, legal_active[0]))

	return {
		"direction": best["direction"],
		"speed": float(best["speed"]),
		"strike_offset": best["strike_offset"],
		"target_id": int(best["target_id"]),
		"pocket": best["pocket"],
		"score": float(best_score),
		"candidate_count": selected.size(),
		"level_name": _level_name(lvl),
	}


# ---------------------------------------------------------------- kandidat

func _add_pocket_candidates(out: Array[Dictionary], balls: Array,
		cfg: PhysicsConfig, cue: BallState, target_ball: BallState,
		lvl: int, shot_seed: int) -> void:
	var r := cfg.ball_radius
	var pockets := cfg.pocket_positions()
	var order: Array[int] = []
	var pocket_cost: Dictionary = {}
	for pi in pockets.size():
		var pp: Vector2 = pockets[pi]
		var to_pocket := pp - target_ball.position
		if to_pocket.length() < 0.001:
			continue
		var obj_dir := to_pocket.normalized()
		var ghost := target_ball.position - obj_dir * (2.0 * r)
		if ghost.x < r or ghost.x > cfg.table_width - r \
				or ghost.y < r or ghost.y > cfg.table_height - r:
			continue
		var cue_to_ghost := ghost - cue.position
		if cue_to_ghost.length() < 0.000001:
			continue
		var cut_deg := _cut_angle_deg(cue_to_ghost, obj_dir)
		if cut_deg > MAX_CUT_DEG:
			continue
		# Urutan pocket: jarak objek-pocket + penalti sudut potong.
		pocket_cost[pi] = to_pocket.length() \
			+ pow(cut_deg / MAX_CUT_DEG, 2.0) * 0.8
		order.append(pi)
	# Urutkan indeks pocket menaik berdasarkan biaya (maks 6 pocket,
	# insertion sort manual yang deterministik, hindari lambda multiline).
	for i in order.size():
		for j in range(i + 1, order.size()):
			var ca := float(pocket_cost[order[i]])
			var cb := float(pocket_cost[order[j]])
			if cb < ca or (cb == ca and order[j] < order[i]):
				var tmp := order[i]
				order[i] = order[j]
				order[j] = tmp

	var multipliers := _speed_multipliers(lvl)
	var strikes := _strike_variants(lvl)
	var exclude: Dictionary = {0: true, target_ball.id: true}
	for pi in order:
		var pp: Vector2 = pockets[pi]
		var obj_dir := (pp - target_ball.position).normalized()
		var ghost := target_ball.position - obj_dir * (2.0 * r)
		var cue_to_ghost := ghost - cue.position
		var cut_deg := _cut_angle_deg(cue_to_ghost, obj_dir)
		var d_cue := cue_to_ghost.length()
		var d_obj := target_ball.position.distance_to(pp)
		var base_speed := _base_speed(cfg, d_cue, d_obj, cut_deg)
		var path_penalty := _path_penalty(balls, exclude, cue.position, ghost, r) \
			+ _path_penalty(balls, exclude, ghost, target_ball.position, r)
		var prescore := float(pocket_cost[pi]) + d_cue * 0.15 + path_penalty
		for speed_idx in multipliers.size():
			for spin_idx in strikes.size():
				var cand := _make_candidate(lvl, shot_seed, target_ball.id,
					pi, pp, cue_to_ghost.normalized(), base_speed,
					float(multipliers[speed_idx]), speed_idx,
					strikes[spin_idx], spin_idx, prescore, false)
				if not cand.is_empty():
					out.append(cand)


func _add_safety_candidates(out: Array[Dictionary], balls: Array,
		cfg: PhysicsConfig, cue: BallState, target_ball: BallState,
		lvl: int, shot_seed: int) -> void:
	var pockets := cfg.pocket_positions()
	var nearest_idx := 0
	var nearest_dist := INF
	for pi in pockets.size():
		var d := target_ball.position.distance_to(pockets[pi])
		if d < nearest_dist:
			nearest_dist = d
			nearest_idx = pi
	var to_target := target_ball.position - cue.position
	if to_target.length() < 0.000001:
		return
	var d_cue := to_target.length()
	var base_speed := clampf(sqrt(0.25 + 2.0 * 0.55 * d_cue), 0.35, 1.9)
	var exclude: Dictionary = {0: true, target_ball.id: true}
	var path_penalty := _path_penalty(balls, exclude, cue.position,
		target_ball.position, cfg.ball_radius)
	# Penalti besar: kandidat pocket dari target lain selalu didahulukan.
	var prescore := 3.0 + nearest_dist * 0.5 + d_cue * 0.15 + path_penalty
	var multipliers := _speed_multipliers(lvl)
	var strikes := _strike_variants(lvl)
	for speed_idx in multipliers.size():
		for spin_idx in strikes.size():
			var cand := _make_candidate(lvl, shot_seed, target_ball.id,
				nearest_idx, pockets[nearest_idx], to_target.normalized(),
				base_speed, float(multipliers[speed_idx]), speed_idx,
				strikes[spin_idx], spin_idx, prescore, true)
			if not cand.is_empty():
				out.append(cand)


func _make_candidate(lvl: int, shot_seed: int, target_id: int,
		pocket_idx: int, pocket_pos: Vector2, ideal_direction: Vector2,
		base_speed: float, speed_mult: float, speed_idx: int,
		strike_offset: Vector2, spin_idx: int, prescore: float,
		is_safety: bool) -> Dictionary:
	if ideal_direction.length() < 0.000001:
		return {}
	# Error bidik deterministik per kandidat (tanpa RNG global).
	var angle_u := _hash01(lvl, shot_seed, target_id, pocket_idx,
		speed_idx, spin_idx, 0)
	var speed_u := _hash01(lvl, shot_seed, target_id, pocket_idx,
		speed_idx, spin_idx, 1)
	var max_angle := deg_to_rad(_max_angle_deg(lvl))
	var angle_err := (2.0 * angle_u - 1.0) * max_angle
	var speed_frac := 0.20 * (_max_angle_deg(lvl) / 6.0)
	var speed_factor := 1.0 + (2.0 * speed_u - 1.0) * speed_frac
	var direction := ideal_direction.rotated(angle_err).normalized()
	var speed := clampf(base_speed * speed_mult * speed_factor,
		MIN_SPEED, MAX_SPEED)
	var off := strike_offset
	if off.length() > 0.75:
		off = off.normalized() * 0.75
	var score_penalty := prescore \
		+ absf(log(maxf(speed_mult, 0.01))) * 0.25 \
		+ off.length() * 0.04
	return {
		"direction": direction,
		"speed": speed,
		"strike_offset": off,
		"target_id": target_id,
		"pocket": pocket_pos,
		"pocket_idx": pocket_idx,
		"speed_idx": speed_idx,
		"spin_idx": spin_idx,
		"prescore": score_penalty,
		"is_safety": is_safety,
	}


func _select_for_rollout(candidates: Array[Dictionary],
		budget: int) -> Array[Dictionary]:
	var picked: Array[Dictionary] = []
	if candidates.is_empty() or budget <= 0:
		return picked
	var used: Array[bool] = []
	for i in candidates.size():
		used.append(false)
	var repeats: Dictionary = {}
	while picked.size() < budget:
		var best_idx := -1
		var best_eff := INF
		var best_pre := INF
		for i in candidates.size():
			if used[i]:
				continue
			var c := candidates[i]
			var key := "%d|%d" % [int(c["target_id"]), int(c["pocket_idx"])]
			var rep := int(repeats.get(key, 0))
			var eff := float(c["prescore"]) + float(rep) * 0.45
			var pre := float(c["prescore"])
			if eff < best_eff - 0.000000001 or best_idx < 0 \
					or (absf(eff - best_eff) <= 0.000000001 and pre < best_pre):
				best_eff = eff
				best_pre = pre
				best_idx = i
		if best_idx < 0:
			break
		used[best_idx] = true
		var bc := candidates[best_idx]
		var bkey := "%d|%d" % [int(bc["target_id"]), int(bc["pocket_idx"])]
		repeats[bkey] = int(repeats.get(bkey, 0)) + 1
		picked.append(bc)
	return picked


# ------------------------------------------------------------------ rollout

func _rollout_score(balls: Array, cfg: PhysicsConfig, cand: Dictionary,
		lvl: int, legal_active: Array[int]) -> float:
	var sim := BilliardsSimulation.new(cfg)
	# Klon diurutkan kanonik menurut id (ADR 0002) agar hasil rollout
	# tidak bergantung urutan input pemanggil.
	var clones: Array[BallState] = []
	for raw in balls:
		var b := raw as BallState
		if b != null:
			clones.append(b.duplicate_state())
	for i in range(1, clones.size()):
		var j := i
		while j > 0 and clones[j - 1].id > clones[j].id:
			var tmp := clones[j - 1]
			clones[j - 1] = clones[j]
			clones[j] = tmp
			j -= 1
	for c in clones:
		sim.balls.append(c)
	var speed := float(cand["speed"])
	var struck := sim.cue_strike(0, cand["direction"], speed,
		cand["strike_offset"])
	if not struck:
		return -1000000.0
	sim.run_until_rest(ROLLOUT_MAX_SECONDS)

	var legal_set: Dictionary = {}
	for tid in legal_active:
		legal_set[tid] = true
	var target_id := int(cand["target_id"])
	var pocket_pos: Vector2 = cand["pocket"]
	var score := 0.0
	var has_contact := false
	var pocketed_any := false
	var rail_after_contact := false
	for e in sim.events:
		var etype := str(e.get("type", ""))
		if etype == "pocket":
			var bid := int(e.get("ball_id", -1))
			if bid > 0:
				pocketed_any = true
			if bid == 0:
				score -= 800.0
			elif bid == target_id:
				score += 1000.0
			elif legal_set.has(bid):
				score += 300.0
			elif bid == 8:
				score -= 600.0
			elif bid > 0:
				score -= 400.0
		elif etype == "collision" and not has_contact:
			var a := int(e.get("a", -1))
			var b_id := int(e.get("b", -1))
			var other := -1
			if a == 0:
				other = b_id
			elif b_id == 0:
				other = a
			if other >= 0:
				has_contact = true
				if legal_set.has(other):
					score += 200.0
				else:
					# Kontak pertama ilegal: penalti tambahan di luar
					# daftar skor dasar (dinyatakan di komentar kepala).
					score -= 300.0
		elif etype == "cushion" or etype == "jaw":
			if has_contact:
				rail_after_contact = true
	# Kontak tanpa rel sesudahnya dan tanpa bola masuk adalah foul
	# menurut rules; hukum agar safety shot sadar aturan.
	if has_contact and not pocketed_any and not rail_after_contact:
		score -= 250.0
	if not has_contact:
		score -= 400.0

	var target_ball := sim.get_ball(target_id)
	if target_ball != null and target_ball.active \
			and not target_ball.pocketed:
		score -= target_ball.position.distance_to(pocket_pos) * 100.0

	var cue_ball := sim.get_ball(0)
	if cue_ball != null and cue_ball.active and not cue_ball.pocketed:
		var best_dist := INF
		for tid in legal_active:
			var lb := sim.get_ball(tid)
			if lb != null and lb.active and not lb.pocketed:
				best_dist = minf(best_dist,
					cue_ball.position.distance_to(lb.position))
		if best_dist < INF:
			var quality := clampf(1.0 - best_dist / 1.5, 0.0, 1.0)
			score += _position_weight(lvl) * quality

	# Tie-breaker kecil: di antara hasil setara, pilih tembakan lebih lembut.
	score -= speed * 0.25
	return score


# ------------------------------------------------------------------ bantuan

func _aim_at(balls: Array, from_id: int, to_id: int) -> Vector2:
	var from_ball := _find_ball(balls, from_id)
	var to_ball := _find_ball(balls, to_id)
	if from_ball == null or to_ball == null:
		return Vector2.RIGHT
	var d := to_ball.position - from_ball.position
	if d.length() < 0.001:
		return Vector2.RIGHT
	return d.normalized()


func _fallback_shot(lvl: int, target_id: int,
		dir: Vector2 = Vector2.RIGHT) -> Dictionary:
	return {
		"direction": dir,
		"speed": 0.5,
		"strike_offset": Vector2.ZERO,
		"target_id": target_id,
		"pocket": Vector2.ZERO,
		"score": -400.0,
		"candidate_count": 0,
		"level_name": _level_name(lvl),
	}


func _first_legal_id(legal_targets: Array) -> int:
	if legal_targets.is_empty():
		return 0
	return int(legal_targets[0])


func _find_ball(balls: Array, p_id: int) -> BallState:
	for raw in balls:
		var b := raw as BallState
		if b != null and b.id == p_id:
			return b
	return null


func _cut_angle_deg(cue_to_ghost: Vector2, obj_dir: Vector2) -> float:
	if cue_to_ghost.length() < 0.000001 or obj_dir.length() < 0.000001:
		return 180.0
	var dot := clampf(cue_to_ghost.normalized().dot(obj_dir.normalized()),
		-1.0, 1.0)
	return rad_to_deg(acos(dot))


## Estimasi kasar kecepatan awal cue agar bola target mencapai pocket.
## 0,55 m/s^2 adalah pendekatan decel campuran sliding->rolling untuk
## perencanaan saja (bukan konstanta simulasi); rollout-lah penilainya.
func _base_speed(cfg: PhysicsConfig, d_cue: float, d_obj: float,
		cut_deg: float) -> float:
	var rolling_decel := cfg.rolling_friction * cfg.gravity
	var v_obj := sqrt(maxf(2.0 * rolling_decel * d_obj, 0.0)) * 1.25 + 0.18
	var transfer := (1.0 + cfg.ball_restitution) * 0.5 \
		* maxf(cos(deg_to_rad(cut_deg)), 0.12)
	var v_hit := v_obj / transfer
	var v0 := sqrt(v_hit * v_hit + 2.0 * 0.55 * d_cue)
	return clampf(v0 * 1.15, 0.25, 4.0)


func _path_penalty(balls: Array, exclude: Dictionary, a: Vector2, b: Vector2,
		r: float) -> float:
	var penalty := 0.0
	for raw in balls:
		var ball := raw as BallState
		if ball == null or not ball.active or exclude.has(ball.id):
			continue
		var d := _point_segment_distance(ball.position, a, b)
		if d < 2.0 * r:
			penalty += 0.6
		elif d < 3.0 * r:
			penalty += 0.2
	return penalty


func _point_segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < 0.0000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Hash kecil deterministik -> [0, 1). Stream 0 = sudut, 1 = kecepatan.
func _hash01(lvl: int, shot_seed: int, target_id: int, pocket_idx: int,
		speed_idx: int, spin_idx: int, stream: int) -> float:
	var h: int = 1234567
	var values: Array[int] = [lvl, shot_seed, target_id, pocket_idx,
		speed_idx, spin_idx, stream]
	for v in values:
		var vv: int = ((v % 1000003) + 1000003) % 1000003
		h = (h * 31 + vv + 17) % 1000000007
		h = (h * 1103515245 + 12345) % 1000000007
	return float(h) / 1000000007.0


func _level_name(lvl: int) -> String:
	match lvl:
		1:
			return "Pemula"
		2:
			return "Mudah"
		3:
			return "Normal"
		4:
			return "Sulit"
		5:
			return "Pakar"
		_:
			return "Master"


func _rollout_budget(lvl: int) -> int:
	match lvl:
		1:
			return 8
		2:
			return 16
		3:
			return 24
		4:
			return 36
		5:
			return 32
		_:
			return 32


func _max_angle_deg(lvl: int) -> float:
	match lvl:
		1:
			return 6.0
		2:
			return 3.5
		3:
			return 2.0
		4:
			return 1.0
		5:
			return 0.5
		_:
			return 0.0


func _position_weight(lvl: int) -> float:
	match lvl:
		1:
			return 10.0
		2:
			return 25.0
		3:
			return 50.0
		4:
			return 90.0
		5:
			return 140.0
		_:
			return 200.0


func _speed_multipliers(lvl: int) -> Array[float]:
	match lvl:
		1:
			return [0.9, 1.25]
		2:
			return [0.85, 1.05, 1.35]
		3:
			return [0.8, 1.0, 1.25, 1.5]
		4:
			return [0.75, 0.95, 1.15, 1.4, 1.65]
		_:
			return [0.7, 0.9, 1.1, 1.32, 1.58, 1.85]


func _strike_variants(lvl: int) -> Array[Vector2]:
	match lvl:
		1, 2:
			return [Vector2.ZERO]
		3:
			return [Vector2.ZERO, Vector2(0.0, 0.35)]
		4:
			return [Vector2.ZERO, Vector2(0.0, 0.35), Vector2(0.0, -0.35)]
		_:
			return [
				Vector2.ZERO,
				Vector2(0.0, 0.35),
				Vector2(0.0, -0.35),
				Vector2(0.3, 0.15),
				Vector2(-0.3, -0.15),
			]
