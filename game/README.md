# game/ — Klien Godot OpenCue

Folder ini adalah root proyek Godot (`game/project.godot`).

## Status saat ini (Phase 1 berlangsung)

- `project.godot`: konfigurasi minimal Godot 4.x, terverifikasi dapat
  dibuka headless dengan **Godot 4.7.2.stable.official**.
- `scenes/main.tscn`: scene utama kosong (Node3D) sebagai titik awal.
- `physics/`: **prototype simulasi billiard kustom** (`PhysicsConfig`,
  `BallState`, `BilliardsSimulation`) — gesekan, spin, tabrakan,
  cushion, pocket; deterministik dengan substep tetap. Belum
  dikalibrasi lab (konstanta awal dari literatur Dr. Dave).
- `physics_lab/`: physics laboratory visual (meja + bola dari
  primitif, demo break shot otomatis).
- Renderer memakai GL Compatibility agar ringan untuk mobile.

**Belum ada** gameplay 8-ball yang bisa dimainkan — itu Phase 2
menurut `docs/17-ROADMAP.md`. Uji fisika: `tools/run-physics-tests.sh`
dari root repositori.

## Cara membuka

1. Pasang Godot 4.x dari situs resmi Godot.
2. Import proyek dari folder ini, atau jalankan headless:

```bash
godot --headless --path game --import --quit
```

Eventual struktur internal (Phase 1+) mengikuti `docs/05-GAME-ARCHITECTURE.md`:
modul fisika kustom terpisah dari rendering, rules, input, kamera, UI.

**Anomalyid By Ibra Ramdan**
