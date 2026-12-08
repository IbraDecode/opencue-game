class_name MatchSession
extends RefCounted
## Sesi pertandingan tunggal OpenCue (seam Phase 5, lihat ADR 0002).
##
## MatchSession adalah pemilik tunggal satu BilliardsSimulation dan
## satu EightBallRules untuk satu pertandingan. Pemanggil (client
## kelak, dedicated server, AI/planner, atau replay) hanya mengirim
## PARAMETER tembakan lewat submit_shot() (kanonik) atau begin_shot()
## (awal jalur animasi begin -> step -> complete):
##
##   {
##       "direction": Vector2.RIGHT,   # wajib, finite, panjang > 0,001
##       "speed": 6.0,                 # wajib, 0 < speed <= 12,0
##       "strike_offset": Vector2.ZERO # opsional, |offset| <= batas config
##   }
##
## Parameter yang tidak sah DITOLAK (bukan di-clamp diam-diam) dengan
## {"ok": false, "error": "..."} dan tanpa mengubah state simulasi
## maupun rules. Pada jalur kompetitif/replay tembakan yang
## diterima dijalankan hanya lewat langkah substep bilangan bulat
## (advance_steps), tidak pernah lewat akumulator delta frame,
## sesuai ADR 0002; akumulator frame hanya untuk animasi lokal
## step_frame().
##
## PhysicsConfig yang diserahkan ke _init DISALIN penuh (semua field)
## menjadi objek PhysicsConfig baru milik sesi saat _init: config
## sesi dibekukan per pertandingan (ADR 0002) sehingga perubahan
## objek config asal oleh pemanggil sesudahnya tidak mengubah sesi.
## Hasil begin_shot/submit_shot/complete_shot menyertakan
## "config_version" (CONFIG_VERSION) agar replay/server dapat
## mendeteksi ketidaksesuaian konfigurasi.
##
## Jalur animasi lokal tersedia lewat begin_shot() -> step_once()
## (satu substep bilangan bulat per panggilan) atau
## step_frame(delta) (akumulator frame untuk animasi) ->
## complete_shot(). Jalur step_frame hanya untuk animasi lokal;
## jalur kompetitif/replay tetap kanonik lewat substep bilangan
## bulat (advance_steps), misalnya submit_shot() yang
## diimplementasikan sebagai begin_shot + loop step_once sampai
## settled + complete_shot.
##
## CATATAN STATUS: berkas ini kini menjadi satu-satunya jalur tembak
## di playable (manusia dan AI) serta jalur otoritatif server
## loopback Phase 5. Jaringan internet-facing, lobby publik, dan
## reconnect belum ada — lihat docs/06-MULTIPLAYER.md.

## Versi konfigurasi pertandingan yang dibekukan sesi ini. Naikkan
## setiap perubahan fisika/config yang memengaruhi hasil replay
## (lihat ADR 0002).
const CONFIG_VERSION: int = 1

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
var _shot_active: bool = false
var _shot_event_start: int = 0
var _shot_is_break: bool = false
var _frame_accumulator: float = 0.0
var _shot_index: int = 0
var _canonical_shot: Dictionary = {}


func _init(p_config: PhysicsConfig = null) -> void:
	var source := p_config if p_config != null else PhysicsConfig.new()
	config = _frozen_config_copy(source)
	reset_match()


## Salinan beku PhysicsConfig: objek baru dengan SEMUA field var
## PhysicsConfig disalin satu per satu dari sumbernya (enumerasi
## mengikuti berkas game/physics/physics_config.gd). Sim sesi hanya
## memakai salinan ini.
func _frozen_config_copy(source: PhysicsConfig) -> PhysicsConfig:
	var copy := PhysicsConfig.new()
	copy.gravity = source.gravity
	copy.table_width = source.table_width
	copy.table_height = source.table_height
	copy.ball_radius = source.ball_radius
	copy.ball_mass = source.ball_mass
	copy.sliding_friction = source.sliding_friction
	copy.rolling_friction = source.rolling_friction
	copy.ball_restitution = source.ball_restitution
	copy.ball_friction = source.ball_friction
	copy.cushion_restitution = source.cushion_restitution
	copy.cushion_friction = source.cushion_friction
	copy.cushion_spin_retention = source.cushion_spin_retention
	copy.spin_decay = source.spin_decay
	copy.stop_speed = source.stop_speed
	copy.slip_threshold = source.slip_threshold
	copy.max_strike_offset = source.max_strike_offset
	copy.substep_dt = source.substep_dt
	copy.pocket_capture_radius = source.pocket_capture_radius
	copy.corner_pocket_mouth = source.corner_pocket_mouth
	copy.side_pocket_mouth = source.side_pocket_mouth
	copy.corner_jaw_angle_deg = source.corner_jaw_angle_deg
	copy.side_jaw_angle_deg = source.side_jaw_angle_deg
	copy.jaw_length = source.jaw_length
	return copy


