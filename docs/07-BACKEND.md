# 07 — Backend dan Database

**Status: FONDASI DOMAIN TERIMPLEMENTASI sprint ini (Phase 6).** Domain
auth, profil, match, matchmaking, dan ranking fondasi kini
diimplementasikan Backend Engineer pada sprint ini. Dokumen ini tidak
mengklaim hasil pengujian apa pun — hasil verifikasi dinyatakan oleh
pemimpin tim. Rancangan tetap memakai modular monolith (bukan
microservices rumit) untuk tahap awal: domain dipisahkan secara logis,
deployment tetap sederhana.

## Domain

| Domain | Tanggung jawab | Status sprint ini |
| --- | --- | --- |
| Identity | Registrasi dan autentikasi | **Terimplementasi (fondasi)**: register/login dengan token HMAC Bearer |
| Player | Profil pemain | **Terimplementasi (fondasi)**: profil pemain |
| Match | Data pertandingan | **Terimplementasi (fondasi)**: match ranked/casual, laporan hasil dengan Elo `K=32` (seri dikirim `winner_id=0`, disimpan `NULL`), riwayat pertandingan |
| Matchmaking | Pencarian lawan | **Terimplementasi (fondasi)**: antrean in-memory per-proses, pairing rating terdekat |
| Ranking | Skill rating | **Terimplementasi (fondasi)**: rankings dan riwayat perubahan rating |
| Friends | Relasi pertemanan | **BELUM diimplementasikan** |
| Inventory | Koleksi kosmetik | **BELUM diimplementasikan** |
| Tournament | Kompetisi | **BELUM diimplementasikan** |
| Achievement | Pencapaian | **BELUM diimplementasikan** |
| Analytics | Statistik dan telemetry | **BELUM diimplementasikan** |
| Moderation | Pelaporan dan moderasi | **BELUM diimplementasikan** |

## Entitas

Skema aktual sprint ini (rincian di `docs/12-DATABASE.md`):

```text
players (id, email, username, display_name, password_hash, rating,
         wins, losses, draws, created_at)
matches (id, mode, player1_id, player2_id, status, winner_id,
         created_at, finished_at)
ranking_history (id, match_id, player_id, rating_before, rating_after,
                 delta, created_at)
```

Penyimpanan memakai PostgreSQL (store `pgx`, dibuat dengan
`CREATE TABLE IF NOT EXISTS` saat startup), dengan mode memori bila
`DATABASE_URL` kosong. Redis **BELUM dipakai pada sprint ini**.

Entitas rancangan berikut **belum ada skema maupun implementasinya**
(Phase 6 lanjutan / phase berikutnya):

```text
player_settings, player_statistics
match_players, match_events, match_replays
friendships, friend_requests
inventory_items, player_inventory
achievements, player_achievements
tournaments, tournament_participants, tournament_matches
reports, moderation_actions
```

## Pengelompokan API

Kelompok yang terimplementasi sebagai fondasi sprint ini:
auth (register/login, token HMAC Bearer), profil pemain, match
ranked/casual beserta laporan hasil Elo `K=32` yang hanya
diterapkan setelah **kedua peserta melaporkan winner yang sama**
(konfirmasi dua pihak; ranked hanya lewat matchmaking — pembuatan
match ranked langsung ditolak; seri dikirim `winner_id=0` dan
disimpan sebagai `NULL` — lihat `docs/12-DATABASE.md`) dan
riwayat pertandingan, matchmaking, dan rankings. Endpoint fondasi
sprint ini (sesuai wiring di `backend/cmd/api/main.go`):

```text
POST   /api/v1/auth/register
POST   /api/v1/auth/login
GET    /api/v1/players/me
PATCH  /api/v1/players/me
GET    /api/v1/players/{id}
GET    /api/v1/players/{id}/matches
POST   /api/v1/matches
POST   /api/v1/matches/{id}/result
POST   /api/v1/matchmaking/queue
DELETE /api/v1/matchmaking/queue
GET    /api/v1/matchmaking/status
GET    /api/v1/rankings
```

Selain itu tersedia `GET /healthz` dan `GET /readyz` (ping
penyimpanan). Seluruh endpoint `/api/v1/*` selain register/login
dilindungi autentikasi token Bearer.

Kelompok rancangan berikut **BELUM diimplementasikan**:

```text
/api/v1/friends/*
/api/v1/inventory/*
/api/v1/tournaments/*
/api/v1/achievements/*
```

Untuk lingkungan produksi, endpoint wajib memiliki autentikasi,
otorisasi, validasi input, rate limiting, penanganan error yang
konsisten, logging, dan versioning, dan kontrak didokumentasikan dengan
OpenAPI. Kewajiban produksi itu tidak boleh dibaca sebagai klaim bahwa
semuanya sudah ada pada fondasi sprint ini. Realtime (lobby/event)
dirancang memakai WebSocket; cache/sesi **belum** memakai Redis pada
sprint ini (Redis BELUM dipakai); data persisten memakai PostgreSQL.

## Peringatan jujur sprint ini

- **Antrean matchmaking per-proses (tidak lintas instance).** Antrean
  matchmaking berada di memori per-proses layanan: pairing rating
  terdekat hanya terjadi di dalam proses yang sama, antrean hilang saat
  proses berhenti, dan banyak instance layanan tidak berbagi antrean.
- **Token bukan sesi server (stateless HMAC).** Login/register
  menerbitkan token HMAC Bearer (JWT-like HS256) yang stateless dengan
  masa berlaku 7 hari; tidak ada penyimpanan sesi, daftar pencabutan
  (revocation), atau refresh token di server pada sprint fondasi ini.
- **Secret default dev wajib diganti di produksi.** Secret penandatangan
  token default untuk pengembangan tidak boleh dipakai di produksi dan
  wajib diganti dengan secret produksi yang sesungguhnya.

## Risiko yang diantisipasi

- Data pemain hilang → backup terjadwal + uji pemulihan (bukan sekadar
  janji). Backup/recovery **BELUM dikerjakan** (Phase 6 lanjutan) —
  lihat `docs/12-DATABASE.md`.
- Server mahal → monitoring dan perencanaan kapasitas sebelum scale-out.
- Kecurangan → desain server-authoritative di `06-MULTIPLAYER.md`.
