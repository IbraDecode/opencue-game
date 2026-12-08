extends Node3D
## OpenCue — permainan Phase 3 (visual & UX), lokal 2 pemain hotseat,
## ditambah mode "Lawan AI" lokal (Phase 4).
##
## Bermain: gerakan mouse untuk membidik, tahan klik kiri untuk power
## lalu lepas untuk menembak. Q/E spin samping, R/F atas/bawah,
## C ganti kamera, Esc kembali ke menu utama, Enter tanding ulang
## setelah selesai. Di layar sentuh: tombol TEMBAK (tahan = charge,
## lepas = tembak) dan tombol spin di kanan bawah memakai jalur
## charge/tembak yang sama dengan mouse.
## Permainan dibuka lewat menu awal (CanvasLayer): belum bisa
## menembak sampai "Mulai Pertandingan" (hotseat 2 pemain lokal)
## atau "Lawan AI" ditekan, sedangkan simulasi tetap digambar di
## belakang menu. Pada mode AI, Pemain 2 dikendalikan ShotPlanner
## (game/ai/shot_planner.gd, kontrak choose_shot) lewat fase
## AI_THINKING dan jalur tembakan yang sama dengan manusia.
## Seluruh gerak dan keputusan aturan berasal dari MatchSession
## (game/core/match_session.gd) sebagai pemilik tunggal simulasi dan
## rules: gameplay hanya mengirim parameter tembakan lewat
## begin_shot(), memajukan langkah lewat step_frame(), menyelesaikan
## tembakan lewat complete_shot(), dan membaca snapshot sesi untuk
## visual/HUD. Mode "Multiplayer (Loopback)" memakai
## MultiplayerClient (game/server/multiplayer_client.gd): proses
## server otoritatif yang mensimulasikan dan memutuskan rules;
## sesi lokal di mode itu hanya mirror presentasi dari snapshot
## server (load_snapshot_data, dan load_state_data dari
## match_state saat sinkronisasi ulang), tanpa complete_shot lokal.

enum Phase { AIMING, ROLLING, BALL_IN_HAND, GAME_OVER, AI_THINKING }

var _config: PhysicsConfig
## Satu-satunya pemilik state pertandingan (simulasi + rules).
## Gameplay tidak pernah menulis langsung ke BallState milik sesi;
## semua mutasi lewat begin_shot/step_frame/complete_shot/
## place_cue_ball/reset_match pada objek ini. Pengecualian mode
## Multiplayer (Loopback): sesi lokal hanya mirror presentasi dari
## snapshot server (load_snapshot_data), bukan pemilik hasil;
## tembakan/penempatan dikirim lewat MultiplayerClient ke server
## otoritatif dan fase hanya berubah dari hasil server.
var _session: MatchSession
## Referensi BACA ke simulasi milik _session (dipasang ulang di
## _setup_rack setelah reset_match). Dipakai hanya untuk membaca
## posisi/kecepatan bola bagi sinkronisasi node, bidikan, kamera,
## dan pencarian spot lokal; penulisan ke state bola hanya lewat
## sesi, tidak lewat alias ini.
var _sim: BilliardsSimulation
## Posisi pratinjau visual bola putih saat ball-in-hand manusia.
## Hanya menggerakkan node MeshInstance3D; posisi sim tidak diubah
## sampai klik memanggil _session.place_cue_ball().
var _cue_preview_pos: Vector2 = Vector2.ZERO
## True bila giliran AI berhenti karena penempatan/tembakan ditolak
## sesi. Mencegah _physics_process mengulang percobaan AI tanpa henti;
## pesan error sesi tetap terlihat di HUD.
var _ai_blocked: bool = false
var _nodes: Dictionary = {}
var _phase: int = Phase.AIMING
var _charging: bool = false
var _charge: float = 0.0
var _charge_dir: float = 1.0
var _aim_dir: Vector2 = Vector2.RIGHT
var _strike_offset: Vector2 = Vector2.ZERO
var _cam_mode: int = 0
var _camera: Camera3D
var _hud: Label
var _message: String = ""
var _aim_beam: MeshInstance3D
var _obj_beam: MeshInstance3D
var _ghost: MeshInstance3D
var _spin_marker: MeshInstance3D
var _menu_open: bool = true
var _menu_layer: CanvasLayer
var _hud_layer: CanvasLayer
var _about_label: Label
var _power_fill: ColorRect
var _turn_chip: ColorRect
var _turn_label: Label
var _cam_target_smooth: Vector3 = Vector3.ZERO
var _cam_ready: bool = false
## Mode lawan AI lokal: false = hotseat 2 pemain (tombol "Mulai
## Pertandingan"), true = Pemain 2 adalah AI (tombol "Lawan AI").
## _ai_level 1-6 mengikuti OptionButton kesulitan; _ai_shot_count
## adalah seed berurutan yang diteruskan ke ShotPlanner dan
## direset setiap _setup_rack.
var _mode_ai: bool = false
var _ai_level: int = 3
var _ai_shot_count: int = 0
var _ai_think_timer: float = 0.0
var _ai_level_option: OptionButton
var _shot_planner: RefCounted
## Mode multiplayer loopback (server otoritatif di proses server):
## _mp_client adalah lapisan jaringan klien; _session lokal hanya
## mirror presentasi yang dimuat dari snapshot server lewat
## load_snapshot_data(). _mp_my_player adalah slot dari server
## (1/2); _mp_my_turn dan _mp_waiting dikelola HANYA dari event
## server (match_started berarti Pemain 1 mulai; shot_resolved
## membawa next_player rules di dalam amplop result server;
## match_state memuat rules sesi lokal dari state server
## sehingga status sesi hasil muatan itu boleh dibaca), bukan
## dari rules sesi lokal hasil reset yang selalu mulai di
## Pemain 1. _mp_pending_action menandai aksi yang
## sedang menunggu jawaban server ("shot"/"place") agar error
## server bisa memulihkan keadaan tunggu yang benar.
var _mode_mp: bool = false
var _mp_client: MultiplayerClient = null
var _mp_my_player: int = 0
var _mp_my_turn: bool = false
var _mp_waiting: bool = false
var _mp_animating: bool = false
var _mp_anim_t: float = 0.0
var _mp_anim_from: Dictionary = {}
var _mp_anim_to: Dictionary = {}
var _mp_pending_result: Dictionary = {}
var _mp_pending_action: String = ""
var _mp_server_error_seen: bool = false
## String JSON replay sesi server dari shot_result MP terakhir;
## hanya disimpan di memori sampai game_over MP, lalu ditulis
## ke user://replays/last_match.json oleh _mp_write_last_replay().
var _mp_last_replay_json: String = ""
## Salinan token gabung assignment yang dimuat dari config lokal
## untuk indikator HUD; nilai otoritatif yang dikirim adalah
## _mp_client.join_token (lihat _load_mp_join_token).
var _mp_join_token: String = ""

const PLAYER1_COLOR := Color(0.13, 0.48, 0.95)
const PLAYER2_COLOR := Color(0.95, 0.52, 0.13)
const POWER_BAR_WIDTH := 340.0
## Item OptionButton kesulitan AI, urut level 1-6 (default Normal=3).
const AI_LEVEL_NAMES: Array[String] = [
	"Pemula", "Mudah", "Normal", "Sulit", "Pakar", "Master",
]
const AI_THINK_DELAY := 0.7
## Durasi animasi node bola multiplayer menuju posisi snapshot
## hasil tembakan server (detik).
const MP_ANIM_DURATION := 0.45
## Berkas ConfigFile lokal untuk token multiplayer (section
## "multiplayer"): key "token" adalah token reconnect lobby,
## key "join_token" adalah token gabung per-pemain assignment
## backend. Keduanya terpisah dan hanya di user:// lokal
## perangkat ini, bukan kredensial akun. Penguji mengisi
## join_token manual ke berkas ini (belum ada UI untuk itu).
const MP_CONFIG_PATH := "user://opencue_mp.cfg"
## Berkas replay pertandingan MP terakhir di perangkat ini;
## ditulis dari replay_json server saat game_over MP.
const MP_REPLAY_PATH := "user://replays/last_match.json"
const MP_REPLAY_DIR := "user://replays"

const SOLID_COLORS: Array[Color] = [
	Color(0.95, 0.80, 0.15), Color(0.15, 0.30, 0.85), Color(0.85, 0.15, 0.15),
	Color(0.55, 0.20, 0.70), Color(0.90, 0.45, 0.10), Color(0.12, 0.60, 0.25),
	Color(0.45, 0.12, 0.12),
]


func _ready() -> void:
	_config = PhysicsConfig.new()
	_session = MatchSession.new(_config)
	_build_environment()
	_build_balls()
	_build_helpers()
	_build_hud()
	_build_menu()
	_setup_rack()


func _physics_process(delta: float) -> void:
	# Animasi hasil tembakan multiplayer: node digerakkan menuju
	# posisi snapshot server (posisi sim mirror sudah final sejak
	# snapshot dimuat). Sesi lokal TIDAK disimulasikan di mode MP.
	if _mode_mp and _mp_animating:
		_step_mp_shot_anim(delta)
	# Simulasi tetap berjalan/digambar walau menu terbuka; menu hanya
	# memblokir bidikan, charge, dan tembakan dari input pemain.
	if _phase == Phase.ROLLING and _session != null and not _mode_mp:
		var settled := bool(_session.step_frame(minf(delta, 0.05)))
		_sync_nodes()
		_rotate_balls_visual(delta)
		if settled:
			_finish_shot()
	# Giliran AI: hitung mundur singkat (~0,7 detik) lalu tembak lewat
	# ShotPlanner. Timer berhenti selama menu terbuka (mis. Esc) dan
	# saat AI terblokir oleh penolakan sesi (_ai_blocked).
	if _phase == Phase.AI_THINKING and not _menu_open and not _ai_blocked:
		_ai_think_timer -= delta
		if _ai_think_timer <= 0.0:
			_execute_ai_shot()
	if _charging and not _menu_open:
		_charge += _charge_dir * delta / 1.1
		if _charge >= 1.0:
			_charge = 1.0
			_charge_dir = -1.0
		elif _charge <= 0.0:
			_charge = 0.0
			_charge_dir = 1.0
	_refresh_hud()
	_update_aim_visuals()
	_update_camera(delta)


