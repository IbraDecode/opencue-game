extends Node3D
## OpenCue — prototype permainan Phase 2 (lokal, 2 pemain hotseat).
##
## Bermain: gerakan mouse untuk membidik, tahan klik kiri untuk power
## lalu lepas untuk menembak. Q/E spin samping, R/F atas/bawah,
## C ganti kamera, Enter tanding ulang setelah selesai.
## Seluruh gerak berasal dari BilliardsSimulation; seluruh keputusan
## aturan berasal dari EightBallRules (ringkasan tembakan dibangun
## dari event simulasi). Bukan multiplayer (Phase 5) dan bukan
## tampilan final (Phase 3): penempatan ball-in-hand dan HUD masih
## prototype kasar yang disengaja.

enum Phase { AIMING, ROLLING, BALL_IN_HAND, GAME_OVER }

var _config: PhysicsConfig
var _sim: BilliardsSimulation
var _rules: EightBallRules
var _nodes: Dictionary = {}
var _phase: int = Phase.AIMING
var _charging: bool = false
var _charge: float = 0.0
var _charge_dir: float = 1.0
var _aim_dir: Vector2 = Vector2.RIGHT
var _strike_offset: Vector2 = Vector2.ZERO
var _shot_start_event: int = 0
var _is_break: bool = true
var _cam_mode: int = 0
var _camera: Camera3D
var _hud: Label
var _message: String = ""
var _aim_beam: MeshInstance3D
var _obj_beam: MeshInstance3D
var _ghost: MeshInstance3D
var _spin_marker: MeshInstance3D

const RACK: Array = [
	[1], [10, 2], [3, 8, 14], [9, 4, 15, 5], [6, 13, 7, 12, 11],
]
const SOLID_COLORS: Array[Color] = [
	Color(0.95, 0.80, 0.15), Color(0.15, 0.30, 0.85), Color(0.85, 0.15, 0.15),
	Color(0.55, 0.20, 0.70), Color(0.90, 0.45, 0.10), Color(0.12, 0.60, 0.25),
	Color(0.45, 0.12, 0.12),
]


func _ready() -> void:
	_config = PhysicsConfig.new()
	_rules = EightBallRules.new()
	_build_environment()
	_build_balls()
	_build_helpers()
	_setup_rack()


func _physics_process(delta: float) -> void:
	if _phase == Phase.ROLLING and _sim != null:
		_sim.advance(minf(delta, 0.05))
		_sync_nodes()
		if _sim.all_settled():
			_finish_shot()
	if _charging:
		_charge += _charge_dir * delta / 1.1
		if _charge >= 1.0:
			_charge = 1.0
			_charge_dir = -1.0
		elif _charge <= 0.0:
			_charge = 0.0
			_charge_dir = 1.0
	_refresh_hud()
	_update_aim_visuals()
	_update_camera()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mp := _mouse_table_pos(event.position)
		if not mp.is_finite():
			return
		if _phase == Phase.BALL_IN_HAND:
			var cue := _sim.get_ball(0)
			if cue != null:
				cue.position = _clamp_free_pos(mp, 0)
				_sync_nodes()
		elif _phase == Phase.AIMING and not _charging:
			var cue2 := _sim.get_ball(0)
			if cue2 != null:
				var d: Vector2 = mp - cue2.position
				if d.length() > 0.02:
					_aim_dir = d.normalized()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if _phase == Phase.BALL_IN_HAND and mb.pressed:
				_phase = Phase.AIMING
				_message = "Bola di tangan ditempatkan. Bidik lalu tembak."
			elif _phase == Phase.AIMING:
				if mb.pressed:
					_charging = true
					_charge = 0.0
					_charge_dir = 1.0
				elif _charging:
					_charging = false
					_shoot()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		match k.keycode:
			KEY_Q:
				_strike_offset.x = clampf(_strike_offset.x + 0.1, -0.75, 0.75)
			KEY_E:
				_strike_offset.x = clampf(_strike_offset.x - 0.1, -0.75, 0.75)
			KEY_R:
				_strike_offset.y = clampf(_strike_offset.y + 0.1, -0.75, 0.75)
			KEY_F:
				_strike_offset.y = clampf(_strike_offset.y - 0.1, -0.75, 0.75)
			KEY_C:
				_cam_mode = 1 - _cam_mode
			KEY_ENTER, KEY_KP_ENTER:
				if _phase == Phase.GAME_OVER:
					_setup_rack()


