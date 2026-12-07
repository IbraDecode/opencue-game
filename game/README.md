# game/ — Klien Godot OpenCue

Folder ini adalah root proyek Godot (`game/project.godot`).

## Status saat ini (Phase 2 prototype berlangsung)

- `project.godot`: konfigurasi Godot 4.x; main scene adalah
  `scenes/game.tscn` (prototype permainan lokal 2 pemain).
- `scenes/game.tscn` + `gameplay/playable_game.gd`: permainan
  prototype — rack break, aiming mouse dengan ghost ball, power
  tahan-lepas, spin (Q/E/R/F), kamera overview/cue (C), HUD teks,
  ball-in-hand sederhana. Scene terbukti berjalan headless tanpa
  error; interaksi mouse/visual belum terverifikasi headless.
- `physics/`: simulasi billiard kustom (`PhysicsConfig`, `BallState`,
  `BilliardsSimulation`) — gesekan, spin, tabrakan + throw, cushion
  segmen + rahang pocket; deterministik, belum kalibrasi lab.
- `rules/eight_ball_rules.gd`: aturan 8-ball varian Phase 2
  (logika murni, lihat `docs/03-GAME-RULES.md`).
- `physics_lab/`: laboratorium fisika visual (demo otomatis).
- `scenes/main.tscn`: scene kosong lama, tidak lagi menjadi main scene.
- Renderer memakai GL Compatibility agar ringan untuk mobile.

Uji regresi dari root repositori: `tools/run-physics-tests.sh`
dan `tools/run-rules-tests.sh`.

## Cara membuka

1. Pasang Godot 4.x dari situs resmi Godot.
2. Import proyek dari folder ini, atau jalankan headless:

```bash
godot --headless --path game --import --quit
```

Eventual struktur internal (Phase 1+) mengikuti `docs/05-GAME-ARCHITECTURE.md`:
modul fisika kustom terpisah dari rendering, rules, input, kamera, UI.

**Anomalyid By Ibra Ramdan**