func _unhandled_input(event: InputEvent) -> void:
	# Esc selalu kembali ke menu utama (dari permainan maupun saat
	# menu sudah terbuka, Esc hanya membatalkan charge yang aktif).
	if event is InputEventKey:
		var k0 := event as InputEventKey
		if k0.pressed and not k0.echo and k0.keycode == KEY_ESCAPE:
			_open_menu()
			return
	if _menu_open:
		return
	if event is InputEventMouseMotion:
		var mp := _mouse_table_pos(event.position)
		if not mp.is_finite():
			return
		if _phase == Phase.BALL_IN_HAND and not (_mode_mp and _mp_waiting):
			# Hanya node pratinjau yang bergerak; posisi sim tidak
			# ditulis. Penempatan resmi terjadi saat klik: lokal
			# lewat _session.place_cue_ball(), multiplayer lewat
			# _mp_send_place() ke server. Saat penempatan MP sedang
			# menunggu jawaban server, pratinjau dibekukan.
			_cue_preview_pos = _clamp_free_pos(mp, 0)
			_show_cue_preview()
		elif _phase == Phase.AIMING and not _charging \
				and not _mp_input_blocked():
			var cue2 := _sim.get_ball(0)
			if cue2 != null:
				var d: Vector2 = mp - cue2.position
				if d.length() > 0.02:
					_aim_dir = d.normalized()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if _phase == Phase.BALL_IN_HAND and mb.pressed:
				var mp_click := _mouse_table_pos(mb.position)
				if not mp_click.is_finite():
					_message = "Penempatan bola putih ditolak: posisi mouse di luar meja."
					return
				var target_pos := _clamp_free_pos(mp_click, 0)
				_cue_preview_pos = target_pos
				_show_cue_preview()
				if _mode_mp:
					# Penempatan resmi adalah keputusan server;
					# klik hanya mengirim posisi ke server.
					_mp_send_place(target_pos)
					return
				if _session == null:
					_message = "Penempatan bola putih ditolak: sesi pertandingan belum tersedia."
					return
				var placed: Dictionary = _session.place_cue_ball(target_pos)
				if bool(placed.get("ok", false)):
					_phase = Phase.AIMING
					_message = "Bola di tangan ditempatkan. Bidik lalu tembak."
					_sync_nodes()
				else:
					# Tetap BALL_IN_HAND; tampilkan alasan resmi sesi.
					_message = "Penempatan bola putih ditolak: %s" % str(
						placed.get("error", "posisi tidak sah"))
			elif _phase == Phase.AIMING:
				if mb.pressed:
					_begin_charge()
				elif _charging:
					_release_charge()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		match k.keycode:
			KEY_Q:
				_adjust_strike_offset(Vector2(0.1, 0.0))
			KEY_E:
				_adjust_strike_offset(Vector2(-0.1, 0.0))
			KEY_R:
				_adjust_strike_offset(Vector2(0.0, 0.1))
			KEY_F:
				_adjust_strike_offset(Vector2(0.0, -0.1))
			KEY_C:
				_cam_mode = 1 - _cam_mode
			KEY_ENTER, KEY_KP_ENTER:
				if _phase == Phase.GAME_OVER:
					if _mode_mp:
						_message = "Multiplayer: pertandingan selesai di server. Kembali ke menu (Esc)."
					else:
						_setup_rack()


# Jalur charge/tembak bersama: dipakai klik mouse maupun tombol
# sentuh TEMBAK (button_down/button_up) agar perilakunya identik.
func _begin_charge() -> void:
	if _menu_open or _phase != Phase.AIMING:
		return
	if _mp_input_blocked():
		# Mode MP saat menunggu server/lawan: charge mati total,
		# sama seperti bidik keyboard/mouse yang diblokir guard fase.
		if _mp_animating:
			_message = "Menunggu animasi tembakan server selesai."
		elif not _mp_my_turn:
			_message = "Bukan giliranmu; menunggu lawan."
		else:
			_message = "Menunggu hasil dari server."
		return
	_charging = true
	_charge = 0.0
	_charge_dir = 1.0


func _release_charge() -> void:
	if _menu_open:
		_charging = false
		return
	if _charging and _phase == Phase.AIMING:
		_charging = false
		_shoot()


func _adjust_strike_offset(delta_offset: Vector2) -> void:
	if _menu_open or _phase != Phase.AIMING or _mp_input_blocked():
		return
	_strike_offset.x = clampf(_strike_offset.x + delta_offset.x, -0.75, 0.75)
	_strike_offset.y = clampf(_strike_offset.y + delta_offset.y, -0.75, 0.75)


func _shoot() -> void:
	var speed := lerpf(1.0, 8.0, _charge)
	_shoot_with(_aim_dir, speed, _strike_offset)


## Jalur tembakan bersama manusia dan AI: parameter eksplisit
## (direction/speed/strike_offset) diserahkan ke sesi lewat
## begin_shot(). Sesi yang memvalidasi dan memukul bola; bila
## ditolak, error resmi sesi tampil di HUD dan fase tidak masuk
## ROLLING. Bila diterima, fase ROLLING memajukan sesi lewat
## step_frame() sampai settled lalu complete_shot().
func _shoot_with(direction: Vector2, speed: float, offset: Vector2) -> bool:
	_charge = 0.0
	if _mode_mp:
		# Jalur MP terpisah total: TANPA begin_shot lokal (server
		# otoritatif yang memvalidasi dan mensimulasikan).
		return _mp_send_shot(direction, speed, offset)
	if _session == null:
		_message = "Tembakan ditolak: sesi pertandingan belum tersedia."
		return false
	var begun: Dictionary = _session.begin_shot({
		"direction": direction,
		"speed": speed,
		"strike_offset": offset,
	})
	if not bool(begun.get("ok", false)):
		_message = "Tembakan ditolak: %s" % str(
			begun.get("error", "parameter tembakan tidak sah"))
		return false
	_phase = Phase.ROLLING
	_message = "Bola meluncur..."
	return true


## True bila giliran saat ini milik AI: mode AI aktif, Pemain 2 yang
## bermain menurut rules, dan pertandingan belum selesai.
func _is_ai_turn() -> bool:
	return _mode_ai and not _mode_mp and _session != null \
		and _session.current_player_id() == 2 \
		and not _session.is_game_over()


func _ai_level_name() -> String:
	var idx := clampi(_ai_level - 1, 0, AI_LEVEL_NAMES.size() - 1)
	return AI_LEVEL_NAMES[idx]


## Masuk fase berpikir AI dengan jeda singkat agar transisi giliran
## terbaca pemain. Selama fase ini input bidik/charge/spin manusia
## terblokir oleh guard fase AIMING yang sudah ada.
func _begin_ai_turn() -> void:
	_phase = Phase.AI_THINKING
	_ai_blocked = false
	_ai_think_timer = AI_THINK_DELAY
	_charging = false
	_charge = 0.0
	_message = "AI berpikir..."


## Ambil instance ShotPlanner sesuai kontrak Phase 4:
## class_name ShotPlanner extends RefCounted;
## choose_shot(balls, legal_targets, level, shot_seed) -> Dictionary
## dengan kunci direction/speed/strike_offset/target_id/pocket/
## score/candidate_count/level_name. Script dimuat lewat path
## res://ai/shot_planner.gd agar scene tetap dapat dibuka saat
## berkas planner belum ada (dikerjakan paralel); bila tidak ada
## atau tidak memiliki choose_shot, kembalikan null dan pemanggil
## memakai tembakan cadangan sederhana.
func _get_shot_planner() -> RefCounted:
	if _shot_planner != null:
		return _shot_planner
	var path := "res://ai/shot_planner.gd"
	if not ResourceLoader.exists(path):
		return null
	var script_res: Resource = load(path)
	if script_res == null:
		return null
	var inst: Variant = script_res.call("new")
	if inst is RefCounted and (inst as RefCounted).has_method("choose_shot"):
		_shot_planner = inst as RefCounted
		return _shot_planner
	return null


## Eksekusi satu tembakan AI: snapshot bola dari sesi, legal_targets
## sesi, level dari OptionButton, dan seed _ai_shot_count yang
## kemudian dinaikkan. Bila ShotPlanner ada, tembakannya wajib lewat
## sesi (begin_shot di _shoot_with); tembakan cadangan defensif hanya
## dipakai bila planner tidak ada / hasilnya kosong.
func _execute_ai_shot() -> void:
	if not _is_ai_turn():
		if _phase == Phase.AI_THINKING:
			_phase = Phase.AIMING
			_ai_blocked = false
		return
	if _session == null:
		_phase = Phase.AI_THINKING
		_ai_blocked = true
		_message = "AI terhenti: sesi pertandingan belum tersedia."
		return
	# Ball-in-hand yang masih tertunda di sesi harus ditempatkan dulu
	# lewat place_cue_ball; begin_shot akan menolak tembakan selama
	# pending. Jalur normal menempatkannya di _finish_shot, cabang ini
	# hanya untuk masuk AI dari menu di tengah ball-in-hand.
	if _session.has_ball_in_hand_pending():
		if _place_cue_for_ai():
			_begin_ai_turn()
		else:
			_phase = Phase.AI_THINKING
			_ai_blocked = true
		return
	var snapshot := _session.snapshot_balls()
	var planner := _get_shot_planner()
	var direction := Vector2.RIGHT
	var speed := 3.0
	var offset := Vector2.ZERO
	var used_planner := false
	if planner != null:
		var shot_raw: Variant = planner.call("choose_shot", snapshot,
			_session.legal_targets(), _ai_level, _ai_shot_count, _session.config)
		var shot: Dictionary = shot_raw if shot_raw is Dictionary else {}
		_ai_shot_count += 1
		if not shot.is_empty():
			var dir_raw: Variant = shot.get("direction", Vector2.RIGHT)
			if dir_raw is Vector2 and (dir_raw as Vector2).length() > 0.000001:
				direction = (dir_raw as Vector2).normalized()
			var speed_raw: Variant = shot.get("speed", 3.0)
			if speed_raw is float or speed_raw is int:
				speed = float(speed_raw)
			if speed <= 0.0:
				speed = 3.0
			var off_raw: Variant = shot.get("strike_offset", Vector2.ZERO)
			if off_raw is Vector2:
				offset = off_raw as Vector2
			used_planner = true
	else:
		_ai_shot_count += 1
	if not used_planner:
		# Cadangan sederhana hanya bila planner belum tersedia /
		# hasil kosong: arahkan ke target legal terdekat dari cue.
		direction = _fallback_ai_direction()
		speed = 3.0
		offset = Vector2.ZERO
	_aim_dir = direction
	_strike_offset = offset
	if _shoot_with(direction, speed, offset):
		if used_planner:
			_message = "AI (%s) menembak..." % _ai_level_name()
		else:
			_message = "AI menembak (cadangan sederhana)..."
	else:
		# begin_shot menolak tembakan (pesan error sesi sudah terisi
		# _message oleh _shoot_with). Berhenti di AI_THINKING tanpa
		# mengulang percobaan agar error tetap terlihat, bukan loop
		# senyap lewat _begin_ai_turn().
		_phase = Phase.AI_THINKING
		_ai_blocked = true
		if _message == "":
			_message = "AI terhenti: tembakan ditolak sesi pertandingan."


