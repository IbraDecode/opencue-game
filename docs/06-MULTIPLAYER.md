# 06 — Multiplayer

**Status: RANCANGAN (Phase 5). Multiplayer online BELUM berfungsi
dan dedicated server beserta lapisan RPC Phase 5 BELUM dibangun.**
Seam `MatchSession` sudah ada dan, setelah migrasi sprint ini,
dipakai playable sebagai pemilik tunggal simulasi + rules lokal.
Itu adalah fondasi sesi lokal/replay, bukan multiplayer yang sudah
berjalan. Fitur berikut dirancang sejak awal agar arsitektur client
tidak mengasumsikan permainan lokal abadi.

## Status implementasi (jujur)

- **Sudah ada:** seam `MatchSession` sebagai pemilik tunggal satu
  simulasi dan satu rules untuk satu pertandingan. Setelah migrasi
  sprint ini, playable memakainya untuk permainan lokal, sehingga
  jalur tembak lokal tidak lagi tersebar di luar sesi.
- **Belum dibangun:** dedicated server headless, lobby, dan lapisan
  RPC Phase 5. Karena itu pertandingan online **belum** dapat
  dimainkan dan tidak ada klaim multiplayer yang sudah berfungsi.
- **Parsial:** `config_version` sudah ada untuk menandai konfigurasi
  pertandingan/replay, tetapi kuantisasi parameter tembakan ke grid
  tetap **belum** dikerjakan (lihat ADR 0002). Penolakan parameter
  di luar batas tetap berlaku pada jalur sesi, tanpa mengklaim grid
  kuantisasi sudah terpasang.
- **Jalur animasi lokal (`step_frame`):** dipakai playable untuk
  menampilkan gerak bola per frame pada permainan lokal. Ini jalur
  visual lokal dan **tidak kompetitif**: hasil pertandingan online
  tidak boleh ditentukan dari jalur ini.
- **Jalur kanonik (`submit_shot`):** tembakan dijalankan sampai
  selesai lewat langkah substep bilangan bulat (`advance_steps`)
  di dalam `MatchSession`. Jalur inilah yang dirancang sebagai
  jalur replay/server menurut ADR 0002.

## Fitur target

Quick Match, Private Room, Invite Friend, Room Code, Ranked Match,
Casual Match, Reconnect, Match Spectator, Match History, Rematch,
Player Reporting.

## Server-authoritative (keputusan arsitektur kunci)

Client **tidak** menentukan hasil akhir pertandingan:

1. Pemain mengatur arah, power, dan spin di client.
2. Client mengirim **parameter tembakan** ke server.
3. Server memvalidasi input (giliran, posisi bola, batas power/spin).
4. Server menjalankan simulasi fisika yang sama (modul kustom).
5. Server menentukan hasil dan status pertandingan.
6. Client menerima hasil dan menampilkannya sebagai animasi.

Dengan pola ini, pemain tidak bisa begitu saja mengirim hasil
pertandingan yang diinginkannya. Replay deterministik (dibangun dari
data tembakan + state simulasi) menjadi penguat anti-cheat sekaligus
fitur analisis.

## Dua sistem progres yang berbeda

| Sistem | Fungsi |
| --- | --- |
| Skill Rating | Mengukur kemampuan bermain (titik awal: Elo/Glicko) |
| Player Level | Mengukur progres akun |

Tier awal yang direncanakan: Bronze, Silver, Gold, Platinum, Diamond,
Master, Grandmaster. Ranking **tidak** ditentukan jumlah kemenangan
semata; formula dievaluasi memakai data pertandingan nyata saat beta.

## Matchmaking

Mempertimbangkan skill rating, ping, region, mode permainan, waktu
antrean, dan ketersediaan lawan. Rentang rating diperluas bertahap bila
antrean terlalu lama. Implementasi memakai Redis untuk antrean/sesi
(rancangan backend di `docs/07-BACKEND.md`).

## Catatan kejujuran

Tidak ada klaim performa atau kapasitas server yang sudah terukur.
Pengujian beban (load test) adalah bagian Phase 5, lihat `14-TESTING.md`.
