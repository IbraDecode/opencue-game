# game/ — Klien Godot OpenCue

Folder ini adalah root proyek Godot (`game/project.godot`).

## Status saat ini (Phase 0)

- `project.godot`: konfigurasi minimal Godot 4.x, terverifikasi dapat
  dibuka headless dengan **Godot 4.7.2.stable.official**
  (`godot --headless --path game --import --quit`, exit 0).
- `scenes/main.tscn`: scene utama kosong (Node3D) sebagai titik awal.
- Renderer memakai GL Compatibility agar ringan untuk mobile.

**Belum ada** meja, bola, cue, fisika, maupun gameplay. Itu pekerjaan
Phase 1–2 menurut `docs/17-ROADMAP.md`.

## Cara membuka

1. Pasang Godot 4.x dari situs resmi Godot.
2. Import proyek dari folder ini, atau jalankan headless:

```bash
godot --headless --path game --import --quit
```

Eventual struktur internal (Phase 1+) mengikuti `docs/05-GAME-ARCHITECTURE.md`:
modul fisika kustom terpisah dari rendering, rules, input, kamera, UI.

**Anomalyid By Ibra Ramdan**