## Arah cadangan ke bola target legal terdekat dari bola putih;
## Vector2.RIGHT bila tidak ada target legal.
func _fallback_ai_direction() -> Vector2:
	var cue := _sim.get_ball(0) if _sim != null else null
	if cue == null:
		return Vector2.RIGHT
	var best: BallState = null
	var best_dist := INF
	var targets: Array = _session.legal_targets() if _session != null else []
	for tid in targets:
		var tb := _sim.get_ball(int(tid))
		if tb == null or not tb.active:
			continue
		var d := tb.position.distance_to(cue.position)
		if d < best_dist:
			best_dist = d
			best = tb
	if best == null:
		return Vector2.RIGHT
	var dir := best.position - cue.position
	if dir.length() < 0.000001:
		return Vector2.RIGHT
	return dir.normalized()


## Penempatan bola putih otomatis untuk ball-in-hand AI: spot di
## garis dari target legal terdekat menjauh dari pocket terdekat
## target itu, sejauh ~0,35 m dari target (di belakang target
## terhadap pocket tujuannya), lalu di-clamp bebas dengan
## _clamp_free_pos. Penempatan resmi SELALU lewat
## _session.place_cue_ball(); bila kandidat pertama ditolak sesi,
## spot bebas lokal (_find_free_spot pembaca _sim) dicoba sekali lagi.
## Mengembalikan true bila sesi menerima salah satu kandidat. Bila
## tetap gagal, _message berisi error sesi dan pemanggil berhenti di
## AI_THINKING (tidak mengulang tanpa henti).
func _place_cue_for_ai() -> bool:
	if _session == null:
		_message = "AI tidak dapat menempatkan bola putih: sesi pertandingan belum tersedia."
		return false
	if not _session.has_ball_in_hand_pending():
		return true
	var cue := _sim.get_ball(0) if _sim != null else null
	if cue == null:
		_message = "AI tidak dapat menempatkan bola putih: bola cue tidak ada di sesi."
		return false
	var spot := Vector2(_config.table_width * 0.25, _config.table_height * 0.5)
	var target: BallState = null
	var best_dist := INF
	var targets: Array = _session.legal_targets()
	for tid in targets:
		var tb := _sim.get_ball(int(tid))
		if tb == null or not tb.active:
			continue
		var d := tb.position.distance_to(cue.position)
		if d < best_dist:
			best_dist = d
			target = tb
	if target != null:
		var pocket := _config.pocket_positions()[0]
		var pocket_dist := INF
		for p in _config.pocket_positions():
			var pd := target.position.distance_to(p)
			if pd < pocket_dist:
				pocket_dist = pd
				pocket = p
		var away := target.position - pocket
		if away.length() < 0.000001:
			away = Vector2.RIGHT
		spot = target.position + away.normalized() * 0.35
	var candidate := _clamp_free_pos(spot, 0)
	var placed: Dictionary = _session.place_cue_ball(candidate)
	if bool(placed.get("ok", false)):
		_sync_nodes()
		return true
	var last_error := str(placed.get("error", "posisi tidak sah"))
	var fallback_spot := _find_free_spot(0, [candidate])
	if fallback_spot != candidate:
		var placed_retry: Dictionary = _session.place_cue_ball(fallback_spot)
		if bool(placed_retry.get("ok", false)):
			_sync_nodes()
			return true
		last_error = str(placed_retry.get("error", last_error))
	_message = "AI tidak dapat menempatkan bola putih: %s" % last_error
	return false


## Penyelesaian tembakan: tipis, sepenuhnya lewat sesi.
## complete_shot() mengevaluasi rules di dalam sesi (termasuk respot
## bola 8 dan flag ball-in-hand internal), jadi gameplay tidak lagi
## membangun ringkasan event, tidak memanggil evaluate_shot, dan
## tidak menempatkan ulang bola apa pun sendiri.
func _finish_shot() -> void:
	if _session == null:
		return
	if _mode_mp:
		# Mode MP tidak pernah memakai complete_shot/evaluate lokal:
		# rules dan hasil akhir adalah milik server.
		return
	var done: Dictionary = _session.complete_shot()
	if not bool(done.get("ok", false)):
		# Belum settled (atau sesi menolak penyelesaian): abaikan
		# panggilan ini; fase tetap ROLLING dan _physics_process akan
		# memanggil step_frame/complete_shot lagi frame berikutnya.
		return
	var result: Dictionary = done.get("result", {})
	# Dibaca dari sesi sesuai kontrak; keputusan rules (termasuk
	# respot pada break) sudah diterapkan sesi di complete_shot.
	var _shot_was_break := bool(done.get("is_break", false))
	# Spin tidak diwariskan antar-tembakan/pemain (fairness hotseat).
	_strike_offset = Vector2.ZERO
	_message = str(result.get("message", ""))
	if bool(result.get("game_over", false)):
		_phase = Phase.GAME_OVER
	elif bool(result.get("ball_in_hand", false)) and _is_ai_turn():
		# Ball-in-hand untuk AI ditempatkan otomatis lewat sesi,
		# bukan fase BALL_IN_HAND manusia, lalu AI berpikir dan
		# menembak. Bila sesi menolak kedua kandidat, berhenti di
		# AI_THINKING terblokir dengan error yang terlihat.
		if _place_cue_for_ai():
			_begin_ai_turn()
		else:
			_phase = Phase.AI_THINKING
			_ai_blocked = true
	elif bool(result.get("ball_in_hand", false)):
		_phase = Phase.BALL_IN_HAND
	elif _is_ai_turn():
		_begin_ai_turn()
	else:
		_phase = Phase.AIMING
	_sync_nodes()
	if _phase == Phase.BALL_IN_HAND:
		# Setelah sync resmi sesi, node bola putih ditampilkan
		# sebagai pratinjau visual pada posisi awalnya tanpa
		# mengubah state sim sama sekali.
		_begin_cue_preview()


## Tampilkan node bola putih sebagai pratinjau ball-in-hand manusia:
## posisi sim saat ini bila cue aktif, selain itu spot kepala bebas
## (hasil pencarian lokal pembaca _sim) sebagai titik awal gerak
## mouse. Fungsi ini hanya menulis node visual, tidak pernah
## menulis state bola di sesi.
func _begin_cue_preview() -> void:
	var cue := _sim.get_ball(0) if _sim != null else null
	if cue != null and cue.active:
		_cue_preview_pos = cue.position
	else:
		_cue_preview_pos = _find_free_spot(0, [Vector2(
			_config.table_width * 0.25, _config.table_height * 0.5)])
	_show_cue_preview()


## Gerakkan node bola putih ke posisi pratinjau saat ini. Visual
## saja: jangan panggil _sync_nodes di sini karena sync akan
## menimpa node dengan state sim resmi (cue bisa inactive).
func _show_cue_preview() -> void:
	var node: MeshInstance3D = _nodes.get(0, null)
	if node == null:
		return
	node.visible = true
	node.position = _to_world(_cue_preview_pos)


## Cari posisi bebas: di dalam meja, di luar radius tangkap pocket,
## dan tidak tumpang tindih bola aktif lain. Memeriksa spot pilihan
## dulu, lalu grid seluruh meja.
func _find_free_spot(ignore_id: int, preferred: Array) -> Vector2:
	for spot in preferred:
		if _is_free_spot(spot, ignore_id):
			return spot
	var r := _config.ball_radius
	var step := 2.0 * r * 0.75
	var y := r + 0.001
	while y <= _config.table_height - r:
		var x := r + 0.001
		while x <= _config.table_width - r:
			if _is_free_spot(Vector2(x, y), ignore_id):
				return Vector2(x, y)
			x += step
		y += step
	# Jalan terakhir yang terdokumentasi (meja nyaris penuh): spot kepala.
	return Vector2(_config.table_width * 0.25, _config.table_height * 0.5)


func _is_free_spot(pos: Vector2, ignore_id: int) -> bool:
	var r := _config.ball_radius
	if pos.x < r or pos.x > _config.table_width - r \
			or pos.y < r or pos.y > _config.table_height - r:
		return false
	for pocket in _config.pocket_positions():
		if pos.distance_to(pocket) < _config.pocket_capture_radius + r * 0.5:
			return false
	for other in _sim.balls:
		if other.active and other.id != ignore_id \
				and other.position.distance_to(pos) < 2.0 * r:
			return false
	return true


func _setup_rack() -> void:
	if _session == null:
		_session = MatchSession.new(_config)
	# Sesi membangun simulasi + rules dari rack kanonik dan mereset
	# flag break/ball-in-hand internalnya.
	_session.reset_match()
	# Alias BACA ke simulasi milik sesi untuk sync/aim/kamera di
	# bawah. Penulisan state hanya lewat _session, tidak lewat _sim.
	_sim = _session.sim
	_phase = Phase.AIMING
	_charging = false
	_charge = 0.0
	# Seed AI direset per rack; mode (_mode_ai/_ai_level) TIDAK
	# diubah di sini — mode ditentukan tombol menu pemicu.
	_ai_shot_count = 0
	_ai_think_timer = 0.0
	_ai_blocked = false
	_mp_animating = false
	_mp_pending_action = ""
	_mp_pending_result = {}
	_strike_offset = Vector2.ZERO
	_aim_dir = Vector2.RIGHT
	_cue_preview_pos = Vector2.ZERO
	_message = "Break! Pemain 1 mulai. Bidik dengan mouse, tahan LMB untuk power."
	_sync_nodes()


func _sync_nodes() -> void:
	for id in range(0, 16):
		var node: MeshInstance3D = _nodes.get(id, null)
		var ball := _sim.get_ball(id) if _sim != null else null
		if node == null or ball == null:
			continue
		node.visible = ball.active
		node.position = _to_world(ball.position)


## Putar node bola mengikuti gerakan menggelinding (visual saja;
## arah pita stripe ikut berputar dengannya).
func _rotate_balls_visual(delta: float) -> void:
	var r := _config.ball_radius
	for ball in _sim.balls:
		if not ball.active:
			continue
		var node: MeshInstance3D = _nodes.get(ball.id, null)
		if node == null:
			continue
		var sp := ball.speed()
		if sp < 0.001:
			continue
		var vel_w := Vector3(ball.velocity.x, 0.0, -ball.velocity.y)
		var axis := Vector3.UP.cross(vel_w).normalized()
		node.rotate_object_local(axis, sp * delta / r)


func _to_world(p: Vector2) -> Vector3:
	return Vector3(
		p.x - _config.table_width * 0.5,
		_config.ball_radius,
		-(p.y - _config.table_height * 0.5)
	)


