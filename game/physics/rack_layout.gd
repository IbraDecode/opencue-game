class_name RackLayout
extends RefCounted
## Data statis susunan awal pertandingan (break) OpenCue.
##
## Berkas ini hanya menyediakan POSISI awal bola yang sama persis
## dengan susunan permainan lokal saat ini di playable_game.gd:
## bola cue di seperempat lebar meja, apex rack di 0.75 lebar meja,
## baris rack bertambah menuju +x, dan jarak pusat antarbola
## 2R + 0,0015 (faktor baris 0,8660254 dari kode existing).
## Berkas ini tidak mensimulasikan apa pun dan tidak tahu soal rules,
## jaringan, atau UI; ia hanya data yang dipakai MatchSession (dan
## kelak playable) untuk membangun BilliardsSimulation baru secara
## konsisten. Urutan ID mengikuti konstanta RACK di playable_game.gd.

## Urutan ID bola rack per baris, baris pertama = apex.
const RACK_ROWS: Array = [
	[1], [10, 2], [3, 8, 14], [9, 4, 15, 5], [6, 13, 7, 12, 11],
]

## ID bola objek (1-15) dalam urutan baris rack, apa adanya.
static func rack_ids() -> Array:
	var out: Array = []
	for row in RACK_ROWS:
		var ids: Array = row
		for id in ids:
			out.append(int(id))
	return out


## Posisi awal semua bola: {0: cue, 1: .., 15: ..} dalam koordinat
## meja simulasi (meter), mengikuti PhysicsConfig yang diberikan.
## Bila config null, konfigurasi default dipakai.
static func break_positions(config: PhysicsConfig = null) -> Dictionary:
	var cfg: PhysicsConfig = config if config != null else PhysicsConfig.new()
	var cy := cfg.table_height * 0.5
	var r := cfg.ball_radius
	var positions: Dictionary = {}
	positions[0] = Vector2(cfg.table_width * 0.25, cy)
	var d := 2.0 * r + 0.0015
	var apex_x := cfg.table_width * 0.75
	for row in RACK_ROWS.size():
		var ids: Array = RACK_ROWS[row]
		for k in ids.size():
			var px := apex_x + float(row) * d * 0.8660254
			var py := cy + (float(k) - float(row) * 0.5) * d
			positions[int(ids[k])] = Vector2(px, py)
	return positions
