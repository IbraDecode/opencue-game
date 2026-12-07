class_name BilliardsSimulation
extends RefCounted
## Simulasi billiard deterministik OpenCue (Phase 1 prototype).
##
## Model (detail & batasan di docs/04-PHYSICS-ENGINE.md):
##  - Kain: sliding friction (mu_s) saat slip titik kontak > 0, lalu
##    transisi ke rolling dengan rolling resistance (mu_r). Rumus
##    transisi skid->roll menghasilkan v_akhir = 5/7 v + 2/7 R*omega
##    (sama dengan literatur Dr. Dave TP B.5/B.6).
##  - Spin vertikal (sidespin) meluruh menuju nol pada laju spin_decay
##    dan hanya berpengaruh pada pantulan cushion (model Phase 1).
##  - Tabrakan antarbola: impuls normal dengan restitusi e_b, ditambah
##    throw gesekan tangensial model TP A.14 Dr. Dave: impuls tangensial
##    per massa j = min(mu_b * Jn/m, |slip_t|/7), slip_t termasuk efek
##    sidespin permukaan bola; besaran ini juga mentransfer spin
##    vertikal antarbola (delta_omega_z = -sign(slip_t) * j * 2.5/R,
##    konsisten dengan TP B.5: 5*mu_b*(1+e)*v/(4R) pada hitungan langsung).
##  - Cushion & rahang pocket: segmen garis (rail terpotong di mulut
##    pocket + segmen rahang bersudut muka Diamond). Pantulan memakai
##    restitusi normal e_c, gesekan tangensial Coulomb berbatas grip,
##    spin horizontal menjadi stun (0), sidespin dikalikan retensi.
##  - Pocket: tangkap bola bila pusatnya masuk radius tangkap lubang
##    setelah resolusi segmen (rahang dapat memantulkan bola keluar).
## Semua langkah memakai substep tetap dari PhysicsConfig sehingga
## hasil identik untuk input identik (deterministik, anti-tunneling).

var config: PhysicsConfig
var balls: Array[BallState] = []
var events: Array[Dictionary] = []
var time: float = 0.0

var _accumulator: float = 0.0
var _segments: Array[Dictionary] = []
var _pockets: Array[Vector2] = []


func _init(p_config: PhysicsConfig = null) -> void:
	config = p_config if p_config != null else PhysicsConfig.new()
	_segments = config.cushion_segments()
	_pockets = config.pocket_positions()


func add_ball(p_id: int, p_position: Vector2, p_velocity: Vector2 = Vector2.ZERO,
		p_spin: Vector3 = Vector3.ZERO) -> BallState:
	var b := BallState.new(p_id, p_position, p_velocity, p_spin)
	balls.append(b)
	return b


func get_ball(p_id: int) -> BallState:
	for b in balls:
		if b.id == p_id:
			return b
	return null


## Pukulan cue pada satu bola.
## direction: arah tembakan di bidang meja. speed: kecepatan awal bola
## SETELAH pukulan (m/s). strike_offset dalam satuan jari-jari bola:
##   y > 0 = pukul atas (follow/topspin), y < 0 = pukul bawah (draw)
##   x > 0 = titik pukul di sisi kiri arah tembakan (omega_z negatif)
## Spin awal model Phase 1: omega = 2.5 * offset * speed / R sepanjang
## sumbu spin yang diturunkan dari impuls cue (I = 2/5 m R^2).
func cue_strike(p_ball_id: int, direction: Vector2, speed: float,
		strike_offset: Vector2 = Vector2.ZERO) -> bool:
	var b := get_ball(p_ball_id)
	if b == null or not b.active:
		return false
	if direction.length() < 0.000001 or speed <= 0.0:
		return false
	var d := direction.normalized()
	var off := strike_offset
	var max_off := config.max_strike_offset
	off.x = clampf(off.x, -max_off, max_off)
	off.y = clampf(off.y, -max_off, max_off)
	if off.length() > max_off:
		off = off.normalized() * max_off
	var left := Vector2(-d.y, d.x)
	b.velocity = d * speed
	var factor := 2.5 * speed / config.ball_radius
	var omega_h := left * (off.y * factor)
	b.spin = Vector3(omega_h.x, omega_h.y, -off.x * factor)
	return true


## Majukan simulasi sebesar delta nyata dengan akumulator substep tetap.
func advance(delta: float) -> void:
	if delta <= 0.0:
		return
	_accumulator += delta
	var steps := 0
	while _accumulator >= config.substep_dt and steps < 20000:
		_substep()
		_accumulator -= config.substep_dt
		steps += 1