func _to_sim(w: Vector3) -> Vector2:
	return Vector2(w.x + _config.table_width * 0.5, _config.table_height * 0.5 - w.z)


func _mouse_table_pos(screen_pos: Vector2) -> Vector2:
	if _camera == null:
		return Vector2(INF, INF)
	var origin := _camera.project_ray_origin(screen_pos)
	var dir := _camera.project_ray_normal(screen_pos)
	if dir.y >= -0.0001:
		return Vector2(INF, INF)
	var t := -origin.y / dir.y
	return _to_sim(origin + dir * t)


func _clamp_free_pos(p: Vector2, ignore_id: int) -> Vector2:
	var r := _config.ball_radius
	var min_pocket := _config.pocket_capture_radius + r * 0.5
	var q := p
	for _try in 12:
		q = Vector2(
			clampf(q.x, r, _config.table_width - r),
			clampf(q.y, r, _config.table_height - r))
		var pushed := false
		# Hindari zona tangkap pocket (cue tidak boleh langsung scratch).
		for pocket in _config.pocket_positions():
			var dp := q - pocket
			if dp.length() < min_pocket:
				var dirp := dp.normalized() if dp.length() > 0.000001 \
					else (Vector2(_config.table_width * 0.5, _config.table_height * 0.5) - pocket).normalized()
				q = pocket + dirp * min_pocket
				pushed = true
		for other in _sim.balls:
			if not other.active or other.id == ignore_id:
				continue
			var delta := q - other.position
			var dist := delta.length()
			if dist < 2.0 * r:
				var dir := delta.normalized() if dist > 0.000001 else Vector2.RIGHT
				q = other.position + dir * (2.0 * r + 0.0005)
				pushed = true
		if not pushed:
			break
	return Vector2(
		clampf(q.x, r, _config.table_width - r),
		clampf(q.y, r, _config.table_height - r))


func _update_camera(delta: float) -> void:
	if _camera == null:
		return
	# Target kamera dihitung seperti sebelumnya, tetapi posisi dan
	# titik pandang didekati secara eksponensial tiap frame (halus,
	# tanpa snap) baik pada mode overview maupun mode cue.
	var target_pos := Vector3(0.0, 2.05, 2.3)
	var target_look := Vector3.ZERO
	if _cam_mode == 1 and _sim != null:
		var cue := _sim.get_ball(0)
		# Saat ball-in-hand manusia, bola cue di sim bisa inactive;
		# kamera mode cue mengikuti posisi pratinjau visualnya agar
		# penempatan tetap mudah dibaca.
		var cue_pos := cue.position if cue != null and cue.active else Vector2.INF
		if _phase == Phase.BALL_IN_HAND:
			cue_pos = _cue_preview_pos
		if cue_pos.is_finite():
			var cw := _to_world(cue_pos)
			var dirw := Vector3(_aim_dir.x, 0.0, -_aim_dir.y).normalized()
			target_pos = cw - dirw * 0.62 + Vector3(0.0, 0.36, 0.0)
			target_look = cw + dirw * 0.7
	var step := clampf(delta, 0.0, 0.05)
	if not _cam_ready or step <= 0.0:
		_camera.position = target_pos
		_cam_target_smooth = target_look
		_camera.look_at(_cam_target_smooth, Vector3.UP)
		_cam_ready = true
		return
	var w_pos := 1.0 - exp(-6.0 * step)
	var w_look := 1.0 - exp(-10.0 * step)
	_camera.position = _camera.position.lerp(target_pos, w_pos)
	_cam_target_smooth = _cam_target_smooth.lerp(target_look, w_look)
	if _camera.position.distance_squared_to(_cam_target_smooth) > 0.000001:
		_camera.look_at(_cam_target_smooth, Vector3.UP)


func _update_aim_visuals() -> void:
	var show := _phase == Phase.AIMING and _sim != null and not _menu_open \
		and not _mp_input_blocked()
	_aim_beam.visible = show
	_obj_beam.visible = false
	_ghost.visible = false
	_spin_marker.visible = show
	if not show:
		return
	var cue := _sim.get_ball(0)
	if cue == null or not cue.active:
		_aim_beam.visible = false
		_spin_marker.visible = false
		return
	var r := _config.ball_radius
	var origin := cue.position
	var dir := _aim_dir
	var best_t := INF
	var target: BallState = null
	for b in _sim.balls:
		if not b.active or b.id == 0:
			continue
		var rel := b.position - origin
		var tca := rel.dot(dir)
		if tca < 0.0:
			continue
		var d2 := rel.length_squared() - tca * tca
		var rad := 2.0 * r
		if d2 > rad * rad:
			continue
		var t := tca - sqrt(rad * rad - d2)
		if t > 0.0 and t < best_t:
			best_t = t
			target = b
	var t_wall := _ray_to_wall(origin, dir)
	var ghost_pos := origin + dir * minf(best_t, t_wall)
	_place_beam(_aim_beam, origin + dir * r, ghost_pos)
	if target != null and best_t <= t_wall:
		_ghost.visible = true
		_ghost.position = _to_world(ghost_pos)
		var odir := (target.position - ghost_pos).normalized()
		_place_beam(_obj_beam, target.position + odir * r, target.position + odir * 0.30)
		_obj_beam.visible = true
	# Penanda titik pukul spin pada bola putih.
	var cw := _to_world(origin)
	var dirw := Vector3(dir.x, 0.0, -dir.y).normalized()
	var sim_left := Vector2(-dir.y, dir.x)
	var leftw := Vector3(sim_left.x, 0.0, -sim_left.y)
	var off_dir := (leftw * _strike_offset.x
		+ Vector3(0.0, 0.30 + _strike_offset.y * 0.65, 0.0)
		- dirw * 0.9).normalized()
	_spin_marker.position = cw + off_dir * r * 0.92


func _ray_to_wall(origin: Vector2, dir: Vector2) -> float:
	var r := _config.ball_radius
	var best := INF
	if dir.x > 0.0001:
		best = minf(best, (_config.table_width - r - origin.x) / dir.x)
	elif dir.x < -0.0001:
		best = minf(best, (r - origin.x) / dir.x)
	if dir.y > 0.0001:
		best = minf(best, (_config.table_height - r - origin.y) / dir.y)
	elif dir.y < -0.0001:
		best = minf(best, (r - origin.y) / dir.y)
	return best


func _place_beam(node: MeshInstance3D, a_sim: Vector2, b_sim: Vector2) -> void:
	var a := _to_world(a_sim)
	var b := _to_world(b_sim)
	a.y = 0.006
	b.y = 0.006
	var d := b - a
	var len := d.length()
	if len < 0.001:
		node.visible = false
		return
	node.position = (a + b) * 0.5
	node.rotation.y = atan2(-d.z, d.x)
	node.scale = Vector3(len, 1.0, 1.0)


func _refresh_hud() -> void:
	if _hud == null:
		return
	# Power bar visual mengikuti _charge; chip giliran berganti warna
	# per pemain (biru untuk Pemain 1, oranye untuk Pemain 2).
	if _power_fill != null:
		_power_fill.offset_right = 2.0 + (POWER_BAR_WIDTH - 4.0) * _charge
		_power_fill.color = Color(0.25, 0.85, 0.30).lerp(Color(0.95, 0.25, 0.18), _charge)
	if _turn_chip != null and _turn_label != null and _session != null:
		var p := _session.current_player_id()
		# Di mode MP rules sesi lokal hanya mirror (selalu mulai
		# Pemain 1), jadi warna/label giliran diambil dari keadaan
		# MP yang dikelola dari event server.
		var chip_pid := p
		if _mode_mp and _mp_my_player in [1, 2]:
			chip_pid = _mp_my_player if _mp_my_turn else 3 - _mp_my_player
		_turn_chip.color = PLAYER1_COLOR if chip_pid == 1 else PLAYER2_COLOR
		if _phase == Phase.GAME_OVER:
			_turn_label.text = "Permainan Selesai"
		elif _mode_mp:
			if _mp_my_player == 0:
				_turn_label.text = "Menunggu slot..."
			elif _mp_animating or _mp_pending_action == "shot":
				_turn_label.text = "Menunggu server..."
			elif _phase == Phase.BALL_IN_HAND and _mp_my_turn:
				_turn_label.text = "Bola di tangan · Pemain %d" % _mp_my_player
			elif _mp_pending_action == "place":
				_turn_label.text = "Menunggu server..."
			elif _mp_my_turn and not _mp_waiting:
				_turn_label.text = "Giliranmu · Pemain %d" % _mp_my_player
			else:
				_turn_label.text = "Lawan · Pemain %d" % (3 - _mp_my_player)
		elif _mode_ai and p == 2:
			_turn_label.text = "AI · %s" % _ai_level_name()
		else:
			_turn_label.text = "Pemain %d" % p
	var lines: Array[String] = []
	if _mode_mp:
		if _mp_my_player != 0:
			lines.append("OpenCue - Multiplayer loopback | Kamu: Pemain %d"
				% _mp_my_player)
		else:
			lines.append("OpenCue - Multiplayer loopback | Menunggu slot...")
	elif _mode_ai:
		lines.append("OpenCue - Lawan AI level %s" % _ai_level_name())
	else:
		lines.append("OpenCue - Phase 3 (lokal 2 pemain)")
	var g1 := _session.group_of_player_id(1) if _session != null else ""
	var g2 := _session.group_of_player_id(2) if _session != null else ""
	var current_pid := _session.current_player_id() if _session != null else 1
	if _mode_mp:
		# Grup/giliran rules lokal tidak dipakai di MP (mirror tidak
		# pernah mengevaluasi rules); status diambil dari keadaan MP.
		var mp_status := "menunggu server/lawan"
		if _mp_my_turn and not _mp_waiting and not _mp_animating:
			mp_status = "giliranmu"
		elif _phase == Phase.BALL_IN_HAND:
			mp_status = "bola di tangan (giliranmu)"
		lines.append("Multiplayer server-authoritative | %s" % mp_status)
		# Indikator tanpa UI baru: bila join_token assignment
		# terisi (dari config lokal key "join_token"), HUD
		# menampilkannya agar penguji tahu hello memakai token
		# gabung itu, bukan token reconnect.
		if _mp_join_token != "" \
				or (_mp_client != null and _mp_client.join_token != ""):
			lines.append("token gabung assignment dipakai")
	elif _session != null and _session.groups_are_assigned():
		lines.append("Pemain 1: %s | Pemain 2: %s | Giliran: Pemain %d"
			% [g1, g2, current_pid])
	else:
		lines.append("Meja terbuka | Giliran: Pemain %d" % current_pid)
	if _message != "":
		lines.append(_message)
	match _phase:
		Phase.AIMING:
			lines.append("Power: %d%% | Spin samping=%+.1f atas/bawah=%+.1f"
				% [int(round(_charge * 100.0)), _strike_offset.x, _strike_offset.y])
			if _mode_mp and _mp_input_blocked():
				lines.append("Menunggu server/lawan... (bidik & tembak terkunci) | Esc menu")
			else:
				lines.append("Mouse: bidik | Tahan LMB/TEMBAK: power, lepas: tembak | Q/E/R/F spin | C kamera | Esc menu")
		Phase.ROLLING:
			lines.append("Bola bergulir...")
		Phase.BALL_IN_HAND:
			lines.append("Gerakkan mouse & klik untuk menempatkan bola putih.")
		Phase.AI_THINKING:
			lines.append("AI berpikir... (level %s)" % _ai_level_name())
		Phase.GAME_OVER:
			if _mode_mp:
				lines.append("Tekan Esc untuk kembali ke menu.")
			else:
				lines.append("Tekan Enter untuk tanding ulang.")
	_hud.text = "\n".join(lines)