func _shoot() -> void:
	var speed := lerpf(1.0, 8.0, _charge)
	if _sim.cue_strike(0, _aim_dir, speed, _strike_offset):
		_shot_start_event = _sim.events.size()
		_phase = Phase.ROLLING
		_message = "Bola meluncur..."
	_charge = 0.0


func _finish_shot() -> void:
	var pocketed_ids: Array = []
	var cue_pocketed := false
	var first_hit := 0
	var first_hit_seen := false
	var rail_after := false
	for idx in range(_shot_start_event, _sim.events.size()):
		var e: Dictionary = _sim.events[idx]
		var t := str(e.get("type", ""))
		if t == "pocket":
			var bid := int(e.get("ball_id", -1))
			if bid == 0:
				cue_pocketed = true
			elif bid > 0:
				pocketed_ids.append(bid)
		elif t == "collision":
			var a := int(e.get("a", -1))
			var b := int(e.get("b", -1))
			if not first_hit_seen and (a == 0 or b == 0):
				first_hit = b if a == 0 else a
				first_hit_seen = true
		elif t == "cushion" or t == "jaw":
			if first_hit_seen:
				rail_after = true
	var summary := {
		"pocketed_ids": pocketed_ids,
		"cue_pocketed": cue_pocketed,
		"first_hit_id": first_hit,
		"rail_after_contact": rail_after,
		"is_break": _is_break,
	}
	var result: Dictionary = _rules.evaluate_shot(summary)
	_is_break = false
	_message = str(result.get("message", ""))
	if bool(result.get("respot_eight", false)):
		_respot_eight()
	if bool(result.get("game_over", false)):
		_phase = Phase.GAME_OVER
	elif bool(result.get("ball_in_hand", false)):
		_phase = Phase.BALL_IN_HAND
		_activate_cue_placement()
	else:
		_phase = Phase.AIMING
	_sync_nodes()


func _respot_eight() -> void:
	var b := _sim.get_ball(8)
	if b == null:
		return
	var cy := _config.table_height * 0.5
	for spot in [Vector2(_config.table_width * 0.75, cy),
			Vector2(_config.table_width * 0.25, cy), Vector2(_config.table_width * 0.5, cy)]:
		var free := true
		for other in _sim.balls:
			if other.active and other.id != 8 and other.position.distance_to(spot) < 2.0 * _config.ball_radius:
				free = false
				break
		if free:
			b.position = spot
			break
	b.active = true
	b.pocketed = false
	b.velocity = Vector2.ZERO
	b.spin = Vector3.ZERO


func _activate_cue_placement() -> void:
	var cue := _sim.get_ball(0)
	if cue == null:
		return
	cue.active = true
	cue.pocketed = false
	cue.velocity = Vector2.ZERO
	cue.spin = Vector3.ZERO
	cue.position = Vector2(_config.table_width * 0.25, _config.table_height * 0.5)
	_sync_nodes()


