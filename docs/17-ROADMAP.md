# 17 — Roadmap Pengembangan

Pembangunan bertahap per milestone. Setiap phase punya kriteria selesai
(exit criteria) yang harus terbukti, bukan sekadar diklaim.

## Phase 0 — Fondasi (BERLANGSUNG)

- Setup repositori, dokumentasi arsitektur, setup engine, konvensi
  proyek, pipeline aset (registry lisensi), CI/CD, lingkungan
  pengembangan.
- Exit criteria: proyek dapat dibangun/dibuka kontributor lain.
  Bukti awal Phase 0: repositori + CI + kerangka Godot yang lolos import
  headless.

## Phase 1 — Physics Prototype (BERLANGSUNG)

- Simulasi bola: dinamika, tabrakan (+throw/transfer spin), spin,
  gesekan, cushion, pocket (+rahang Diamond).
  **Prototype selesai** di `game/physics/` + laboratorium visual di
  `game/physics_lab/` + 13 pengujian regresi lulus.
- Exit criteria simulasi dasar: **terpenuhi untuk prototype**
  (tervalidasi regression tests). Kalibrasi konstanta terhadap
  pengukuran lab tetap pekerjaan berkelanjutan, bukan klaim selesai.
- Exit criteria: simulasi dasar tervalidasi dengan regression tests.

## Phase 2 — Core Gameplay (BERLANGSUNG — prototype lokal)

- Meja, cue, susunan bola, aiming, kontrol power, kamera, aturan
  8-ball, manajemen giliran.
- **Prototype lokal 2 pemain sudah dapat dimainkan** di
  `game/scenes/game.tscn` (scene utama): rack break, aiming mouse,
  power tahan-lepas, spin, ball-in-hand sederhana, HUD teks.
  Interaksi mouse/visual **belum terverifikasi headless** (hanya
  scene terbukti berjalan tanpa error); penyempurnaan visual/UX
  adalah Phase 3.
- Exit criteria: satu pertandingan 8-ball utuh dapat dimainkan.

## Phase 3 — Visual & UX (BERLANGSUNG — prototype)

- Main menu, HUD, animasi, material, lighting, audio, kontrol mobile.
- Prototype oleh tim selesai secara kode (menu utama, identitas
  navy/kayu, stripe torus, power bar, kamera halus, kontrol sentuh
  dasar) dan scene terbukti berjalan headless; rasa visual di layar
  nyata **belum terverifikasi** dan menunggu playtest manusia
  (`docs/PLAYTEST.md`). Audio belum dikerjakan.
- Exit criteria: pengalaman bermain nyaman dan konsisten.

## Phase 4 — AI Opponent (BERLANGSUNG — prototype)

- Shot planner, evaluasi kandidat, level kesulitan, training mode.
- Prototype selesai secara kode: `ShotPlanner` rollout deterministik
  6 level + mode Lawan AI di permainan lokal (suite AI 5 + uji tepi
  5 lulus). Rasa bermain AI dan biaya rollout per giliran di perangkat
  **belum terverifikasi** — menunggu playtest manusia.
- Exit criteria: AI bermain sesuai aturan dan tingkat kesulitannya.

## Phase 5 — Multiplayer

- Dedicated server, lobby, private room, matchmaking, reconnect,
  validasi server.
- Gerbang wajib sebelum RPC Phase 5 (audit arsitek): migrasi playable
  ke `MatchSession` dengan satu jalur tembak — **SELESAI secara kode
  pada sprint ini, setelah verifikasi pemimpin tim**. Langkah ini
  dikerjakan pada sprint ini; pemimpin tim yang menyatakan hasilnya.
  Setelah migrasi ini playable memakai `MatchSession` sebagai pemilik
  tunggal simulasi + rules lokal.
- Langkah berikut Phase 5: dedicated server headless + lobby di atas
  adapter sesi. Dedicated server, lobby, dan RPC **belum dibangun**;
  exit criteria di bawah belum terpenuhi.
- Exit criteria: pertandingan online stabil dan tervalidasi server.

## Phase 6 — Backend Ecosystem

- Akun, profil, ranking, riwayat pertandingan, friends, inventory.
- Exit criteria: akun dan progres pemain tersimpan persisten (termasuk
  uji backup/pemulihan).

## Phase 7 — Expansion

- 9-ball, snooker, carom, tournament, replay, achievements,
  kustomisasi lanjutan.
- Exit criteria: sistem modular mendukung mode tambahan.

## Phase 8 — Public Release

- Beta testing, security review, optimasi performa, dokumentasi,
  onboarding komunitas, pipeline rilis.
- Exit criteria: rilis publik dengan fondasi di atas.

## Langkah terdekat setelah Phase 0

Masuk Phase 1 dalam cakupan sekecil mungkin: satu meja, satu bola putih,
beberapa bola objek, satu cue, physics laboratory, dan suite regresi
pertama. Jangan mulai dari menu utama yang cantik.