func _make_button(text: String, font_size: int) -> Button:
	var b := Button.new()
	b.text = text
	# FOCUS_NONE: tombol tidak mengambil fokus keyboard sehingga
	# Enter/Space tidak memicu tombol secara tak sengaja saat bermain.
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", font_size)
	return b


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.layer = 1
	add_child(_hud_layer)

	_hud = Label.new()
	_hud.position = Vector2(12.0, 10.0)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_theme_font_size_override("font_size", 18)
	_hud.add_theme_color_override("font_color", Color(0.95, 0.97, 0.95))
	_hud.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	_hud.add_theme_constant_override("shadow_offset_x", 1)
	_hud.add_theme_constant_override("shadow_offset_y", 1)
	_hud_layer.add_child(_hud)

	# Chip indikator giliran di kanan atas; warnanya dibedakan per
	# pemain di _refresh_hud (biru Pemain 1, oranye Pemain 2).
	_turn_chip = ColorRect.new()
	_turn_chip.color = PLAYER1_COLOR
	_turn_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_chip.anchor_left = 1.0
	_turn_chip.anchor_right = 1.0
	_turn_chip.offset_left = -236.0
	_turn_chip.offset_right = -16.0
	_turn_chip.offset_top = 12.0
	_turn_chip.offset_bottom = 44.0
	_hud_layer.add_child(_turn_chip)
	_turn_label = Label.new()
	_turn_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_turn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_turn_label.add_theme_font_size_override("font_size", 18)
	_turn_label.add_theme_color_override("font_color", Color(0.98, 0.98, 0.98))
	_turn_label.text = "Pemain 1"
	_turn_chip.add_child(_turn_label)

	# Power bar di bawah tengah: ColorRect latar + isi yang lebarnya
	# mengikuti _charge (diperbarui di _refresh_hud). Tidak memakan
	# input mouse sehingga bidikan di area meja tidak terhalang.
	var power_label := Label.new()
	power_label.text = "Power"
	power_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	power_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	power_label.add_theme_font_size_override("font_size", 14)
	power_label.add_theme_color_override("font_color", Color(0.9, 0.93, 0.95))
	power_label.anchor_left = 0.5
	power_label.anchor_right = 0.5
	power_label.anchor_top = 1.0
	power_label.anchor_bottom = 1.0
	power_label.offset_left = -60.0
	power_label.offset_right = 60.0
	power_label.offset_top = -58.0
	power_label.offset_bottom = -36.0
	_hud_layer.add_child(power_label)

	var power_bg := ColorRect.new()
	power_bg.color = Color(0.08, 0.09, 0.12, 0.78)
	power_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	power_bg.anchor_left = 0.5
	power_bg.anchor_right = 0.5
	power_bg.anchor_top = 1.0
	power_bg.anchor_bottom = 1.0
	power_bg.offset_left = -POWER_BAR_WIDTH * 0.5
	power_bg.offset_right = POWER_BAR_WIDTH * 0.5
	power_bg.offset_top = -34.0
	power_bg.offset_bottom = -14.0
	_hud_layer.add_child(power_bg)

	_power_fill = ColorRect.new()
	_power_fill.color = Color(0.25, 0.85, 0.30)
	_power_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_fill.anchor_top = 0.0
	_power_fill.anchor_bottom = 1.0
	_power_fill.offset_left = 2.0
	_power_fill.offset_right = 2.0
	_power_fill.offset_top = 2.0
	_power_fill.offset_bottom = -2.0
	power_bg.add_child(_power_fill)

	# Kontrol sentuh dasar di tepi kanan bawah (di luar area meja di
	# tengah layar): TEMBAK memakai jalur charge yang sama dengan
	# mouse, tombol spin mengubah _strike_offset per ketukan.
	var shoot_btn := _make_button("TEMBAK", 22)
	shoot_btn.anchor_left = 1.0
	shoot_btn.anchor_right = 1.0
	shoot_btn.anchor_top = 1.0
	shoot_btn.anchor_bottom = 1.0
	shoot_btn.offset_left = -156.0
	shoot_btn.offset_right = -16.0
	shoot_btn.offset_top = -72.0
	shoot_btn.offset_bottom = -16.0
	shoot_btn.button_down.connect(_begin_charge)
	shoot_btn.button_up.connect(_release_charge)
	_hud_layer.add_child(shoot_btn)

	var spin_defs := [
		["Spin Atas +", Vector2(0.0, 0.1)],
		["Spin Bawah -", Vector2(0.0, -0.1)],
		["Spin Samping +", Vector2(0.1, 0.0)],
		["Spin Samping -", Vector2(-0.1, 0.0)],
	]
	for i in spin_defs.size():
		var btn := _make_button(str(spin_defs[i][0]), 15)
		btn.anchor_left = 1.0
		btn.anchor_right = 1.0
		btn.anchor_top = 1.0
		btn.anchor_bottom = 1.0
		btn.offset_left = -156.0
		btn.offset_right = -16.0
		btn.offset_top = -248.0 + float(i) * 44.0
		btn.offset_bottom = btn.offset_top + 36.0
		btn.pressed.connect(_adjust_strike_offset.bind(spin_defs[i][1] as Vector2))
		_hud_layer.add_child(btn)


func _build_menu() -> void:
	_menu_layer = CanvasLayer.new()
	_menu_layer.layer = 2
	add_child(_menu_layer)

	# Latar menu menutup layar dan menelan klik agar tidak ada
	# bidikan/tembakan yang bocor ke meja saat menu terbuka.
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.04, 0.10, 0.92)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_layer.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_layer.add_child(center)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 14)
	center.add_child(vbox)

	var title := Label.new()
	title.text = "OpenCue"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 72)
	title.add_theme_color_override("font_color", Color(0.90, 0.95, 1.0))
	vbox.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Billiard 8-ball lokal 2 pemain - Anomalyid By Ibra Ramdan"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 18)
	subtitle.add_theme_color_override("font_color", Color(0.75, 0.82, 0.95))
	vbox.add_child(subtitle)

	var start_btn := _make_button("Mulai Pertandingan", 22)
	start_btn.custom_minimum_size = Vector2(320.0, 52.0)
	start_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	start_btn.pressed.connect(_on_start_pressed)
	vbox.add_child(start_btn)

	# Mode lawan AI lokal: tombol "Lawan AI" + OptionButton kesulitan
	# (item persis Pemula..Master; default Normal = level 3).
	var ai_label := Label.new()
	ai_label.text = "Kesulitan AI:"
	ai_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ai_label.add_theme_font_size_override("font_size", 14)
	ai_label.add_theme_color_override("font_color", Color(0.75, 0.82, 0.95))
	vbox.add_child(ai_label)

	_ai_level_option = OptionButton.new()
	for level_name in AI_LEVEL_NAMES:
		_ai_level_option.add_item(level_name)
	_ai_level_option.selected = _ai_level - 1
	_ai_level_option.focus_mode = Control.FOCUS_NONE
	_ai_level_option.custom_minimum_size = Vector2(320.0, 52.0)
	_ai_level_option.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_ai_level_option.add_theme_font_size_override("font_size", 22)
	_ai_level_option.item_selected.connect(_on_ai_level_selected)
	vbox.add_child(_ai_level_option)

	var ai_btn := _make_button("Lawan AI", 22)
	ai_btn.custom_minimum_size = Vector2(320.0, 52.0)
	ai_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ai_btn.pressed.connect(_on_ai_pressed)
	vbox.add_child(ai_btn)

	# Mode multiplayer loopback: butuh proses server terpisah
	# (godot --headless --path game res://server/server_main.tscn).
	var mp_btn := _make_button("Multiplayer (Loopback)", 22)
	mp_btn.custom_minimum_size = Vector2(320.0, 52.0)
	mp_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	mp_btn.pressed.connect(_on_mp_pressed)
	vbox.add_child(mp_btn)

	var lab_btn := _make_button("Physics Laboratory", 22)
	lab_btn.custom_minimum_size = Vector2(320.0, 52.0)
	lab_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	lab_btn.pressed.connect(_on_lab_pressed)
	vbox.add_child(lab_btn)

	var about_btn := _make_button("Tentang", 22)
	about_btn.custom_minimum_size = Vector2(320.0, 52.0)
	about_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	about_btn.pressed.connect(_on_about_pressed)
	vbox.add_child(about_btn)

	_about_label = Label.new()
	_about_label.text = "OpenCue adalah game billiard open-source oleh ANOMALYID (Ibra Ramdan), dibangun dengan Godot dan simulasi fisika kustom. Mode saat ini: pertandingan lokal 2 pemain di perangkat yang sama. Bidik dengan mouse atau sentuh, tahan klik / tombol TEMBAK untuk power, lalu lepas untuk menembak."
	_about_label.custom_minimum_size = Vector2(460.0, 96.0)
	_about_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_about_label.add_theme_font_size_override("font_size", 16)
	_about_label.add_theme_color_override("font_color", Color(0.85, 0.90, 0.97))
	_about_label.visible = false
	vbox.add_child(_about_label)

	var hint := Label.new()
	hint.text = "Esc: kembali ke menu | C: ganti kamera | Tombol spin & TEMBAK di kanan bawah"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 14)
	hint.add_theme_color_override("font_color", Color(0.60, 0.68, 0.82))
	vbox.add_child(hint)

	_menu_open = true
	_menu_layer.visible = true
	if _hud_layer != null:
		_hud_layer.visible = false


