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


## Serialisasi untuk snapshot jaringan Phase 5 dengan format terkunci:
## {"id": int, "p": [x, y], "v": [x, y], "s": [sx, sy, sz],
##  "a": bool, "pocketed": bool}
## Semua nilai berupa int/float/bool/Array polos sehingga aman lewat
## JSON.stringify/JSON.parse_string (lihat tests/physics/run_serialization_tests.gd).
func to_data() -> Dictionary:
	return {
		"id": id,
		"p": [position.x, position.y],
		"v": [velocity.x, velocity.y],
		"s": [spin.x, spin.y, spin.z],
		"a": active,
		"pocketed": pocketed,
	}


## Bangun BallState dari data to_data() (termasuk hasil parse JSON).
## Mengembalikan null TANPA crash bila data tidak sah: bukan Dictionary,
## "id" hilang atau bukan bilangan bulat (float integral hasil JSON
## diterima dan dikonversi eksplisit ke int; float non-integral ditolak),
## "p"/"v" bukan Array berpanjang 2 atau "s" bukan Array berpanjang 3
## berisi angka finite, atau "a"/"pocketed" bukan bool.
static func from_data(data: Variant) -> BallState:
	if not (data is Dictionary):
		return null
	var d: Dictionary = data
	if not d.has("id") or not d.has("p") or not d.has("v") \
			or not d.has("s") or not d.has("a") or not d.has("pocketed"):
		return null

	# id: int langsung, atau float integral dari JSON (mis. 7.0) yang
	# dikonversi ke int secara eksplisit setelah divalidasi integral
	# dan finite. Bool/string/tipe lain ditolak (typeof bool != int).
	var raw_id: Variant = d["id"]
	var ball_id: int = 0
	var id_type := typeof(raw_id)
	if id_type == TYPE_INT:
		ball_id = int(raw_id)
	elif id_type == TYPE_FLOAT:
		var f := float(raw_id)
		if is_nan(f) or is_inf(f) or f != round(f):
			return null
		# Di luar rentang int64, konversi float->int tidak aman/deterministik.
		if f < -9223372036854775808.0 or f >= 9223372036854775808.0:
			return null
		ball_id = int(f)
	else:
		return null

	if typeof(d["a"]) != TYPE_BOOL or typeof(d["pocketed"]) != TYPE_BOOL:
		return null

	var p_parsed := _parse_vector2(d["p"])
	if not bool(p_parsed[0]):
		return null
	var v_parsed := _parse_vector2(d["v"])
	if not bool(v_parsed[0]):
		return null
	var s_parsed := _parse_vector3(d["s"])
	if not bool(s_parsed[0]):
		return null

	var pos: Vector2 = p_parsed[1]
	var vel: Vector2 = v_parsed[1]
	var spn: Vector3 = s_parsed[1]
	var restored := BallState.new(ball_id, pos, vel, spn)
	restored.active = bool(d["a"])
	restored.pocketed = bool(d["pocketed"])
	return restored


## Angka finite untuk serialisasi: int atau float finite saja.
## Bool, string, NaN, dan tak-hingga selalu ditolak.
static func _is_finite_number(value: Variant) -> bool:
	var t := typeof(value)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var v := float(value)
		return not is_nan(v) and not is_inf(v)
	return false


## [berhasil, Vector2] dari Array dua angka finite; selain itu gagal.
static func _parse_vector2(value: Variant) -> Array:
	if value is Array:
		var arr: Array = value
		if arr.size() == 2 and _is_finite_number(arr[0]) \
				and _is_finite_number(arr[1]):
			return [true, Vector2(float(arr[0]), float(arr[1]))]
	return [false, Vector2.ZERO]


## [berhasil, Vector3] dari Array tiga angka finite; selain itu gagal.
static func _parse_vector3(value: Variant) -> Array:
	if value is Array:
		var arr: Array = value
		if arr.size() == 3 and _is_finite_number(arr[0]) \
				and _is_finite_number(arr[1]) and _is_finite_number(arr[2]):
			return [true, Vector3(float(arr[0]), float(arr[1]), float(arr[2]))]
	return [false, Vector3.ZERO]
