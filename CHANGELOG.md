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

- Fisika Phase 1 dilengkapi: throw antarbola + transfer spin
  (TP A.14/B.5) dan geometri rahang pocket Diamond berbasis segmen
  rail+rahang; suite fisika kini 13 pengujian.
- Phase 2 (prototype): rules engine 8-ball (`game/rules/`, varian
  terdokumentasi di `docs/03-GAME-RULES.md`) dengan 12 pengujian,
  dan scene permainan lokal 2 pemain di `game/scenes/game.tscn`
  (break, aiming + ghost ball, power, spin, ball-in-hand, HUD).
- Panduan playtest manusia Phase 2/3 (`docs/PLAYTEST.md`): kontrol,
  tujuan playtest, checklist per sesi, formulir laporan bug rasa,
  dan pencatatan skenario sebagai data kalibrasi fisika Phase 1.
- Phase 3 (prototype visual/UX oleh tim): menu utama, identitas
  navy/kayu, pita stripe torus, power bar HUD, kamera halus, dan
  kontrol sentuh dasar pada scene permainan.
- Physics benchmark skenario standar dan suite uji tepi fisika
  (baru: 6 + 5 pemeriksaan; total fisika 13+6+5).
- Fondasi backend Phase 6: API Go `/healthz`, Dockerfile,
  docker-compose, dan kontrak OpenAPI minimal. Domain backend
  belum diimplementasikan; build Docker dan `/healthz` terverifikasi
  pemimpin tim pada 7 Desember 2026.
- ADR 0002: jalur replay kanonik `advance_steps` dan otoritas
  server sebagai arah Phase 5 (belum diimplementasikan).

Catatan kejujuran: fisika masih **prototype dan belum dikalibrasi
lab**; gameplay Phase 2 masih prototype lokal (interaksi mouse belum
terverifikasi headless); AI, multiplayer, dan backend **belum
diimplementasikan**.