func _open_menu() -> void:
	if _mode_mp:
		# Esc dari permainan MP: putuskan klien dan matikan mode MP
		# sebelum menu lama tampil (jalur hotseat/AI tetap seperti
		# semula sesudahnya).
		_teardown_mp()
	_menu_open = true
	_charging = false
	_charge = 0.0
	if _menu_layer != null:
		_menu_layer.visible = true
	if _hud_layer != null:
		_hud_layer.visible = false
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func _on_start_pressed() -> void:
	# "Mulai Pertandingan" = hotseat 2 pemain lokal.
	_mode_ai = false
	_menu_open = false
	_charging = false
	if _menu_layer != null:
		_menu_layer.visible = false
	if _hud_layer != null:
		_hud_layer.visible = true
	if _phase == Phase.GAME_OVER:
		_setup_rack()
	elif _phase == Phase.AI_THINKING:
		# Berpindah dari mode AI saat berpikir: batalkan AI (termasuk
		# keadaan terblokir oleh penolakan sesi).
		_phase = Phase.AIMING
		_ai_blocked = false
		_ai_think_timer = 0.0
		_message = "Mode 2 pemain lokal. Bidik lalu tembak."
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func _on_ai_level_selected(index: int) -> void:
	_ai_level = clampi(index + 1, 1, AI_LEVEL_NAMES.size())


## "Lawan AI" = Pemain 2 dikendalikan AI dengan level pilihan
## OptionButton. Dari GAME_OVER, rack direset seperti "Mulai";
## saat melanjutkan dari menu di tengah giliran AI, AI langsung
## masuk AI_THINKING.
func _on_ai_pressed() -> void:
	_mode_ai = true
	if _ai_level_option != null:
		_ai_level = clampi(_ai_level_option.selected + 1, 1,
			AI_LEVEL_NAMES.size())
	_menu_open = false
	_charging = false
	if _menu_layer != null:
		_menu_layer.visible = false
	if _hud_layer != null:
		_hud_layer.visible = true
	if _phase == Phase.GAME_OVER:
		_setup_rack()
	elif _phase == Phase.BALL_IN_HAND and _is_ai_turn():
		# Fase BALL_IN_HAND hanya fase preview manusia; penempatan
		# resmi AI tetap lewat sesi. Bila ditolak, berhenti di
		# AI_THINKING terblokir dengan pesan error sesi terlihat.
		if _place_cue_for_ai():
			_begin_ai_turn()
		else:
			_phase = Phase.AI_THINKING
			_ai_blocked = true
	elif _phase == Phase.AI_THINKING:
		# Melanjutkan dari menu sesudah AI terblokir: beri satu
		# percobaan baru lewat _begin_ai_turn (yang membersihkan
		# flag terblokir); kegagalan berikutnya akan memblokir lagi
		# dengan pesan baru, bukan loop senyap.
		_begin_ai_turn()
	elif _phase == Phase.AIMING and _is_ai_turn():
		_begin_ai_turn()
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func _on_lab_pressed() -> void:
	get_tree().change_scene_to_file("res://physics_lab/lab.tscn")


func _on_about_pressed() -> void:
	if _about_label != null:
		_about_label.visible = not _about_label.visible


## --- Mode multiplayer loopback (server otoritatif) ---
##
## Alur: tombol menu membuat MultiplayerClient sebagai anak,
## menghubungkan sinyalnya, lalu connect_to_server("127.0.0.1",
## 7000). Server menentukan slot, memulai pertandingan dengan
## snapshot, dan menjadi satu-satunya penentu hasil tembakan/
## penempatan. Di sini sesi lokal hanya dimuat ulang dari snapshot
## server (load_snapshot_data) untuk presentasi node/bidikan/HUD;
## complete_shot/evaluate TIDAK pernah dipanggil untuk MP.
## Giliran TIDAK dibaca dari rules sesi lokal (mirror selalu mulai
## Pemain 1): _mp_my_turn dikelola dari event match_started
## (Pemain 1/host mulai) dan result.next_player pada shot_resolved.

## True bila input bidik/charge/spin/tembak harus mati di mode MP:
## sedang animasi hasil server, menunggu jawaban server, atau
## memang bukan giliran saya. Selalu false di luar mode MP sehingga
## jalur tunggal/AI tidak berubah sama sekali.
func _mp_input_blocked() -> bool:
	if not _mode_mp:
		return false
	if _mp_animating or _mp_waiting:
		return true
	if _phase == Phase.AIMING and not _mp_my_turn:
		return true
	return false


## Muat token reconnect multiplayer yang tersimpan di
## ConfigFile lokal user://opencue_mp.cfg (section "multiplayer",
## key "token"). Mengembalikan "" bila berkas/kunci belum ada
## atau tidak terbaca; token kosong sah untuk koneksi pertama.
func _load_mp_token() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(MP_CONFIG_PATH) != OK:
		return ""
	return str(cfg.get_value("multiplayer", "token", ""))


## Muat token gabung assignment multiplayer dari ConfigFile lokal
## yang sama (section "multiplayer", key "join_token"), terpisah
## dari token reconnect di key "token". Sprint ini belum ada UI
## untuk mengisinya: penguji menulis key ini manual ke
## user://opencue_mp.cfg. Mengembalikan "" bila berkas/kunci
## belum ada atau tidak terbaca; kosong berarti client_hello
## memakai token reconnect seperti perilaku lama. Nilai kosong
## dari sini TIDAK PERNAH menimpa key "token".
func _load_mp_join_token() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(MP_CONFIG_PATH) != OK:
		return ""
	return str(cfg.get_value("multiplayer", "join_token", ""))


## Simpan token reconnect multiplayer ke ConfigFile lokal agar
## sesi berikutnya dapat mengirimnya lewat client_hello. Token
## kosong tidak disimpan (tidak menimpa token lama). Fungsi ini
## hanya menulis key "token"; key "join_token" dibiarkan utuh.
func _save_mp_token(token: String) -> void:
	if token == "":
		return
	var cfg := ConfigFile.new()
	if cfg.load(MP_CONFIG_PATH) != OK:
		cfg = ConfigFile.new()
	cfg.set_value("multiplayer", "token", token)
	if cfg.save(MP_CONFIG_PATH) != OK:
		_message = "Token reconnect multiplayer gagal disimpan di perangkat ini."


## Matikan mode MP: putuskan klien, bebaskan node klien, dan
## nolkan seluruh keadaan MP. Dipakai _open_menu (Esc) dan awal
## _on_mp_pressed (pembersihan sesi MP sebelumnya bila ada).
func _teardown_mp() -> void:
	_mode_mp = false
	_mp_my_player = 0
	_mp_my_turn = false
	_mp_waiting = false
	_mp_animating = false
	_mp_anim_t = 0.0
	_mp_anim_from.clear()
	_mp_anim_to.clear()
	_mp_pending_result = {}
	_mp_pending_action = ""
	_mp_server_error_seen = false
	_mp_last_replay_json = ""
	_mp_join_token = ""
	if _mp_client != null:
		_mp_client.disconnect_client()
		_mp_client.queue_free()
		_mp_client = null


## Tombol "Multiplayer (Loopback)" di menu utama.
func _on_mp_pressed() -> void:
	_teardown_mp()
	_mode_ai = false
	_mode_mp = true
	_mp_my_player = 0
	_mp_my_turn = false
	_mp_waiting = true
	_phase = Phase.AIMING
	_charging = false
	_charge = 0.0
	_mp_client = MultiplayerClient.new()
	add_child(_mp_client)
	# Token reconnect tersimpan dimuat sebelum connect agar
	# client_hello pertama pada koneksi ini sudah membawanya.
	_mp_client.reconnect_token = _load_mp_token()
	# Token gabung assignment (key "join_token", diisi manual oleh
	# penguji; belum ada UI) juga dimuat sebelum connect. Bila
	# terisi, client_hello mengirim token ini lebih dulu sehingga
	# slot ditentukan assignment server; bila kosong, perilaku
	# lama (token reconnect) tetap berlaku.
	_mp_join_token = _load_mp_join_token()
	_mp_client.join_token = _mp_join_token
	_mp_client.connected_to_server.connect(_on_mp_connected)
	_mp_client.disconnected_from_server.connect(_on_mp_disconnected)
	# slot_assigned, match_started, dan match_state adalah user
	# signal di MultiplayerClient (namanya sama dengan fungsi
	# penerima RPC, lihat header multiplayer_client.gd), jadi
	# dihubungkan dengan bentuk string, bukan properti .connect().
	_mp_client.connect("slot_assigned", _on_mp_slot_assigned)
	_mp_client.connect("match_started", _on_mp_match_started)
	_mp_client.connect("match_state", _on_mp_match_state)
	_mp_client.shot_resolved.connect(_on_mp_shot_resolved)
	_mp_client.place_resolved.connect(_on_mp_place_resolved)
	_mp_client.opponent_gone.connect(_on_mp_opponent_gone)
	_mp_client.server_error.connect(_on_mp_server_error)
	_menu_open = false
	if _menu_layer != null:
		_menu_layer.visible = false
	if _hud_layer != null:
		_hud_layer.visible = true
	_message = "Menghubungkan ke server loopback... jalankan server: godot --headless --path game res://server/server_main.tscn"
	var err := _mp_client.connect_to_server("127.0.0.1", 7000)
	if err != OK:
		_message = "Gagal menghubungkan ke server loopback (error %d). Jalankan server: godot --headless --path game res://server/server_main.tscn" % err
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func _on_mp_connected() -> void:
	if not _mode_mp:
		return
	_mp_server_error_seen = false
	_message = "Terhubung ke server loopback. Menunggu slot & lawan..."


func _on_mp_disconnected() -> void:
	if not _mode_mp:
		return
	_mp_animating = false
	_mp_pending_action = ""
	_mp_pending_result = {}
	_mp_my_turn = false
	_mp_waiting = true
	_sync_nodes()
	if not _mp_server_error_seen:
		_message = "Terputus dari server. Kembali ke menu (Esc)."
	_mp_server_error_seen = false


func _on_mp_slot_assigned(player: int) -> void:
	_mp_my_player = player
	if _mode_mp:
		_message = "Slot Pemain %d diterima. Menunggu pertandingan dimulai..." % player
		# Sinyal slot_assigned tetap satu argumen (player); token
		# reconnect dibaca dari klien dan disimpan lokal bila ada.
		# Token argumen RPC slot_assigned adalah token reconnect
		# lobby: ia TIDAK menimpa join_token assignment di klien
		# maupun key "join_token" di config.
		if _mp_client != null and _mp_client.reconnect_token != "":
			_save_mp_token(_mp_client.reconnect_token)


