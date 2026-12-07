# Roadmap Pengembangan OpenCue

Dokumen kanonis roadmap ada di `docs/17-ROADMAP.md`. Ringkasannya:

| Phase | Nama | Kriteria selesai (exit criteria) |
| --- | --- | --- |
| 0 | Fondasi | Repositori, dokumentasi arsitektur, konvensi, CI/CD, dan lingkungan pengembangan siap; kontributor lain dapat menyiapkan proyek. **(berlangsung)** |
| 1 | Physics Prototype | Simulasi bola dasar (tabrakan, spin, gesekan, cushion, pocket) tervalidasi dengan pengujian regresi + physics laboratory. |
| 2 | Core Gameplay | Satu pertandingan 8-ball dapat dimainkan penuh dari awal sampai selesai. |
| 3 | Visual & UX | Menu, HUD, animasi, material, audio, dan kontrol mobile nyaman dan konsisten. |
| 4 | AI Opponent | AI bermain sesuai aturan pada beberapa tingkat kesulitan. |
| 5 | Multiplayer | Dedicated server, lobby, private room, matchmaking, reconnect; pertandingan tervalidasi server. |
| 6 | Backend Ecosystem | Akun, profil, ranking, riwayat pertandingan, teman, inventory persisten. |
| 7 | Expansion | 9-ball, snooker, carom, tournament, replay, achievements, kustomisasi lanjutan. |
| 8 | Public Release | Beta testing, security review, optimasi performa, dokumentasi, onboarding komunitas, pipeline rilis. |

Prinsip urutan: fisika dan core gameplay dibuktikan dulu (Phase 1–2)
sebelum backend dan multiplayer dibangun (Phase 5–6).
