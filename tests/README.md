# tests/ — Pengujian

**Status: suite regresi fisika Phase 1 SUDAH BERJALAN.**

- `tests/physics/run_tests.gd` — 11 pengujian regresi fisika
  (rolling stop, skid→roll 5/7, restitusi tabrakan, cut 45°, draw
  shot, cushion, pocket, sidespin, energi, determinisme).
  Jalankan dari root repositori: `./tools/run-physics-tests.sh`
  (butuh Godot 4.x; baca `docs/14-TESTING.md`).
- Ditambah validasi fondasi `./tools/check-foundation.sh` dan import
  headless di CI (`.github/workflows/ci.yml`).

Berikutnya (phase lanjutan): pengujian aturan permainan (Phase 2),
multiplayer, UI, dan performa — lihat `docs/14-TESTING.md`.