func _on_mp_match_started(snapshot: Array) -> void:
	if not _mode_mp:
		return
	if _session == null:
		_message = "Snapshot awal MP ditolak: sesi lokal belum tersedia."
		return
	# Mirror lokal hanya untuk presentasi: reset lalu muat snapshot
	# server. Rules sesi lokal sengaja tidak disentuh; giliran
	# diturunkan dari event ini (Pemain 1/host yang mulai), karena
	# current_player_id() sesi lokal sesudah reset selalu 1.
	_session.reset_match()
	_sim = _session.sim
	if not _session.load_snapshot_data(snapshot):
		_message = "Snapshot awal dari server tidak sah."
		_mp_waiting = true
		return
	_mp_server_error_seen = false
	_mp_my_turn = _mp_my_player == 1
	_mp_waiting = not _mp_my_turn
	_mp_animating = false
	_mp_pending_action = ""
	_mp_pending_result = {}
	_mp_last_replay_json = ""
	_charging = false
	_charge = 0.0
	_strike_offset = Vector2.ZERO
	_aim_dir = Vector2.RIGHT
	_phase = Phase.AIMING
	_sync_nodes()
	if _mp_my_turn:
		_message = "Pertandingan dimulai. Break adalah giliranmu."
	else:
		_message = "Pertandingan dimulai. Lawan (Pemain 1) break; kamu menunggu."


## Sinkronisasi ulang dari state v2 server (match_state, mis.
## sesudah reconnect berhasil): sesi lokal di-reset dulu agar
## sim/rules segar, lalu state server dimuat atomik lewat
## load_state_data(). Bila muat gagal, pemain tetap menunggu
## (tanpa crash). Bila berhasil, fase/giliran diturunkan dari
## STATE sesi yang dimuat: game_over -> GAME_OVER; bola di
## tangan untuk saya -> BALL_IN_HAND dengan pratinjau seperti
## alur biasa (klik mengirim place ke server); giliran saya ->
## AIMING; selain itu menunggu lawan.
func _on_mp_match_state(state: Dictionary) -> void:
	if not _mode_mp:
		return
	if _session == null:
		_message = "Sinkronisasi ulang dari server ditolak: sesi lokal belum tersedia."
		_mp_waiting = true
		return
	_session.reset_match()
	_sim = _session.sim
	var loaded := _session.load_state_data(state)
	if not loaded:
		_message = "Sinkronisasi ulang dari server ditolak: state tidak sah."
		_mp_waiting = true
		return
	_mp_server_error_seen = false
	_mp_animating = false
	_mp_pending_action = ""
	_mp_pending_result = {}
	_charging = false
	_charge = 0.0
	_strike_offset = Vector2.ZERO
	_sync_nodes()
	if _session.is_game_over():
		_phase = Phase.GAME_OVER
		_mp_my_turn = false
		_mp_waiting = false
	elif _session.has_ball_in_hand_pending() \
			and _session.current_player_id() == _mp_my_player:
		_phase = Phase.BALL_IN_HAND
		_mp_my_turn = true
		_mp_waiting = false
		_begin_cue_preview()
	elif _session.current_player_id() == _mp_my_player:
		_phase = Phase.AIMING
		_mp_my_turn = true
		_mp_waiting = false
	else:
		_phase = Phase.AIMING
		_mp_my_turn = false
		_mp_waiting = true
	_message = "Sinkronisasi ulang dari server (shot #%d)." \
		% int(state.get("shot_index", 0))


## Kirim tembakan MP ke server. Mengembalikan true bila tembakan
## terkirim dan sedang menunggu shot_result; false bila ditolak
## lokal (bukan giliran / masih menunggu / animasi) atau pengiriman
## gagal (pesan server_error dari klien memulihkan keadaan tunggu
## lewat _on_mp_server_error).
func _mp_send_shot(direction: Vector2, speed: float,
		offset: Vector2) -> bool:
	if _mp_animating:
		_message = "Menunggu animasi tembakan server selesai."
		return false
	if not _mp_my_turn or _mp_waiting:
		_message = "Tembakan ditolak: bukan giliranmu atau masih menunggu server."
		return false
	if _mp_client == null:
		_message = "Tembakan ditolak: klien multiplayer belum tersedia."
		return false
	_mp_pending_action = "shot"
	_mp_waiting = true
	_mp_client.send_shot(direction, speed, offset)
	if _mp_pending_action == "shot":
		_message = "Tembakan dikirim ke server; menunggu hasil..."
		return true
	return false


## Kirim penempatan bola cue ball-in-hand MP ke server. Posisi
## sudah di-clamp bebas secara lokal sebagai pratinjau, tetapi
## keputusan resmi tetap milik server (place_result).
func _mp_send_place(pos: Vector2) -> void:
	if _mp_client == null:
		_message = "Penempatan tidak dikirim: klien multiplayer belum tersedia."
		return
	if _mp_pending_action == "place":
		_message = "Menunggu penempatan bola putih dari server..."
		return
	_mp_pending_action = "place"
	_mp_waiting = true
	_mp_client.send_place(pos)
	if _mp_pending_action == "place":
		_message = "Mengirim penempatan bola putih ke server..."


## Ambil dictionary rules dari result server. Server mengirim
## JSON.stringify(hasil submit_shot()), yaitu amplop
## {"ok", "result": {rules...}, "shot_events", ...}, jadi kunci
## rules ada di result["result"] (kunci "rules" juga ditoleransi).
## Bila server suatu saat mengirim rules polos top-level, fallback
## adalah dictionary itu sendiri.
func _mp_rules_result(result: Dictionary) -> Dictionary:
	var inner: Variant = result.get("result", null)
	if inner is Dictionary:
		var inner_dict: Dictionary = inner
		return inner_dict
	var rules_inner: Variant = result.get("rules", null)
	if rules_inner is Dictionary:
		var rules_dict: Dictionary = rules_inner
		return rules_dict
	return result


## Simpan replay_json dari payload shot_result server bila
## berupa string non-kosong. Kunci ditoleransi di top-level
## amplop maupun di dalam result rules; kunci absen/rusak
## membiarkan replay terakhir apa adanya.
func _mp_capture_replay_json(result: Dictionary) -> void:
	var replay_raw: Variant = result.get("replay_json", null)
	if replay_raw is String and str(replay_raw) != "":
		_mp_last_replay_json = str(replay_raw)
		return
	var rules_res := _mp_rules_result(result)
	var nested_raw: Variant = rules_res.get("replay_json", null)
	if nested_raw is String and str(nested_raw) != "":
		_mp_last_replay_json = str(nested_raw)

## Tambahkan satu baris ke _message HUD (baris baru bila pesan
## sebelumnya sudah ada) tanpa menimpa pesan hasil tembakan.
func _mp_append_message(line: String) -> void:
	if _message == "":
		_message = line
		return
	_message += "\n" + line

## Tulis replay MP terakhir ke user://replays/last_match.json
## saat game_over MP. Kegagalan apa pun hanya menjadi satu
## baris pesan HUD; fungsi ini tidak pernah crash/abort alur.
func _mp_write_last_replay() -> void:
	if not _mode_mp:
		return
	if _mp_last_replay_json == "":
		_mp_append_message("Replay pertandingan tidak tersedia dari server; berkas replay tidak ditulis.")
		return
	var dir_err := DirAccess.make_dir_recursive_absolute("user://replays")
	if dir_err != OK:
		dir_err = DirAccess.make_dir_recursive_absolute(
			ProjectSettings.globalize_path("user://replays"))
	if dir_err != OK:
		_mp_append_message("Replay gagal disimpan: direktori user://replays tidak dapat dibuat (Error=%d)." % dir_err)
		return
	var file := FileAccess.open("user://replays/last_match.json", FileAccess.WRITE)
	if file == null:
		_mp_append_message("Replay gagal disimpan: berkas user://replays/last_match.json tidak dapat dibuka (Error=%d)." % FileAccess.get_open_error())
		return
	if not file.store_string(_mp_last_replay_json):
		_mp_append_message("Replay gagal disimpan ke user://replays/last_match.json.")
		file.close()
		return
	file.close()
	_mp_append_message("Replay tersimpan: user://replays/last_match.json")

func _on_mp_shot_resolved(snapshot: Array, result: Dictionary,
		shooter: int) -> void:
	if not _mode_mp or _session == null:
		return
	_mp_server_error_seen = false
	_mp_pending_action = ""
	_mp_capture_replay_json(result)
	# Titik awal animasi adalah posisi node SAAT INI, ditangkap
	# sebelum snapshot dimuat ke mirror (snapshot = posisi final).
	_mp_anim_from.clear()
	_mp_anim_to.clear()
	for ball_id in range(0, 16):
		var node: MeshInstance3D = _nodes.get(ball_id, null)
		if node != null:
			_mp_anim_from[ball_id] = node.position
	if not _session.load_snapshot_data(snapshot):
		_message = "Snapshot hasil tembakan dari server tidak sah; posisi tidak diubah."
		_mp_waiting = true
		return
	for entry_value in snapshot:
		if not (entry_value is Dictionary):
			continue
		var entry: Dictionary = entry_value
		var bid := int(entry.get("id", -1))
		var p_raw: Variant = entry.get("p", null)
		if bid < 0 or bid > 15 or not (p_raw is Array):
			continue
		var p_arr: Array = p_raw
		if p_arr.size() != 2:
			continue
		_mp_anim_to[bid] = _to_world(
			Vector2(float(p_arr[0]), float(p_arr[1])))
	_mp_anim_t = 0.0
	_mp_animating = true
	_mp_pending_result = result.duplicate()
	_mp_waiting = true
	_charging = false
	_charge = 0.0
	var rules_res := _mp_rules_result(result)
	var msg := str(rules_res.get("message", ""))
	_message = msg if msg != "" \
		else "Hasil tembakan dari server diterima (oleh Pemain %d)." % shooter
	# Debug satu baris bila payload server membawa tembakan
	# kanonik (canonical_shot, bersama config_version). Kunci
	# tambahan ini tidak dipakai untuk keputusan apa pun: handler
	# tetap jalan persis seperti sebelumnya bila kunci absen/rusak.
	var canon_raw: Variant = result.get("canonical_shot",
		rules_res.get("canonical_shot", null))
	if canon_raw is Dictionary:
		var canon: Dictionary = canon_raw
		var canon_speed: Variant = canon.get("speed", null)
		if canon_speed == null and canon.get("params") is Dictionary:
			canon_speed = (canon["params"] as Dictionary).get("speed", null)
		if canon_speed != null:
			_message += "\nTembakan server: speed=%s" % str(canon_speed)