## Mulai pertandingan baru: simulasi baru dari RackLayout.break_positions
## dan rules yang di-reset. Tembakan berikutnya dianggap break dan
## tidak ada bola di tangan yang tertunda.
## Restart otoritatif pertandingan: selalu berhasil dan membatalkan
## tembakan aktif apa pun (jalur pemulihan kegagalan tembakan).
## Pemanggil tidak boleh memakainya sebagai reset biasa di tengah laga.
## Reset juga mengembalikan _shot_index ke 0 dan mengosongkan
## _canonical_shot tembakan terakhir.
func reset_match() -> void:
	if config == null:
		config = PhysicsConfig.new()
	sim = BilliardsSimulation.new(config)
	if rules == null:
		rules = EightBallRules.new()
	else:
		rules.reset()
	# Urutan pemasangan kanonik menaik menurut id (ADR 0002), sama
	# dengan urutan rollout planner dan snapshot_balls().
	var positions := RackLayout.break_positions(config)
	var ordered_ids: Array = []
	for canon_id in range(0, 16):
		ordered_ids.append(canon_id)
	for id_value in ordered_ids:
		var ball_id := int(id_value)
		var pos: Vector2 = positions[ball_id]
		sim.add_ball(ball_id, pos)
	_next_shot_is_break = true
	_ball_in_hand_pending = false
	_shot_active = false
	_shot_event_start = 0
	_shot_is_break = false
	_frame_accumulator = 0.0
	_shot_index = 0
	_canonical_shot = {}


## True bila tembakan berikutnya yang diterima adalah break.
func is_next_shot_break() -> bool:
	return _next_shot_is_break


## True bila rules tembakan terakhir memberi bola di tangan dan
## penempatan cue (place_cue_ball) masih tertunda.
func has_ball_in_hand_pending() -> bool:
	return _ball_in_hand_pending


## --- Getter untuk UI (delegasi ke rules, read-only) ---

## Pemain yang sedang giliran menurut rules (0 bila sesi tak ada).
func current_player_id() -> int:
	return rules.current_player if rules != null else 0


## Target legal kontak pertama bagi pemain aktif (delegasi rules).
func legal_targets() -> Array:
	return rules.legal_targets() if rules != null else []


## Grup ("solid"/"stripe"/"eight"/"cue"/"") milik pemain tertentu.
func group_of_player_id(player_id: int) -> String:
	return rules.group_of(player_id) if rules != null else ""


## True bila grup kedua pemain sudah terbentuk menurut rules.
func groups_are_assigned() -> bool:
	return rules.groups_assigned if rules != null else false


## True bila pertandingan sudah selesai menurut rules.
func is_game_over() -> bool:
	return rules.game_over if rules != null else false


## Pemenang menurut rules (0 = belum ada pemenang).
func winner_id() -> int:
	return rules.winner_player if rules != null else 0


