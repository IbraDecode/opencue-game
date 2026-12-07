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
## radius 2.5 inci adalah penyederhanaan Phase 1 (model rahang pocket
## menyusul sesudah kalibrasi).
var pocket_capture_radius: float = 0.0635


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
