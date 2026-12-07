class_name PhysicsConfig
extends RefCounted
## Konfigurasi simulasi billiard OpenCue (Phase 1).
##
## Semua nilai di bawah adalah PARAMETER AWAL hasil literatur, bukan hasil
## kalibrasi lab OpenCue. Sumber nilai tipikal terverifikasi di
## docs/RESEARCH.md (Dr. Dave Alciatore, drdavepoolinfo.com):
##   - sliding friction   mu_s = 0.2   (rentang literatur 0.15-0.4)
##   - rolling resistance mu_r = 0.01  (rentang literatur 0.005-0.015)
##   - restitusi bola     e_b  = 0.94  (rentang literatur 0.92-0.98)
##   - restitusi rail     e_c  = 0.7   (rentang literatur 0.6-0.9)
##   - peluruhan spin vertikal 5-15 rad/s^2 -> diambil 10 rad/s^2
##   - diameter bola 2.25 inci, massa 6 oz
## Ubah nilai hanya lewat skill opencue-physics (wajib regresi).

## Percepatan gravitasi (m/s^2).
var gravity: float = 9.81

## Ukuran area main (permukaan kain antar muka cushion), meter.
## Default meja 9 kaki standar: 100 x 50 inci = 2.54 x 1.27 m.
var table_width: float = 2.54
var table_height: float = 1.27

## Jari-jari bola: 1.125 inci = 0.028575 m.
var ball_radius: float = 0.028575

## Massa bola: 6 oz ~ 0.170 kg (hanya rasio antarb bola yang penting).
var ball_mass: float = 0.170

## Koefisien gesekan sliding bola-kain (tipikal 0.2).
var sliding_friction: float = 0.2

## Koefisien rolling resistance bola-kain (tipikal 0.01).
var rolling_friction: float = 0.01

## Koefisien restitusi tabrakan antarbola (tipikal 0.94).
var ball_restitution: float = 0.94

## Koefisien gesekan antarbola untuk throw + transfer spin
## (TP B.5/A.14 Dr. Dave: tipikal 0.06, rentang literatur 0.03-0.08).
var ball_friction: float = 0.06

## Koefisien restitusi pantulan cushion (tipikal 0.7 untuk bola rolling).
var cushion_restitution: float = 0.7

## Gesekan tangensial cushion Vs impuls normal (model Phase 1, provisional).
var cushion_friction: float = 0.15

## Rasio spin vertikal (sidespin) yang dipertahankan setelah pantulan cushion.
var cushion_spin_retention: float = 0.8

## Peluruhan spin vertikal oleh kain (rad/s^2 menuju nol). Rentang 5-15.
var spin_decay: float = 10.0

## Ambang kecepatan berhenti (m/s). Bola berhenti hanya bila slip juga kecil.
var stop_speed: float = 0.005

## Ambang slip untuk transisi sliding->rolling (m/s pada titik kontak).
var slip_threshold: float = 0.001

## Batas offset titik pukul cue dalam satuan jari-jari bola.
var max_strike_offset: float = 0.75

## Langkah substep simulasi tetap (detik). 1/480 s: pada kecepatan puncak
## awal 10 m/s perpindahan per substep ~2 cm < diameter bola, sehingga
## tabrakan tidak terlewat (anti-tunneling). Dievaluasi ulang di lab.
var substep_dt: float = 1.0 / 480.0

## Radius tangkap pocket (m) dari pusat lubang. Referensi geometri:
## mouth pocket sudut 4.5 inci, pocket sisi 5.0 inci (repo MIT
## sourcequench/pool_physics, lib/src/table_constants.dart). Capture
## radius 2.5 inci adalah radius lubang; rahang pocket dimodelkan
## sebagai segmen bersudut muka yang diselesaikan sebelum capture
## (lihat cushion_segments()).
var pocket_capture_radius: float = 0.0635

## Geometri pocket gaya Diamond (repo MIT sourcequench/pool_physics,
## lib/src/table_constants.dart; sudut muka dari Dr. Dave TP B.15):
## mouth sudut 4.5 inci, mouth sisi 5.0 inci, kedalaman rahang 2.25 inci.
var corner_pocket_mouth: float = 0.1143
var side_pocket_mouth: float = 0.1270
var corner_jaw_angle_deg: float = 38.323
var side_jaw_angle_deg: float = 13.0
var jaw_length: float = 0.05715


