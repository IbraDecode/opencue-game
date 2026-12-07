# Physics Laboratory (Phase 1)

Scene visual untuk mengamati simulasi billiard kustom OpenCue:
`lab.tscn` dengan skrip `lab.gd` membangun meja (kain, cushion,
enam pocket) dan tujuh bola dari primitif Godot, lalu menjalankan
`BilliardsSimulation` yang sama dengan pengujian regresi.

Demo berjalan otomatis: break shot diulang setiap semua bola berhenti.
Tidak ada kontrol pemain pada lab ini — ini alat kalibrasi, bukan game.

Jalankan headless untuk pemeriksaan cepat:

```bash
godot --headless --path game res://physics_lab/lab.tscn --quit-after 120
```

Untuk melihatnya, buka proyek di `game/` dan jalankan scene
`physics_lab/lab.tscn` dari editor Godot.
