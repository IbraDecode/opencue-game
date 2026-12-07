class_name MatchSession
extends RefCounted
## Sesi pertandingan tunggal OpenCue (seam Phase 5, lihat ADR 0002).
##
## MatchSession adalah pemilik tunggal satu BilliardsSimulation dan
## satu EightBallRules untuk satu pertandingan. Pemanggil (client
## kelak, dedicated server, AI/planner, atau replay) hanya mengirim
## PARAMETER tembakan lewat submit_shot():
##
##   {
##       "direction": Vector2.RIGHT,   # wajib, finite, panjang > 0,001
##       "speed": 6.0,                 # wajib, 0 < speed <= 12,0
##       "strike_offset": Vector2.ZERO # opsional, |offset| <= batas config
##   }
##
## Parameter yang tidak sah DITOLAK (bukan di-clamp diam-diam) dengan
## {"ok": false, "error": "..."} dan tanpa mengubah state simulasi
## maupun rules. Tembakan yang diterima dijalankan hanya lewat
## langkah substep bilangan bulat (advance_steps), tidak pernah
## lewat akumulator delta frame, sesuai ADR 0002.
##
## PhysicsConfig yang diserahkan ke _init dipakai apa adanya selama
## sesi berjalan (dibekukan per pertandingan); pemanggil tidak boleh
## mengubahnya di tengah sesi/replay.
##
## CATATAN KEJUJURAN: berkas ini adalah seam yang belum diintegrasikan
## ke playable_game.gd maupun jaringan multiplayer sungguhan. Jalur
## manusia di playable masih jalur lama sampai integrasi dilakukan
## pemimpin tim pada tugas berikutnya.

## Batas kecepatan awal bola cue (m/s) untuk tembakan yang sah.
const MAX_SHOT_SPEED: float = 12.0

## Panjang minimum direction yang masih diterima (sebelum dinormalisasi).
const MIN_DIRECTION_LENGTH: float = 0.001

## Batas waktu simulasi satu tembakan (detik substep) sebagai rem aman.
const MAX_SHOT_SECONDS: float = 60.0

var config: PhysicsConfig
var sim: BilliardsSimulation
var rules: EightBallRules

var _next_shot_is_break: bool = true
var _ball_in_hand_pending: bool = false


func _init(p_config: PhysicsConfig = null) -> void:
	config = p_config if p_config != null else PhysicsConfig.new()
	reset_match()


## Mulai pertandingan baru: simulasi baru dari RackLayout.break_positions
## dan rules yang di-reset. Tembakan berikutnya dianggap break dan
## tidak ada bola di tangan yang tertunda.
func reset_match() -> void:
	if config == null:
		config = PhysicsConfig.new()
	sim = BilliardsSimulation.new(config)
	if rules == null:
		rules = EightBallRules.new()
	else:
		rules.reset()
	# Urutan pemasangan bola mengikuti permainan existing: cue dulu,
	# lalu bola rack per baris.
	var positions := RackLayout.break_positions(config)
	var ordered_ids: Array = [0]
	ordered_ids.append_array(RackLayout.rack_ids())
	for id_value in ordered_ids:
		var ball_id := int(id_value)
		var pos: Vector2 = positions[ball_id]
		sim.add_ball(ball_id, pos)
	_next_shot_is_break = true
	_ball_in_hand_pending = false


## True bila tembakan berikutnya yang diterima adalah break.
func is_next_shot_break() -> bool:
	return _next_shot_is_break


## True bila rules tembakan terakhir memberi bola di tangan dan
## penempatan cue (place_cue_ball) masih tertunda.
func has_ball_in_hand_pending() -> bool:
	return _ball_in_hand_pending