## Mulai satu tembakan (jalur animasi): validasi sama persis dengan
## submit_shot lama (parameter finite keras, batas speed/offset
## ditolak bukan di-clamp, game_over, ball-in-hand pending, cue
## aktif, semua bola settled, dan tidak ada tembakan aktif).
## Penolakan tanpa mutasi. Bila diterima: catat awal irisan event
## dan status break, pukul cue, aktifkan tembakan, reset akumulator
## frame, dan kembalikan {"ok": true, "is_break": ..., 
## "config_version": CONFIG_VERSION}. Pemanggil lalu memajukan
## tembakan lewat step_once()/step_frame() dan menutupnya dengan
## complete_shot(); submit_shot() adalah jalur kanonik lengkapnya.
func begin_shot(params: Dictionary) -> Dictionary:
	if sim == null or rules == null:
		return _reject("Sesi pertandingan belum dimulai.")
	if rules.game_over:
		return _reject("Pertandingan sudah selesai; tembakan ditolak.")
	if _ball_in_hand_pending:
		return _reject("Bola di tangan: tempatkan bola cue dengan place_cue_ball() sebelum menembak.")
	if _shot_active:
		return _reject("Tembakan masih aktif; selesaikan tembakan dengan complete_shot() sebelum menembak lagi.")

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

	# Semua validasi lulus. Kuantisasi kanonik ke grid tetap (ADR 0002)
	# sebelum pukulan: direction ternormalisasi dibulatkan per komponen
	# ke grid 0,0001, speed dan tiap komponen strike_offset ke grid
	# 0,01. Nilai terkuantisasi inilah yang benar-benar dipukul cue
	# (sim menormalisasi ulang direction — deterministik dalam satu
	# build) dan disimpan sebagai _canonical_shot untuk replay/server.
	var shot_is_break := _next_shot_is_break
	var event_start := sim.events.size()
	var normalized_direction := direction.normalized()
	# Skalar grid disimpan sebagai float biasa (bukan lewat komponen
	# Vector2/float32) agar nilai kanonik persis sama dengan nilai
	# gridnya (mis. 0,73, bukan 0,73000001907349); Vector2 untuk
	# cue_strike dibangun dari skalar yang sama persis.
	var canonical_dir_x := _quantize_grid(normalized_direction.x, 10000.0)
	var canonical_dir_y := _quantize_grid(normalized_direction.y, 10000.0)
	var canonical_speed := _quantize_grid(speed, 100.0)
	var canonical_off_x := _quantize_grid(strike_offset.x, 100.0)
	var canonical_off_y := _quantize_grid(strike_offset.y, 100.0)
	if not sim.cue_strike(0, Vector2(canonical_dir_x, canonical_dir_y),
			canonical_speed, Vector2(canonical_off_x, canonical_off_y)):
		# Hampir tidak tercapai bila validasi di atas benar (mis.
		# speed positif sangat kecil yang terkuantisasi menjadi 0);
		# cue_strike tidak mengubah state pada jalur false ini.
		return _reject("Bola cue tidak dapat dipukul.")
	_canonical_shot = {
		"direction": [canonical_dir_x, canonical_dir_y],
		"speed": canonical_speed,
		"strike_offset": [canonical_off_x, canonical_off_y],
	}
	_shot_event_start = event_start
	_shot_is_break = shot_is_break
	_shot_active = true
	_frame_accumulator = 0.0
	return {
		"ok": true,
		"is_break": shot_is_break,
		"config_version": CONFIG_VERSION,
		"canonical_shot": _canonical_shot.duplicate(true),
	}


## Majukan tembakan aktif tepat satu substep bilangan bulat
## (advance_steps(1), jalur kanonik ADR 0002) bila belum settled.
## Mengembalikan True bila settled, atau True bila tidak ada
## tembakan aktif (tidak ada yang perlu dipajukan).
func step_once() -> bool:
	if not _shot_active or sim == null:
		return true
	if not sim.all_settled():
		sim.advance_steps(1)
	return sim.all_settled()


## Majukan tembakan aktif untuk animasi lokal sebesar delta frame:
## delta diakumulasikan, lalu advance_steps(1) dijalankan selama
## akumulator mencapai satu substep_dt dan bola belum settled.
## Mengembalikan settled. Tanpa tembakan aktif selalu True; delta
## tidak finite atau <= 0 tidak memajukan apa pun dan hanya
## melaporkan status settled kini. Jalur ini BUKAN jalur
## kompetitif/replay: submit_shot tetap kanonik per-substep.
func step_frame(delta: float) -> bool:
	if not _shot_active or sim == null:
		return true
	if not _is_finite_number(delta) or delta <= 0.0:
		return sim.all_settled()
	if config == null or config.substep_dt <= 0.0 \
			or not _is_finite_number(config.substep_dt):
		return sim.all_settled()
	_frame_accumulator += delta
	while _frame_accumulator >= config.substep_dt and not sim.all_settled():
		sim.advance_steps(1)
		_frame_accumulator -= config.substep_dt
	return sim.all_settled()


