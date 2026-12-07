# 06 — Multiplayer

**Status: RANCANGAN (Phase 5). Belum ada implementasi multiplayer.**
Fitur berikut dirancang sejak awal agar arsitektur client tidak
mengasumsikan permainan lokal abadi.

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