func submit_shot(params: Dictionary) -> Dictionary:
	if sim == null or rules == null:
		return _reject("Sesi pertandingan belum dimulai.")
	if rules.game_over:
		return _reject("Pertandingan sudah selesai; tembakan ditolak.")
	if _ball_in_hand_pending:
		return _reject("Bola di tangan: tempatkan bola cue dengan place_cue_ball() sebelum menembak.")

	# --- direction: wajib, Vector2 finite, panjang > 0,001 ---
	var dir_param := _param_value(params, ["direction", "dir", "arah"])
	if not bool(dir_param[0]):
		return _reject("Parameter direction wajib diisi.")
	var dir_conv := _as_vector2(dir_param[1])
	if not bool(dir_conv[0]):
		return _reject("Direction wajib berupa Vector2 yang finite.")
	var direction: Vector2 = dir_conv[1]
	if not direction.is_finite():
		return _reject("Direction wajib berupa Vector2 yang finite.")
	if direction.length() <= MIN_DIRECTION_LENGTH:
		return _reject("Panjang direction harus lebih dari 0,001.")

	# --- speed: wajib, angka finite, 0 < speed <= MAX_SHOT_SPEED ---
	var speed_param := _param_value(params, ["speed", "power", "kecepatan"])
	if not bool(speed_param[0]):
		return _reject("Parameter speed wajib diisi.")
	if not _is_finite_number(speed_param[1]):
		return _reject("Speed wajib berupa angka yang finite.")
	var speed := float(speed_param[1])
	if speed <= 0.0 or speed > MAX_SHOT_SPEED:
		return _reject("Speed harus lebih dari 0 dan paling tinggi 12,0.")

	# --- strike_offset: opsional (default nol), finite, dalam batas ---
	var strike_offset := Vector2.ZERO
	var off_param := _param_value(params, ["strike_offset", "offset", "spin"])
	if bool(off_param[0]):
		var off_conv := _as_vector2(off_param[1])
		if not bool(off_conv[0]):
			return _reject("Strike offset wajib berupa Vector2 yang finite.")
		strike_offset = off_conv[1]
		if not strike_offset.is_finite():
			return _reject("Strike offset wajib berupa Vector2 yang finite.")
		if strike_offset.length() > config.max_strike_offset + 1e-9:
			return _reject("Magnitudo strike offset melebihi batas yang diizinkan.")

	# --- keadaan sesi/sim yang wajib untuk tembakan sah ---
	var cue := sim.get_ball(0)
	if cue == null or not cue.active:
		return _reject("Bola cue tidak aktif; tembakan ditolak.")
	if not sim.all_settled():
		return _reject("Bola masih bergerak; tembakan ditolak.")

	# Semua validasi lulus. Catat awal irisan event, pukul, lalu
	# majukan hanya lewat substep bilangan bulat sampai settled.
	var shot_is_break := _next_shot_is_break
	var event_start := sim.events.size()
	if not sim.cue_strike(0, direction.normalized(), speed, strike_offset):
		# Tidak tercapai bila validasi di atas benar; cue_strike tidak
		# mengubah state pada jalur false ini.
		return _reject("Bola cue tidak dapat dipukul.")
	var max_steps := 0
	if config.substep_dt > 0.0:
		max_steps = int(ceil(MAX_SHOT_SECONDS / config.substep_dt))
	var steps_done := 0
	while steps_done < max_steps and not sim.all_settled():
		sim.advance_steps(1)
		steps_done += 1

	# Ringkasan tembakan dari event simulasi (logika yang sama dengan
	# playable: first_hit, pocketed urut waktu, cue scratch, rail
	# setelah kontak pertama).
	var shot_events: Array = sim.events.slice(event_start)
	var pocketed_ids: Array = []
	var cue_pocketed := false
	var first_hit := 0
	var first_hit_seen := false
	var rail_after_contact := false
	for idx in range(event_start, sim.events.size()):
		var e: Dictionary = sim.events[idx]
		var event_type := str(e.get("type", ""))
		if event_type == "pocket":
			var bid := int(e.get("ball_id", -1))
			if bid == 0:
				cue_pocketed = true
			elif bid > 0:
				pocketed_ids.append(bid)
		elif event_type == "collision":
			var a := int(e.get("a", -1))
			var b := int(e.get("b", -1))
			if not first_hit_seen and (a == 0 or b == 0):
				first_hit = b if a == 0 else a
				first_hit_seen = true
		elif event_type == "cushion" or event_type == "jaw":
			if first_hit_seen:
				rail_after_contact = true
	var summary := {
		"pocketed_ids": pocketed_ids,
		"cue_pocketed": cue_pocketed,
		"first_hit_id": first_hit,
		"rail_after_contact": rail_after_contact,
		"is_break": shot_is_break,
	}
	var result: Dictionary = rules.evaluate_shot(summary)
	_next_shot_is_break = false
	_ball_in_hand_pending = bool(result.get("ball_in_hand", false))
	if bool(result.get("respot_eight", false)):
		_respot_eight()
	return {
		"ok": true,
		"result": result,
		"shot_events": shot_events,
		"is_break": shot_is_break,
	}


