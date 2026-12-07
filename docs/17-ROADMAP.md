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

- Simulasi bola: dinamika, tabrakan, spin, gesekan, cushion, pocket.
  **Prototype selesai** di `game/physics/` + laboratoarium visual di
  `game/physics_lab/` + 11 pengujian regresi lulus.
- Belum selesai menuju exit penuh: kalibrasi konstanta dari nilai
  literatur awal, throw antarbola, dan model rahang pocket.
- Exit criteria: simulasi dasar tervalidasi dengan regression tests.

## Phase 2 — Core Gameplay

- Meja, cue, susunan bola, aiming, kontrol power, kamera, aturan
  8-ball, manajemen giliran.
- Exit criteria: satu pertandingan 8-ball utuh dapat dimainkan.

## Phase 3 — Visual & UX

- Main menu, HUD, animasi, material, lighting, audio, kontrol mobile.
- Exit criteria: pengalaman bermain nyaman dan konsisten.

## Phase 4 — AI Opponent

- Shot planner, evaluasi kandidat, level kesulitan, training mode.
- Exit criteria: AI bermain sesuai aturan dan tingkat kesulitannya.

## Phase 5 — Multiplayer

- Dedicated server, lobby, private room, matchmaking, reconnect,
  validasi server.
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