## Tutup tembakan aktif yang sudah settled: bangun ringkasan dari
## irisan event sejak _shot_event_start, evaluasi rules, respot
## bola 8 internal bila hasil memintanya, perbarui flag
## ball-in-hand/break berikutnya, dan nonaktifkan tembakan.
## Tanpa tembakan aktif, atau bila bola masih bergerak, ditolak
## tanpa evaluasi/mutasi rules (tembakan tetap aktif pada
## penolakan "belum settled").
func complete_shot() -> Dictionary:
	if not _shot_active:
		return _reject("Tidak ada tembakan aktif untuk diselesaikan.")
	if sim == null or rules == null:
		return _reject("Sesi pertandingan belum dimulai.")
	if not sim.all_settled():
		return _reject("Bola masih bergerak; selesaikan tembakan dulu.")
	var shot_is_break := _shot_is_break
	var event_start := _shot_event_start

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
	_shot_active = false
	_frame_accumulator = 0.0
	_shot_index += 1
	return {
		"ok": true,
		"result": result,
		"shot_events": shot_events,
		"is_break": shot_is_break,
		"config_version": CONFIG_VERSION,
		"canonical_shot": _canonical_shot.duplicate(true),
	}


## Jalur kanonik lengkap satu tembakan: begin_shot() lalu
## step_once() (tepat satu advance_steps(1) per langkah, batas
## MAX_SHOT_SECONDS seperti rem aman lama) sampai settled, lalu
## complete_shot(). Penolakan begin_shot dikembalikan apa adanya
## tanpa mutasi; perilaku/hasil lain identik dengan submit_shot
## versi sebelumnya, ditambah "config_version".
func submit_shot(params: Dictionary) -> Dictionary:
	var begun := begin_shot(params)
	if not bool(begun.get("ok", false)):
		return begun
	var max_steps := 0
	if config != null and config.substep_dt > 0.0:
		max_steps = int(ceil(MAX_SHOT_SECONDS / config.substep_dt))
	var steps_done := 0
	while steps_done < max_steps and not sim.all_settled():
		step_once()
		steps_done += 1
	return complete_shot()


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
	if _shot_active:
		return _reject("Tembakan masih aktif; penempatan bola di tangan ditolak.")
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


## Snapshot bola sebagai data polos siap-JSON (Phase 5): dari
## snapshot_balls() terurut id menaik, tiap bola menjadi
## {"id": int, "p": [x, y], "v": [x, y], "s": [sx, sy, sz],
## "a": active, "pocketed": pocketed}. Server mengirim bentuk ini
## lewat JSON.stringify(snapshot_balls_data()); klien memuatnya
## kembali lewat load_snapshot_data(). Fungsi ini tidak mengubah
## sesi dan tidak mengubah perilaku snapshot_balls() lama.
func snapshot_balls_data() -> Array:
	var out: Array = []
	for ball_value in snapshot_balls():
		var b: BallState = ball_value
		out.append({
			"id": b.id,
			"p": [b.position.x, b.position.y],
			"v": [b.velocity.x, b.velocity.y],
			"s": [b.spin.x, b.spin.y, b.spin.z],
			"a": b.active,
			"pocketed": b.pocketed,
		})
	return out