## Tempatkan bola cue saat bola di tangan tertunda (hasil rules
## tembakan terakhir). Posisi divalidasi-tolak tanpa mutasi bila:
## bukan momen ball-in-hand, tidak finite, di luar meja dengan
## margin satu jari-jari bola, terlalu dekat pusat pocket (radius
## tangkap + margin R*0,5), atau tumpang tindih bola aktif lain.
## Diterima: cue diaktifkan di pos dengan velocity/spin nol dan
## flag ball-in-hand dimatikan.
func place_cue_ball(pos: Vector2) -> Dictionary:
	if sim == null or rules == null:
		return _reject("Sesi pertandingan belum dimulai.")
	if rules.game_over:
		return _reject("Pertandingan sudah selesai; bola di tangan ditolak.")
	if not _ball_in_hand_pending:
		return _reject("Bola di tangan tidak tersedia saat ini.")
	if not pos.is_finite():
		return _reject("Posisi bola cue wajib berupa Vector2 yang finite.")
	var r := config.ball_radius
	if pos.x < r or pos.x > config.table_width - r \
			or pos.y < r or pos.y > config.table_height - r:
		return _reject("Posisi bola cue di luar area meja yang diizinkan.")
	var pocket_min := config.pocket_capture_radius + r * 0.5
	for pocket in config.pocket_positions():
		var pocket_pos: Vector2 = pocket
		if pos.distance_to(pocket_pos) < pocket_min:
			return _reject("Posisi bola cue terlalu dekat dengan kantong.")
	for other in sim.balls:
		if other.active and other.id != 0 \
				and other.position.distance_to(pos) < 2.0 * r:
			return _reject("Posisi bola cue tumpang tindih dengan bola lain.")
	var cue := sim.get_ball(0)
	if cue == null:
		return _reject("Bola cue tidak tersedia di sesi ini.")
	cue.position = pos
	cue.velocity = Vector2.ZERO
	cue.spin = Vector3.ZERO
	cue.active = true
	cue.pocketed = false
	_ball_in_hand_pending = false
	return {"ok": true, "position": pos}


## Salinan state semua bola (duplicate_state) terurut id 0-15,
## untuk planner/AI dan replay. Mengubah salinan tidak mengubah sesi.
func snapshot_balls() -> Array[BallState]:
	var out: Array[BallState] = []
	if sim == null:
		return out
	for ball_id in range(0, 16):
		var b := sim.get_ball(ball_id)
		if b != null:
			out.append(b.duplicate_state())
	return out


func _reject(message: String) -> Dictionary:
	return {"ok": false, "error": message}


## Ambil nilai parameter pertama yang ada dari daftar kunci.
## Mengembalikan [ditemukan, nilai].
func _param_value(params: Dictionary, keys: Array) -> Array:
	for key in keys:
		var k := str(key)
		if params.has(k):
			return [true, params.get(k)]
	return [false, null]


## Konversi Variant menjadi Vector2 bila bentuknya sah.
## Menerima Vector2, atau Array dua angka [x, y].
## Mengembalikan [berhasil, Vector2].
func _as_vector2(raw: Variant) -> Array:
	if raw is Vector2:
		return [true, raw]
	if raw is Array:
		var arr: Array = raw
		if arr.size() == 2 and _is_finite_number(arr[0]) \
				and _is_finite_number(arr[1]):
			return [true, Vector2(float(arr[0]), float(arr[1]))]
	return [false, Vector2.ZERO]


func _is_finite_number(raw: Variant) -> bool:
	var t := typeof(raw)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var v := float(raw)
		return v == v and absf(v) != INF
	return false


## Tempatkan ulang bola 8 (masuk saat break tanpa foul, lihat rules)
## ke spot bebas: spot foot, lalu head, lalu tengah, lalu grid
## seluruh meja. Urutan pencarian deterministik.
func _respot_eight() -> void:
	var b := sim.get_ball(8)
	if b == null:
		return
	var cy := config.table_height * 0.5
	b.position = _find_free_spot(8, [
		Vector2(config.table_width * 0.75, cy),
		Vector2(config.table_width * 0.25, cy),
		Vector2(config.table_width * 0.5, cy),
	])
	b.active = true
	b.pocketed = false
	b.velocity = Vector2.ZERO
	b.spin = Vector3.ZERO


## Cari posisi bebas terdekat dari daftar pilihan, lalu grid meja:
## di dalam meja dengan margin R, di luar zona tangkap pocket, dan
## tidak tumpang tindih bola aktif lain (selain ignore_id).
func _find_free_spot(ignore_id: int, preferred: Array) -> Vector2:
	for spot in preferred:
		var candidate: Vector2 = spot
		if _is_spot_free(candidate, ignore_id):
			return candidate
	var r := config.ball_radius
	var step := 2.0 * r * 0.75
	var y := r + 0.001
	while y <= config.table_height - r:
		var x := r + 0.001
		while x <= config.table_width - r:
			var grid_pos := Vector2(x, y)
			if _is_spot_free(grid_pos, ignore_id):
				return grid_pos
			x += step
		y += step
	# Jalan terakhir terdokumentasi (meja nyaris penuh): spot head.
	return Vector2(config.table_width * 0.25, config.table_height * 0.5)


func _is_spot_free(pos: Vector2, ignore_id: int) -> bool:
	if not pos.is_finite():
		return false
	var r := config.ball_radius
	if pos.x < r or pos.x > config.table_width - r \
			or pos.y < r or pos.y > config.table_height - r:
		return false
	var pocket_min := config.pocket_capture_radius + r * 0.5
	for pocket in config.pocket_positions():
		var pocket_pos: Vector2 = pocket
		if pos.distance_to(pocket_pos) < pocket_min:
			return false
	for other in sim.balls:
		if other.active and other.id != ignore_id \
				and other.position.distance_to(pos) < 2.0 * r:
			return false
	return true
