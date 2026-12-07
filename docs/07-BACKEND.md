# 07 — Backend dan Database

**Status: RANCANGAN (Phase 6). Belum ada kode backend.** Rancangan
memakai modular monolith (bukan microservices rumit) untuk tahap awal:
domain dipisahkan secara logis, deployment tetap sederhana.

## Domain

| Domain | Tanggung jawab |
| --- | --- |
| Identity | Registrasi dan autentikasi |
| Player | Profil pemain |
| Match | Data pertandingan |
| Matchmaking | Pencarian lawan |
| Ranking | Skill rating |
| Friends | Relasi pertemanan |
| Inventory | Koleksi kosmetik |
| Tournament | Kompetisi |
| Achievement | Pencapaian |
| Analytics | Statistik dan telemetry |
| Moderation | Pelaporan dan moderasi |

## Entitas awal (rancangan, belum ada skema final)

```text
users, player_profiles, player_settings, player_statistics
matches, match_players, match_events, match_replays
rankings, ranking_history
friendships, friend_requests
inventory_items, player_inventory
achievements, player_achievements
tournaments, tournament_participants, tournament_matches
reports, moderation_actions
```

Skema rinci (tipe, indeks, constraint) ditulis di `docs/12-DATABASE.md`
(belum dibuat) saat Phase 6 dimulai.

## Pengelompokan API

```text
/api/v1/auth/*
/api/v1/players/*
/api/v1/matches/*
/api/v1/matchmaking/*
/api/v1/rankings/*
/api/v1/friends/*
/api/v1/inventory/*
/api/v1/tournaments/*
/api/v1/achievements/*
```

Seluruh endpoint wajib memiliki autentikasi, otorisasi, validasi input,
rate limiting, penanganan error yang konsisten, logging, dan versioning.
Kontrak didokumentasikan dengan OpenAPI. Realtime (lobby/event) memakai
WebSocket; cache/sesi memakai Redis; data persisten memakai PostgreSQL.

## Risiko yang diantisipasi

- Data pemain hilang → backup terjadwal + uji pemulihan (bukan sekadar
  janji; diuji di Phase 6).
- Server mahal → monitoring dan perencanaan kapasitas sebelum scale-out.
- Kecurangan → desain server-authoritative di `06-MULTIPLAYER.md`.