## Jalankan tepat `seconds` waktu simulasi (dibulatkan ke substep).
func run_for(seconds: float) -> void:
	var steps := int(round(seconds / config.substep_dt))
	for i in steps:
		_substep()


## Jalankan tepat sejumlah substep bilangan bulat. Ini jalur kanonik
## yang direkomendasikan untuk replay/server authoritative (Phase 5)
## agar hasil tidak bergantung pemotongan delta frame; lihat ADR 0002.
func advance_steps(n_steps: int) -> void:
	for i in maxi(n_steps, 0):
		_substep()


## Jalankan sampai semua bola berhenti (atau batas waktu). Mengembalikan
## true bila semua bola settled sebelum batas.
func run_until_rest(max_seconds: float = 60.0) -> bool:
	var steps := int(max_seconds / config.substep_dt)
	for i in steps:
		if all_settled():
			return true
		_substep()
	return all_settled()


## Bola dinyatakan settled bila translasi dan slip titik kontaknya
## berhenti. Sidespin yang tersisa TIDAK menahan status settled:
## model peluruhan spin linear terhadap spin awal sangat besar
## (english penuh yang sah) menghasilkan ekor puluhan detik sim yang
## membekukan tembakan tanpa gerakan apa pun. Saat settle, spin.z
## dinolkan oleh _check_settled (keputusan model integrasi Phase 5;
## dibuktikan regresi fisika/benchmark).
func all_settled() -> bool:
	var r := config.ball_radius
	for b in balls:
		if not b.active:
			continue
		if b.speed() > config.stop_speed:
			return false
		if b.slip_velocity(r).length() > 0.01:
			return false
	return true


## Energi kinetik total bola aktif (translasi + rotasi), joule.
func kinetic_energy() -> float:
	var total := 0.0
	var inertia := 0.4 * config.ball_mass * config.ball_radius * config.ball_radius
	for b in balls:
		if not b.active:
			continue
		total += 0.5 * config.ball_mass * b.velocity.length_squared()
		total += 0.5 * inertia * b.spin.length_squared()
	return total


func _substep() -> void:
	var dt := config.substep_dt
	time += dt
	for b in balls:
		if b.active:
			_integrate_cloth(b, dt)
	for b in balls:
		if b.active:
			b.position += b.velocity * dt
	for b in balls:
		if b.active:
			_resolve_cushion_segments(b)
	# ADR 0002: resolusi tabrakan bola mendahului pemeriksaan pocket
	# dalam substep yang sama.
	_resolve_ball_collisions()
	for b in balls:
		if b.active:
			_check_pocket(b)
	for b in balls:
		if b.active:
			_check_settled(b)


func _integrate_cloth(b: BallState, dt: float) -> void:
	var r := config.ball_radius
	# Sidespin meluruh menuju nol (gesekan spin kain) apa pun fase gerak.
	var decay := config.spin_decay * dt
	if absf(b.spin.z) <= decay:
		b.spin.z = 0.0
	else:
		b.spin.z -= _signf(b.spin.z) * decay

	var u := b.slip_velocity(r)
	var slip_len := u.length()
	if slip_len > config.slip_threshold:
		# Sliding friction: gaya per massa a = -mu_s * g * u_hat.
		var accel: Vector2 = -u.normalized() * (config.sliding_friction * config.gravity)
		b.velocity += accel * dt
		# Torsi titik kontak: d_omega/dt = (2.5/R) * (a_y, -a_x, 0).
		b.spin.x += (2.5 / r) * accel.y * dt
		b.spin.y += (-2.5 / r) * accel.x * dt
		# Penjaga overshoot: slip berbalik arah dalam satu substep ->
		# kunci ke rolling alami dari kecepatan terkini.
		var u2 := b.slip_velocity(r)
		if u2.length() < slip_len and u.dot(u2) < 0.0:
			var rs := b.rolling_spin(r)
			b.spin.x = rs.x
			b.spin.y = rs.y
	else:
		# Rolling tanpa slip: perlambatan rolling resistance.
		var sp := b.velocity.length()
		if sp > 0.0:
			var decel := config.rolling_friction * config.gravity * dt
			if decel >= sp:
				b.velocity = Vector2.ZERO
			else:
				b.velocity -= b.velocity.normalized() * decel
			var rs2 := b.rolling_spin(r)
			b.spin.x = rs2.x
			b.spin.y = rs2.y
		else:
			b.spin.x = 0.0
			b.spin.y = 0.0


func _check_pocket(b: BallState) -> void:
	for p in _pockets:
		if b.position.distance_to(p) <= config.pocket_capture_radius:
			b.active = false
			b.pocketed = true
			b.velocity = Vector2.ZERO
			events.append({
				"type": "pocket", "time": time, "ball_id": b.id,
				"position": b.position,
			})
			return