## Posisi enam pocket: 4 sudut + 2 sisi, dalam koordinat meja.
func pocket_positions() -> Array[Vector2]:
	return [
		Vector2(0.0, 0.0),
		Vector2(table_width, 0.0),
		Vector2(0.0, table_height),
		Vector2(table_width, table_height),
		Vector2(table_width * 0.5, 0.0),
		Vector2(table_width * 0.5, table_height),
	]


## Semua segmen cushion + rahang pocket sebagai segmen garis {a, b, kind}.
## Rail berhenti di mulut pocket; dua segmen rahang bersudut muka
## (corner 38.323 derajat, sisi 13 derajat dari muka rail) menutup
## celah menuju lubang. Tabrakan bola-segmen menangani titik ujung
## rahang (jaw tip) secara alami.
func cushion_segments() -> Array[Dictionary]:
	var w := table_width
	var h := table_height
	var cmh := corner_pocket_mouth * 0.5
	var smh := side_pocket_mouth * 0.5
	var segs: Array[Dictionary] = []
	# Rail selatan & utara (terpotong pocket sisi di tengah).
	segs.append(_seg(Vector2(cmh, 0.0), Vector2(w * 0.5 - smh, 0.0), "cushion"))
	segs.append(_seg(Vector2(w * 0.5 + smh, 0.0), Vector2(w - cmh, 0.0), "cushion"))
	segs.append(_seg(Vector2(cmh, h), Vector2(w * 0.5 - smh, h), "cushion"))
	segs.append(_seg(Vector2(w * 0.5 + smh, h), Vector2(w - cmh, h), "cushion"))
	# Rail barat & timur.
	segs.append(_seg(Vector2(0.0, cmh), Vector2(0.0, h - cmh), "cushion"))
	segs.append(_seg(Vector2(w, cmh), Vector2(w, h - cmh), "cushion"))
	# Rahang pocket sudut.
	_corner_jaws(segs, Vector2(0.0, 0.0), 1.0, 1.0)
	_corner_jaws(segs, Vector2(w, 0.0), -1.0, 1.0)
	_corner_jaws(segs, Vector2(0.0, h), 1.0, -1.0)
	_corner_jaws(segs, Vector2(w, h), -1.0, -1.0)
	# Rahang pocket sisi (selatan & utara).
	_side_jaws(segs, w * 0.5, 0.0, 1.0)
	_side_jaws(segs, w * 0.5, h, -1.0)
	return segs


func _seg(a: Vector2, b: Vector2, kind: String) -> Dictionary:
	return {"a": a, "b": b, "kind": kind}


func _corner_jaws(segs: Array[Dictionary], corner: Vector2, sx: float, sy: float) -> void:
	# sx/sy: arah ke dalam meja dari sudut (-1/+1). Rahang berbalik ke
	# luar sudut dengan sudut muka dari garis rail terdekat.
	var half_mouth := corner_pocket_mouth * 0.5
	var ang := deg_to_rad(corner_jaw_angle_deg)
	var ca := cos(ang)
	var sa := sin(ang)
	var tip_x := corner + Vector2(sx * half_mouth, 0.0)
	var back_x := tip_x + Vector2(-sx * ca, -sy * sa) * jaw_length
	segs.append(_seg(tip_x, back_x, "jaw"))
	var tip_y := corner + Vector2(0.0, sy * half_mouth)
	var back_y := tip_y + Vector2(-sx * sa, -sy * ca) * jaw_length
	segs.append(_seg(tip_y, back_y, "jaw"))


func _side_jaws(segs: Array[Dictionary], cx: float, cy: float, sy: float) -> void:
	# sy: arah ke dalam meja (+1 selatan, -1 utara).
	var half_mouth := side_pocket_mouth * 0.5
	var ang := deg_to_rad(side_jaw_angle_deg)
	var sa := sin(ang)
	var ca := cos(ang)
	for s in [-1.0, 1.0]:
		var tip := Vector2(cx + s * half_mouth, cy)
		var back := tip + Vector2(s * sa, -sy * ca) * jaw_length
		segs.append(_seg(tip, back, "jaw"))