## Satu langkah animasi menuju snapshot server, dipanggil dari
## _physics_process selama _mp_animating. Pada t selesai, node
## disinkronkan penuh dari mirror lalu fase/giliran diterapkan
## dari result server yang tertunda.
func _step_mp_shot_anim(delta: float) -> void:
	_mp_anim_t += delta
	var t := clampf(_mp_anim_t / MP_ANIM_DURATION, 0.0, 1.0)
	for ball_id in _mp_anim_from.keys():
		var node: MeshInstance3D = _nodes.get(ball_id, null)
		if node == null or not _mp_anim_to.has(ball_id):
			continue
		var from_pos: Vector3 = _mp_anim_from[ball_id]
		var to_pos: Vector3 = _mp_anim_to[ball_id]
		node.position = from_pos.lerp(to_pos, t)
	if t >= 1.0:
		_mp_animating = false
		_sync_nodes()
		_mp_apply_shot_result(_mp_pending_result)
		_mp_pending_result = {}


## Terapkan fase/giliran dari result server sesudah animasi.
## TIDAK memanggil complete_shot/evaluate lokal: result ini sudah
## keputusan rules server yang otoritatif.
func _mp_apply_shot_result(result: Dictionary) -> void:
	# result adalah amplop submit_shot() server; kunci yang dibaca
	# di bawah (next_player/game_over/ball_in_hand/message) adalah
	# kunci rules di dalamnya.
	_mp_capture_replay_json(result)
	result = _mp_rules_result(result)
	_strike_offset = Vector2.ZERO
	if not result.is_empty():
		var msg := str(result.get("message", ""))
		if msg != "":
			_message = msg
	var next_player := int(result.get("next_player", 0))
	_mp_my_turn = _mp_my_player != 0 and next_player == _mp_my_player
	if bool(result.get("game_over", false)):
		_phase = Phase.GAME_OVER
		_mp_waiting = false
		_mp_my_turn = false
		_sync_nodes()
		_mp_write_last_replay()
	elif bool(result.get("ball_in_hand", false)) and _mp_my_turn:
		_phase = Phase.BALL_IN_HAND
		_mp_waiting = false
		_sync_nodes()
		_begin_cue_preview()
	else:
		_phase = Phase.AIMING
		_mp_waiting = not _mp_my_turn
		_sync_nodes()


func _on_mp_place_resolved(ok: bool, error: String,
		snapshot: Array) -> void:
	if not _mode_mp:
		return
	# place_result di-broadcast server ke KEDUA klien, dan protokol
	# tidak membawa nomor pemain. Hanya klien yang sedang mengirim
	# penempatan (_mp_pending_action == "place") yang berubah fase;
	# klien lawan hanya memuat snapshot mirror diam-diam.
	var was_my_place := _mp_pending_action == "place"
	if was_my_place:
		_mp_pending_action = ""
		_mp_waiting = false
	if not ok:
		if was_my_place:
			_message = "Penempatan bola putih ditolak server: %s" % error
		return
	var loaded := _session != null and not snapshot.is_empty() \
		and _session.load_snapshot_data(snapshot)
	if was_my_place and not loaded:
		_message = "Snapshot penempatan dari server tidak sah; tetap bola di tangan."
		return
	if loaded and not _mp_animating:
		_sync_nodes()
	if was_my_place:
		_phase = Phase.AIMING
		_mp_my_turn = true
		_message = "Bola di tangan ditempatkan server. Bidik lalu tembak."
		_sync_nodes()


func _on_mp_opponent_gone() -> void:
	if not _mode_mp:
		return
	_mp_animating = false
	_mp_pending_action = ""
	_mp_pending_result = {}
	_mp_my_turn = false
	_mp_waiting = true
	_phase = Phase.AIMING
	_sync_nodes()
	_message = "Lawan terputus. Kembali ke menu (Esc)."


## Error dari server (error_notice, parse JSON gagal, belum
## terhubung, lobby penuh, dst). Bila ada aksi yang sedang menunggu
## jawaban server, keadaan tunggu dipulihkan agar pemain bisa
## mencoba lagi; pesan error selalu tampil di HUD.
func _on_mp_server_error(message: String) -> void:
	if not _mode_mp:
		return
	_message = message
	_mp_server_error_seen = true
	if _mp_pending_action == "shot":
		_mp_pending_action = ""
		_mp_waiting = false
		_mp_my_turn = _mp_my_player != 0
		_phase = Phase.AIMING
	elif _mp_pending_action == "place":
		_mp_pending_action = ""
		_mp_waiting = false
		# Fase tetap BALL_IN_HAND: pemain mencoba klik lain.


func _build_environment() -> void:
	var w := _config.table_width
	var h := _config.table_height
	var cloth_mat := _material(Color(0.05, 0.38, 0.22), 0.95)
	var surface := MeshInstance3D.new()
	var surface_mesh := BoxMesh.new()
	surface_mesh.size = Vector3(w + 0.30, 0.04, h + 0.30)
	surface.mesh = surface_mesh
	surface.position = Vector3(0.0, -0.0205, 0.0)
	surface.material_override = cloth_mat
	add_child(surface)

	# Tema meja Phase 3: slab kayu di bawah kain (tepi kayu terlihat
	# mengelilingi permukaan), lantai navy sederhana, dan empat kaki
	# meja. Background navy berasal dari WorldEnvironment di game.tscn.
	var wood_mat := _material(Color(0.36, 0.22, 0.11), 0.7)
	var slab := MeshInstance3D.new()
	var slab_mesh := BoxMesh.new()
	slab_mesh.size = Vector3(w + 0.58, 0.05, h + 0.58)
	slab.mesh = slab_mesh
	slab.position = Vector3(0.0, -0.065, 0.0)
	slab.material_override = wood_mat
	add_child(slab)

	var floor_node := MeshInstance3D.new()
	var floor_mesh := BoxMesh.new()
	floor_mesh.size = Vector3(16.0, 0.02, 12.0)
	floor_node.mesh = floor_mesh
	floor_node.position = Vector3(0.0, -0.60, 0.0)
	floor_node.material_override = _material(Color(0.03, 0.04, 0.09), 1.0)
	add_child(floor_node)

	var leg_mat := _material(Color(0.25, 0.15, 0.08), 0.75)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var leg := MeshInstance3D.new()
			var leg_mesh := BoxMesh.new()
			leg_mesh.size = Vector3(0.09, 0.50, 0.09)
			leg.mesh = leg_mesh
			leg.position = Vector3(sx * (w * 0.5 - 0.20), -0.34, sz * (h * 0.5 - 0.20))
			leg.material_override = leg_mat
			add_child(leg)

	# Cushion memakai material coklat kayu, konsisten dengan slab.
	var cushion_mat := _material(Color(0.42, 0.26, 0.13), 0.65)
	for seg in _config.cushion_segments():
		var a: Vector2 = seg["a"]
		var b: Vector2 = seg["b"]
		var aw := _to_world(a)
		var bw := _to_world(b)
		var mid := (aw + bw) * 0.5
		var seg_len := Vector2(aw.x, aw.z).distance_to(Vector2(bw.x, bw.z))
		var box := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(seg_len + 0.02, 0.045, 0.055)
		box.mesh = bm
		box.position = Vector3(mid.x, 0.0225, mid.z)
		box.rotation.y = atan2(-(bw.z - aw.z), bw.x - aw.x)
		box.material_override = cushion_mat
		add_child(box)

	var pocket_mat := _material(Color(0.02, 0.02, 0.02), 1.0)
	var rim_mat := _material(Color(0.05, 0.05, 0.06), 0.45)
	rim_mat.metallic = 0.55
	for p in _config.pocket_positions():
		var pocket := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = _config.pocket_capture_radius * 0.85
		cyl.bottom_radius = cyl.top_radius
		cyl.height = 0.02
		pocket.mesh = cyl
		var wp := _to_world(p)
		pocket.position = Vector3(wp.x, 0.001, wp.z)
		pocket.material_override = pocket_mat
		add_child(pocket)
		# Rim pocket: torus gelap mengelilingi mulut lubang.
		var rim := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = _config.pocket_capture_radius * 0.60
		torus.outer_radius = _config.pocket_capture_radius * 1.02
		torus.rings = 32
		torus.ring_segments = 12
		rim.mesh = torus
		rim.position = Vector3(wp.x, 0.010, wp.z)
		rim.material_override = rim_mat
		add_child(rim)

	_camera = Camera3D.new()
	_camera.position = Vector3(0.0, 2.05, 2.3)
	add_child(_camera)
	_camera.look_at(Vector3.ZERO, Vector3.UP)
	_camera.current = true
	_camera.fov = 50.0

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -30.0, 0.0)
	light.light_energy = 1.2
	add_child(light)


func _build_balls() -> void:
	var r := _config.ball_radius
	for id in range(0, 16):
		var node := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = r
		sphere.height = r * 2.0
		sphere.radial_segments = 24
		sphere.rings = 12
		node.mesh = sphere
		node.material_override = _material(_ball_color(id), 0.35)
		add_child(node)
		_nodes[id] = node
		# Bola stripe (9-15): pita torus berwarna mengelilingi bola
		# putih. Bola solid tetap polos tanpa pita. Anak node ikut
		# node bola, jadi ikut berpindah dan ikut hilang saat masuk
		# pocket bersama bola induknya.
		if id > 8:
			var band := MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = r * 0.62
			torus.outer_radius = r * 1.04
			torus.rings = 32
			torus.ring_segments = 12
			band.mesh = torus
			band.material_override = _material(_solid_color(id), 0.35)
			node.add_child(band)


func _solid_color(id: int) -> Color:
	if id == 0:
		return Color(0.95, 0.95, 0.92)
	if id == 8:
		return Color(0.05, 0.05, 0.05)
	return SOLID_COLORS[(id - 1) % 7] if id <= 7 else SOLID_COLORS[(id - 9) % 7]


func _ball_color(id: int) -> Color:
	# Bola stripe digambar putih dengan pita torus berwarna solid;
	# bola lain memakai warna solid penuh.
	if id > 8:
		return Color(0.95, 0.95, 0.92)
	return _solid_color(id)


func _build_helpers() -> void:
	_aim_beam = _make_beam(Color(1.0, 1.0, 1.0, 0.9))
	_obj_beam = _make_beam(Color(1.0, 0.85, 0.3, 0.9))
	add_child(_aim_beam)
	add_child(_obj_beam)

	_ghost = MeshInstance3D.new()
	var gs := SphereMesh.new()
	gs.radius = _config.ball_radius
	gs.height = _config.ball_radius * 2.0
	_ghost.mesh = gs
	_ghost.material_override = _material(Color(1.0, 1.0, 1.0, 0.32), 0.2)
	add_child(_ghost)

	_spin_marker = MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = _config.ball_radius * 0.2
	ss.height = _config.ball_radius * 0.4
	_spin_marker.mesh = ss
	_spin_marker.material_override = _material(Color(1.0, 0.2, 0.15), 0.4)
	add_child(_spin_marker)


func _make_beam(color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.0, 0.004, 0.012)
	node.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	if color.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m
