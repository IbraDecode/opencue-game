# Changelog

Semua perubahan penting proyek ini dicatat di berkas ini, mengikuti format
[Keep a Changelog](https://keepachangelog.com/id/1.1.0/) dan versi
[Semantic Versioning](https://semver.org/lang/id/).

## [Unreleased]

### Ditambahkan

- Fondasi proyek Phase 0: struktur repositori OpenCue (`game/`, `server/`,
  `backend/`, `assets/`, `tests/`, `tools/`, `docs/`, `.opencode/`,
  `.github/`).
- Dokumentasi induk: visi produk, masterplan, fisika, arsitektur,
  multiplayer, backend, AI, teknologi, pengujian, roadmap, riset
  terverifikasi, dan struktur tim (`docs/`).
- Instruksi induk agent di `AGENTS.md` beserta agent peran khusus dan
  skill prosedural untuk OpenCode di `.opencode/`.
- Kerangka awal proyek Godot 4.x di `game/` (scene utama kosong),
  terverifikasi dapat dibuka dengan Godot 4.7.2.stable headless.
- Lisensi MIT (`LICENSE`), panduan kontribusi, kode etik, kebijakan
  keamanan, template issue/PR, dan pipeline CI validasi fondasi.
- Phase 1 (prototype): modul simulasi billiard kustom deterministik
  di `game/physics/` (gesekan sliding/rolling, spin, tabrakan,
  cushion, pocket) dengan konstanta awal dari literatur Dr. Dave,
  physics laboratory visual di `game/physics_lab/`, dan suite
  regresi `tests/physics/run_tests.gd` (11 pengujian, lulus).

Catatan kejujuran: fisika Phase 1 masih **prototype dan belum
dikalibrasi lab** (throw antarbola dan rahang pocket belum dimodelkan);
gameplay 8-ball, AI, multiplayer, dan backend **belum
diimplementasikan**.