func _resolve_cushion_segments(b: BallState) -> void:
	var r := config.ball_radius
	for seg in _segments:
		var a: Vector2 = seg["a"]
		var ab: Vector2 = seg["b"] - a
		var len2 := ab.length_squared()
		var t := 0.0
		if len2 > 0.0000001:
			t = clampf((b.position - a).dot(ab) / len2, 0.0, 1.0)
		var closest := a + ab * t
		var delta := b.position - closest
		var dist := delta.length()
		if dist < r and dist > 0.000001:
			var n := delta / dist
			b.position = closest + n * r
			_bounce_off_cushion(b, n, str(seg.get("kind", "cushion")))


func _bounce_off_cushion(b: BallState, n_inward: Vector2, kind: String = "cushion") -> void:
	var vn_signed := b.velocity.dot(n_inward)
	if vn_signed >= 0.0:
		return
	var tangent := Vector2(-n_inward.y, n_inward.x)
	var speed_before := b.velocity.length()
	var vt := b.velocity.dot(tangent)
	var vn_abs := -vn_signed
	var r := config.ball_radius

	var spin_z_after := b.spin.z * config.cushion_spin_retention
	# Slip tangensial di kontak cushion termasuk efek sidespin.
	var slip_t := vt - r * b.spin.z
	var vt_after := vt - config.cushion_friction * (1.0 + config.cushion_restitution) * vn_abs * _signf(slip_t)
	# Batas grip: gesekan tidak boleh membalik tanda slip dalam satu pantulan.
	var slip_after := vt_after - r * spin_z_after
	if slip_t != 0.0 and _signf(slip_after) != _signf(slip_t):
		vt_after = r * spin_z_after

	var vn_after := -config.cushion_restitution * vn_signed
	b.velocity = n_inward * vn_after + tangent * vt_after
	# Bola rolling biasanya rebound dengan stun (spin horizontal hilang).
	b.spin = Vector3(0.0, 0.0, spin_z_after)
	events.append({
		"type": kind, "time": time, "ball_id": b.id,
		"normal": n_inward, "position": b.position,
		"speed_in": speed_before,
	})


func _resolve_ball_collisions() -> void:
	var r := config.ball_radius
	var e := config.ball_restitution
	var min_dist := 2.0 * r
	for i in balls.size():
		var a := balls[i]
		if not a.active:
			continue
		for j in range(i + 1, balls.size()):
			var b := balls[j]
			if not b.active:
				continue
			var delta := b.position - a.position
			var dist := delta.length()
			if dist >= min_dist or dist < 0.000001:
				continue
			var n := delta / dist
			var push := (min_dist - dist) * 0.5
			a.position -= n * push
			b.position += n * push
			var vrel := (b.velocity - a.velocity).dot(n)
			if vrel < 0.0:
				var impulse := -(1.0 + e) * vrel * 0.5
				b.velocity += n * impulse
				a.velocity -= n * impulse
				# Throw: gesekan tangensial antarbola (TP A.14).
				# slip_t = kecepatan permukaan tangensial relatif pada
				# titik kontak, termasuk kontribusi sidespin (omega_z).
				var tangent := Vector2(-n.y, n.x)
				var slip_t := (a.velocity.dot(tangent) + r * a.spin.z
					- b.velocity.dot(tangent) + r * b.spin.z)
				var j_fric := config.ball_friction * impulse
				var j_grip := absf(slip_t) / 7.0
				var j_throw := minf(j_fric, j_grip)
				if j_throw > 0.0:
					var s := _signf(slip_t)
					a.velocity -= tangent * (s * j_throw)
					b.velocity += tangent * (s * j_throw)
					var d_omega_z := -s * j_throw * 2.5 / r
					a.spin.z += d_omega_z
					b.spin.z += d_omega_z
				events.append({
					"type": "collision", "time": time,
					"a": a.id, "b": b.id,
					"position": (a.position + b.position) * 0.5,
					"impact_speed": -vrel,
					"throw_impulse": j_throw,
				})


func _check_settled(b: BallState) -> void:
	var r := config.ball_radius
	if b.speed() <= config.stop_speed and b.slip_velocity(r).length() <= 0.01:
		if b.velocity != Vector2.ZERO:
			events.append({
				"type": "settled", "time": time, "ball_id": b.id,
				"position": b.position,
			})
		b.velocity = Vector2.ZERO
		b.spin = Vector3.ZERO


func _signf(x: float) -> float:
	if x > 0.0:
		return 1.0
	if x < 0.0:
		return -1.0
	return 0.0