func _setup_rack() -> void:
	_sim = BilliardsSimulation.new(_config)
	_rules.reset()
	_is_break = true
	_phase = Phase.AIMING
	_charging = false
	_charge = 0.0
	_strike_offset = Vector2.ZERO
	_aim_dir = Vector2.RIGHT
	var cy := _config.table_height * 0.5
	var r := _config.ball_radius
	_sim.add_ball(0, Vector2(_config.table_width * 0.25, cy))
	var d := 2.0 * r + 0.0015
	var apex_x := _config.table_width * 0.75
	for row in RACK.size():
		var ids: Array = RACK[row]
		for k in ids.size():
			var px := apex_x + float(row) * d * 0.8660254
			var py := cy + (float(k) - float(row) * 0.5) * d
			_sim.add_ball(int(ids[k]), Vector2(px, py))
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
	var q := Vector2(
		clampf(p.x, r, _config.table_width - r),
		clampf(p.y, r, _config.table_height - r))
	for _try in 8:
		var pushed := false
		for other in _sim.balls:
			if not other.active or other.id == ignore_id:
				continue
			var delta := q - other.position
			var dist := delta.length()
			if dist < 2.0 * r and dist > 0.000001:
				q = other.position + delta.normalized() * (2.0 * r + 0.0005)
				pushed = true
		if not pushed:
			break
	return q


func _update_camera() -> void:
	if _camera == null:
		return
	if _cam_mode == 0 or _sim == null:
		_camera.position = Vector3(0.0, 2.05, 2.3)
		_camera.look_at(Vector3.ZERO, Vector3.UP)
	else:
		var cue := _sim.get_ball(0)
		if cue == null or not cue.active:
			_camera.position = Vector3(0.0, 2.05, 2.3)
			_camera.look_at(Vector3.ZERO, Vector3.UP)
			return
		var cw := _to_world(cue.position)
		var dirw := Vector3(_aim_dir.x, 0.0, -_aim_dir.y).normalized()
		_camera.position = cw - dirw * 0.62 + Vector3(0.0, 0.36, 0.0)
		_camera.look_at(cw + dirw * 0.7, Vector3.UP)


func _update_aim_visuals() -> void:
	var show := _phase == Phase.AIMING and _sim != null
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
	var lines: Array[String] = []
	lines.append("OpenCue - Phase 2 (lokal 2 pemain)")
	var g1 := _rules.group_of(1)
	var g2 := _rules.group_of(2)
	if _rules.groups_assigned:
		lines.append("Pemain 1: %s | Pemain 2: %s | Giliran: Pemain %d"
			% [g1, g2, _rules.current_player])
	else:
		lines.append("Meja terbuka | Giliran: Pemain %d" % _rules.current_player)
	if _message != "":
		lines.append(_message)
	match _phase:
		Phase.AIMING:
			lines.append("Power: %d%% | Spin samping=%+.1f atas/bawah=%+.1f"
				% [int(round(_charge * 100.0)), _strike_offset.x, _strike_offset.y])
			lines.append("Mouse: bidik | Tahan LMB: power, lepas: tembak | Q/E spin | R/F atas-bawah | C kamera")
		Phase.ROLLING:
			lines.append("Bola bergulir...")
		Phase.BALL_IN_HAND:
			lines.append("Gerakkan mouse & klik untuk menempatkan bola putih.")
		Phase.GAME_OVER:
			lines.append("Tekan Enter untuk tanding ulang.")
	_hud.text = "\n".join(lines)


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

	var cushion_mat := _material(Color(0.04, 0.26, 0.15), 0.9)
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

	var canvas := CanvasLayer.new()
	add_child(canvas)
	_hud = Label.new()
	_hud.position = Vector2(12.0, 10.0)
	_hud.add_theme_font_size_override("font_size", 18)
	_hud.add_theme_color_override("font_color", Color(0.95, 0.97, 0.95))
	_hud.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	_hud.add_theme_constant_override("shadow_offset_x", 1)
	_hud.add_theme_constant_override("shadow_offset_y", 1)
	canvas.add_child(_hud)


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


func _ball_color(id: int) -> Color:
	if id == 0:
		return Color(0.95, 0.95, 0.92)
	if id == 8:
		return Color(0.05, 0.05, 0.05)
	var base: Color = SOLID_COLORS[(id - 1) % 7] if id <= 7 else SOLID_COLORS[(id - 9) % 7]
	if id > 8:
		return base.lerp(Color(0.95, 0.95, 0.92), 0.62)
	return base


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
