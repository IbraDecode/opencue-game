class_name BallState
extends RefCounted
## State satu bola billiard dalam koordinat meja simulasi.
##
## Konvensi koordinat simulasi (internal fisika):
##   sumbu X ke timur meja, sumbu Y ke utara meja, asal di sudut
##   barat-daya area main (0..table_width, 0..table_height).
## Spin adalah kecepatan sudut 3D (rad/s): (omega_x, omega_y) adalah spin
## horizontal (topspin/backspin), omega_z adalah sidespin vertikal
## (positif = berlawanan arah jarum jam dilihat dari atas).

var id: int = -1
var position: Vector2 = Vector2.ZERO ## posisi pusat bola di bidang meja (m)
var velocity: Vector2 = Vector2.ZERO ## kecepatan pusat bola (m/s)
var spin: Vector3 = Vector3.ZERO ## kecepatan sudut (rad/s)
var active: bool = true ## false bila sudah masuk pocket
var pocketed: bool = false


func _init(p_id: int = -1, p_position: Vector2 = Vector2.ZERO,
		p_velocity: Vector2 = Vector2.ZERO, p_spin: Vector3 = Vector3.ZERO) -> void:
	id = p_id
	position = p_position
	velocity = p_velocity
	spin = p_spin


## Kecepatan slip pada titik kontak kain: u = v + omega x r_titik-kontak,
## dengan r_titik-kontak = (0, 0, -R). Hasil: u = (vx - R*omega_y, vy + R*omega_x).
func slip_velocity(ball_radius: float) -> Vector2:
	return Vector2(
		velocity.x - ball_radius * spin.y,
		velocity.y + ball_radius * spin.x
	)


## Spin rolling alami yang konsisten dengan kecepatan translasi saat ini:
## omega_x = -vy/R, omega_y = vx/R, omega_z tidak berubah.
func rolling_spin(ball_radius: float) -> Vector3:
	return Vector3(
		-velocity.y / ball_radius,
		velocity.x / ball_radius,
		spin.z
	)


func speed() -> float:
	return velocity.length()


## Salinan state (untuk skenario before/after dan replay deterministik).
func duplicate_state() -> BallState:
	var c := BallState.new(id, position, velocity, spin)
	c.active = active
	c.pocketed = pocketed
	return c