## Muat snapshot data dari snapshot_balls_data() (langsung atau
## hasil JSON.parse_string atas JSON.stringify-nya) ke bola-bola
## simulasi sesi ini. Validasi dua tahap tanpa mutasi bila gagal:
## data harus tepat 16 entri Dictionary; tiap entri wajib punya
## kunci "id"/"p"/"v"/"s"/"a"/"pocketed"; id bilangan bulat 0..15
## dan unik (angka JSON pecahan bulat diterima); "p"/"v" array
## tepat 2 angka finite, "s" tepat 3 angka finite; "a"/"pocketed"
## bool; dan semua bola sim 0..15 harus ada. Bila satu syarat pun
## gagal, fungsi mengembalikan false TANPA mengubah bola mana pun
## (semua entri diparsing ke tabel sementara dulu). Bila valid,
## tulis posisi/kecepatan/spin/active/pocketed tiap bola dan
## kembalikan true. Rules, flag tembakan, dan akumulator frame
## tidak disentuh; pemanggil bertanggung jawab memuat snapshot
## hanya di antara tembakan (bukan saat tembakan aktif).
func load_snapshot_data(data: Array) -> bool:
	if sim == null:
		return false
	if data.size() != 16:
		return false
	var parsed: Dictionary = {}
	for entry_value in data:
		if typeof(entry_value) != TYPE_DICTIONARY:
			return false
		var entry: Dictionary = entry_value
		for required_key in ["id", "p", "v", "s", "a", "pocketed"]:
			if not entry.has(required_key):
				return false
		var raw_id: Variant = entry["id"]
		if not _is_finite_number(raw_id):
			return false
		var id_number := float(raw_id)
		if id_number != floorf(id_number) or id_number < 0.0 \
				or id_number > 15.0:
			return false
		var ball_id := int(id_number)
		if parsed.has(ball_id):
			return false
		if typeof(entry["a"]) != TYPE_BOOL \
				or typeof(entry["pocketed"]) != TYPE_BOOL:
			return false
		var p_conv := _snapshot_number_array(entry["p"], 2)
		if not bool(p_conv[0]):
			return false
		var v_conv := _snapshot_number_array(entry["v"], 2)
		if not bool(v_conv[0]):
			return false
		var s_conv := _snapshot_number_array(entry["s"], 3)
		if not bool(s_conv[0]):
			return false
		parsed[ball_id] = {
			"p": p_conv[1],
			"v": v_conv[1],
			"s": s_conv[1],
			"a": bool(entry["a"]),
			"pocketed": bool(entry["pocketed"]),
		}
	if parsed.size() != 16:
		return false
	for ball_id in range(0, 16):
		if not parsed.has(ball_id) or sim.get_ball(ball_id) == null:
			return false
	# Semua validasi lulus; baru sekarang tulis ke bola sim.
	for ball_id in range(0, 16):
		var ball := sim.get_ball(ball_id)
		var values: Dictionary = parsed[ball_id]
		var p_arr: Array = values["p"]
		var v_arr: Array = values["v"]
		var s_arr: Array = values["s"]
		ball.position = Vector2(float(p_arr[0]), float(p_arr[1]))
		ball.velocity = Vector2(float(v_arr[0]), float(v_arr[1]))
		ball.spin = Vector3(
			float(s_arr[0]), float(s_arr[1]), float(s_arr[2]))
		ball.active = bool(values["a"])
		ball.pocketed = bool(values["pocketed"])
	return true


## Snapshot state pertandingan lengkap versi 2 sebagai data polos
## siap-JSON: bola (snapshot_balls_data()) ditambah seluruh state
## rules dan flag sesi yang menentukan kelanjutan pertandingan,
## persis dengan kunci {"version", "config_version", "shot_index",
## "current_player", "groups_assigned", "group_of",
## "rules_pocketed", "game_over", "winner",
## "ball_in_hand_pending", "next_is_break", "balls"}.
## "group_of" berkunci string "1"/"2" dan "rules_pocketed"
## berkunci string "1".."15" agar bentuknya stabil melewati JSON.
## Fungsi ini tidak mengubah sesi.
func snapshot_state_data() -> Dictionary:
	var group_data: Dictionary = {"1": "", "2": ""}
	var pocketed_data: Dictionary = {}
	for ball_id in range(1, 16):
		pocketed_data[str(ball_id)] = false
	if rules != null:
		group_data["1"] = str(rules.group_of_player.get(1, ""))
		group_data["2"] = str(rules.group_of_player.get(2, ""))
		for ball_id in range(1, 16):
			pocketed_data[str(ball_id)] = bool(
				rules.pocketed.get(ball_id, false))
	return {
		"version": 2,
		"config_version": CONFIG_VERSION,
		"shot_index": _shot_index,
		"current_player": rules.current_player if rules != null else 1,
		"groups_assigned": rules.groups_assigned if rules != null else false,
		"group_of": group_data,
		"rules_pocketed": pocketed_data,
		"game_over": rules.game_over if rules != null else false,
		"winner": rules.winner_player if rules != null else 0,
		"ball_in_hand_pending": _ball_in_hand_pending,
		"next_is_break": _next_shot_is_break,
		"balls": snapshot_balls_data(),
	}


## Muat snapshot_state_data() (langsung atau hasil JSON.parse_string
## atas JSON.stringify-nya) secara ATOMIK dua fase. Fase validasi
## memeriksa SEMUA syarat tanpa mutasi apa pun: tidak ada tembakan
## aktif; data Dictionary; version == 2 dan config_version ==
## CONFIG_VERSION; "balls" tepat 16 entri yang lolos
## BallState.from_data dengan id unik 0..15 dan semua angka finite
## (divalidasi ke daftar sementara dulu — load_snapshot_data TIDAK
## dipanggil sebelum validasi lain lulus); current_player 1/2;
## groups_assigned bool; "group_of" tepat kunci "1"/"2" bernilai
## ""/"solid"/"stripe" (kedua grup berbeda {solid, stripe} bila
## groups_assigned, keduanya "" bila tidak); "rules_pocketed"
## tepat 15 kunci "1".."15" bernilai bool; game_over bool dan
## winner bilangan bulat 0..2 yang konsisten (game_over berarti
## winner 1/2, sebaliknya winner 0); ball_in_hand_pending dan
## next_is_break bool; shot_index bilangan bulat >= 0. Bidang
## bilangan bulat menerima float integral hasil JSON (mis. 2.0).
## Bila satu syarat pun gagal, kembalikan false TANPA mengubah
## bola, rules, flag, maupun _shot_index sesi. Bila semua valid,
## terapkan bola ke sim lewat load_snapshot_data(), tulis rules
## (pocketed int->bool, group_of_player, groups_assigned,
## current_player, game_over, winner_player), flag pending/break
## berikutnya, dan _shot_index; _shot_active tetap false.
func load_state_data(data: Variant) -> bool:
	if _shot_active:
		return false
	if sim == null or rules == null:
		return false
	if not (data is Dictionary):
		return false
	var state: Dictionary = data

	var version_conv := _state_int_value(state.get("version", null))
	if not bool(version_conv[0]) or int(version_conv[1]) != 2:
		return false
	var config_conv := _state_int_value(
		state.get("config_version", null))
	if not bool(config_conv[0]) or int(config_conv[1]) != CONFIG_VERSION:
		return false
	var shot_index_conv := _state_int_value(state.get("shot_index", null))
	if not bool(shot_index_conv[0]) or int(shot_index_conv[1]) < 0:
		return false
	var current_conv := _state_int_value(
		state.get("current_player", null))
	if not bool(current_conv[0]) \
			or (int(current_conv[1]) != 1 and int(current_conv[1]) != 2):
		return false
	if typeof(state.get("groups_assigned", null)) != TYPE_BOOL:
		return false
	var groups_assigned := bool(state["groups_assigned"])

	if typeof(state.get("group_of", null)) != TYPE_DICTIONARY:
		return false
	var group_data: Dictionary = state["group_of"]
	if group_data.size() != 2 or not group_data.has("1") \
			or not group_data.has("2"):
		return false
	if typeof(group_data["1"]) != TYPE_STRING \
			or typeof(group_data["2"]) != TYPE_STRING:
		return false
	var group_1 := str(group_data["1"])
	var group_2 := str(group_data["2"])
	for group_value in [group_1, group_2]:
		if group_value != "" and group_value != "solid" \
				and group_value != "stripe":
			return false
	if groups_assigned:
		var pair_ok := (group_1 == "solid" and group_2 == "stripe") \
			or (group_1 == "stripe" and group_2 == "solid")
		if not pair_ok:
			return false
	elif group_1 != "" or group_2 != "":
		return false

	if typeof(state.get("rules_pocketed", null)) != TYPE_DICTIONARY:
		return false
	var pocketed_data: Dictionary = state["rules_pocketed"]
	if pocketed_data.size() != 15:
		return false
	for ball_id in range(1, 16):
		var pocketed_key := str(ball_id)
		if not pocketed_data.has(pocketed_key):
			return false
		if typeof(pocketed_data[pocketed_key]) != TYPE_BOOL:
			return false

	if typeof(state.get("game_over", null)) != TYPE_BOOL:
		return false
	var game_over := bool(state["game_over"])
	var winner_conv := _state_int_value(state.get("winner", null))
	if not bool(winner_conv[0]):
		return false
	var winner := int(winner_conv[1])
	if winner < 0 or winner > 2:
		return false
	if game_over:
		if winner != 1 and winner != 2:
			return false
	elif winner != 0:
		return false

	if typeof(state.get("ball_in_hand_pending", null)) != TYPE_BOOL:
		return false
	if typeof(state.get("next_is_break", null)) != TYPE_BOOL:
		return false
	# Konsistensi-silang antarfield (audit arsitek): pertandingan yang
	# sudah selesai tidak mungkin menyisakan ball-in-hand pending, dan
	# flag break berikutnya hanya benar sebelum tembakan pertama.
	if game_over and bool(state["ball_in_hand_pending"]):
		return false
	var shot_index_again := _state_int_value(state.get("shot_index", null))
	if bool(state["next_is_break"]) and bool(shot_index_again[0]) \
			and int(shot_index_again[1]) > 0:
		return false

	if typeof(state.get("balls", null)) != TYPE_ARRAY:
		return false
	var balls_data: Array = state["balls"]
	if balls_data.size() != 16:
		return false
	var parsed_balls: Dictionary = {}
	for entry_value in balls_data:
		var ball := BallState.from_data(entry_value)
		if ball == null:
			return false
		if ball.id < 0 or ball.id > 15:
			return false
		if parsed_balls.has(ball.id):
			return false
		parsed_balls[ball.id] = ball
	if parsed_balls.size() != 16:
		return false
	for ball_id in range(0, 16):
		if not parsed_balls.has(ball_id) or sim.get_ball(ball_id) == null:
			return false

	# Semua validasi lulus; baru sekarang muat bola dan rules.
	if not load_snapshot_data(balls_data):
		return false
	var new_pocketed: Dictionary = {}
	for ball_id in range(1, 16):
		new_pocketed[ball_id] = bool(pocketed_data[str(ball_id)])
	rules.pocketed = new_pocketed
	rules.group_of_player = {1: group_1, 2: group_2}
	rules.groups_assigned = groups_assigned
	rules.current_player = int(current_conv[1])
	rules.game_over = game_over
	rules.winner_player = winner
	_ball_in_hand_pending = bool(state["ball_in_hand_pending"])
	_next_shot_is_break = bool(state["next_is_break"])
	_shot_index = int(shot_index_conv[1])
	_frame_accumulator = 0.0
	_canonical_shot = {}
	return true


## Ubah Variant menjadi array float tepat expected_size bila semua
## elemennya angka finite. Mengembalikan [berhasil, Array[float]].
func _snapshot_number_array(raw: Variant, expected_size: int) -> Array:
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


## Nilai bilangan bulat dari Variant untuk field snapshot v2:
## int langsung, atau float integral finite hasil JSON.parse_string
## (mis. 2.0) yang dikonversi eksplisit ke int. Bool, string,
## float non-integral, dan magnitudo di luar rentang aman float
## (> 2^53) ditolak. Mengembalikan [berhasil, int].
func _state_int_value(raw: Variant) -> Array:
	if not _is_finite_number(raw):
		return [false, 0]
	var value := float(raw)
	if value != floorf(value) or absf(value) > 9007199254740991.0:
		return [false, 0]
	return [true, int(value)]


## Bulatkan value ke grid 1/scale (round(value * scale) / scale)
## untuk kuantisasi kanonik tembakan ADR 0002; -0,0 dinormalisasi
## menjadi 0,0 agar representasi kanonik stabil.
func _quantize_grid(value: float, scale: float) -> float:
	var quantized := roundf(value * scale) / scale
	if quantized == 0.0:
		return 0.0
	return quantized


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
