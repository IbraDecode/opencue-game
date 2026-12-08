# 07 — Backend dan Database

**Status: FONDASI DOMAIN TERIMPLEMENTASI sprint ini (Phase 6).** Domain
auth, profil, match, matchmaking, ranking, dan friends fondasi kini
diimplementasikan Backend Engineer pada sprint ini, beserta endpoint
internal khusus dedicated server untuk penyelesaian hasil. Dokumen ini tidak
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
| Friends | Relasi pertemanan | **Terimplementasi (fondasi)**: permintaan pertemanan `pending` yang dapat diterima/ditolak, daftar teman dari relasi `accepted`, dan satu baris `friendships` per pasangan pemain (`pair_key` unik; baris `declined` yang dipertahankan memblokir permintaan ulang pasangan yang sama) |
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
         reported_winner_id, reported_by_id, result_source,
         verification_status, server_winner_id,
         replay_hash, replay_signature, config_version, replay_json,
         created_at, finished_at)
match_assignments (match_id, player1_id, player2_id, mode,
                   join_token_player1, join_token_player2,
                   expires_at, created_at)
friendships (id, requester_id, addressee_id, status, pair_key,
             created_at, updated_at)
ranking_history (id, match_id, player_id, rating_before, rating_after,
                 delta, created_at)
```

Penyimpanan memakai PostgreSQL (store `pgx`, dibuat dengan
`CREATE TABLE IF NOT EXISTS` saat startup), dengan mode memori bila
`DATABASE_URL` kosong. Redis **BELUM dipakai pada sprint ini**.

**Kolom sprint per-instance pada store backend (teramati pada
pembacaan terakhir dokumentasi ini):** `matches.replay_json`
(string `replay_json` format v2 dari dedicated server, disimpan
bersama penyelesaian hasil internal) dan `matches.config_version`
di samping `replay_hash`/`replay_signature` yang sudah ada; jalur
peserta tetap menyimpan kolom-kolom replay itu `NULL`. Keduanya
tidak diserialisasi pada respons match biasa — hanya endpoint
internal replay yang membacanya (handler hasil internal meneruskan
field body itu ke store, dan route
`GET /internal/matches/{id}/replay` menyediakannya).
Rincian kolom ada di `docs/12-DATABASE.md`.

**Kolom gerbang verifikasi sprint ini (teramati pada pembacaan
terakhir dokumentasi ini):** `matches.verification_status`
(`TEXT DEFAULT 'unverified'`; diserialisasi pada respons match)
dan `matches.server_winner_id` (`BIGINT` boleh `NULL`, nilai `0`
untuk seri; tidak diserialisasi pada respons match) — keputusan
dua fase di ADR 0003, rincian semantiknya di
`docs/12-DATABASE.md`. Keduanya teramati di blok entitas aktual
di atas, struktur `Match` store, dan DDL startup.

Entitas rancangan berikut **belum ada skema maupun implementasinya**
(Phase 6 lanjutan / phase berikutnya):

```text
player_settings, player_statistics
match_players, match_events, match_replays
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
POST   /api/v1/matches/{id}/assignment
GET    /api/v1/matches/{id}/assignment
POST   /api/v1/matches/{id}/result
POST   /api/v1/matchmaking/queue
DELETE /api/v1/matchmaking/queue
GET    /api/v1/matchmaking/status
GET    /api/v1/rankings
POST   /api/v1/friends/requests
GET    /api/v1/friends/requests
POST   /api/v1/friends/requests/{id}/accept
POST   /api/v1/friends/requests/{id}/decline
GET    /api/v1/friends
DELETE /api/v1/friends/{player_id}
```

Untuk domain Friends: `POST /api/v1/friends/requests` membuat
permintaan `pending` dari pemanggil ke `addressee_id` di body;
`GET /api/v1/friends/requests` mendaftar permintaan masuk yang masih
`pending` untuk pemanggil; hanya penerima (addressee) yang dapat
menanggapi lewat `accept`/`decline` di atas, dan hanya dari status
`pending`; `GET /api/v1/friends` mendaftar teman `accepted` pemanggil
sebagai profil publik; `DELETE /api/v1/friends/{player_id}` menghapus
relasi `accepted` antara pemanggil dan pemain itu (barisnya dihapus,
sehingga pasangan yang sama dapat saling mengirim permintaan baru
sesudahnya). Pasangan yang sudah memiliki baris `friendships` —
termasuk yang statusnya `declined`, yang barisnya dipertahankan —
ditolak membuat permintaan baru (409): penolakan tidak dapat
di-spam ulang lewat endpoint ini pada sprint ini.

Selain itu tersedia `GET /healthz` dan `GET /readyz` (ping
penyimpanan). Seluruh endpoint `/api/v1/*` selain register/login
dilindungi autentikasi token Bearer.

### Endpoint internal dedicated server (jalur integritas hasil target)

Di luar `/api/v1/*`, backend menyediakan endpoint internal khusus
dedicated server Godot:

```text
GET  /internal/matches/{id}/assignment
GET  /internal/matches/{id}/replay
POST /internal/matches/{id}/result
POST /internal/matches/{id}/verify   # atestasi gerbang verifikasi dua fase (lihat butir verify di bawah)
```

Endpoint internal yang sudah terimplementasi memakai pengamanan
yang sama: tanpa token Bearer pemain, wajib membawa header
`X-Server-Token` yang harus sama dengan nilai lingkungan
`GODOT_SERVER_TOKEN` pada backend, dan **dinonaktifkan** (membalas
`503`) bila `GODOT_SERVER_TOKEN` kosong. Hal yang sama berlaku
untuk `GET .../replay` dan `POST .../verify` pada daftar di
atas (pola pengamanan yang sama persis dengan handler hasil
internal, tanpa token Bearer pemain).

**Status pembacaan terakhir gerbang verifikasi:** store dua
fase, handler/route backend untuk
`POST /internal/matches/{id}/verify`, gerbang manifest di
recorder, sisi producer Godot (mode
`OPENCUE_VERIFY_AFTER_REPORT` pada server dan
`BackendReporter.attest_verification_async`), serta harness
orkestrasi dan harness server-proof yang mensyaratkan
`finished` + `verification_status = verified` sudah teramati
di kode pada pembacaan terakhir dokumentasi ini. Handler hasil
internal sesudah HMAC dan ikatan hash lolos memanggil
`store.FinishMatchFromServer`, yang kini **merekam** hasil
server sebagai `pending_verification` tanpa Elo (fase
pertama); handler verify memanggil
`store.ApplyServerVerification` untuk fase kedua. Semantik
endpoint selengkapnya ada pada butir verify di bawah.

- **`GET /internal/matches/{id}/assignment`** (sprint binding
  assignment) adalah jalur dedicated server mengambil assignment
  record satu match: `match_id`, `player1_id`, `player2_id`,
  `mode`, `token_hash_player1`, `token_hash_player2` (hash SHA-256
  hex token gabung mentah tiap pemain, dihitung backend handler),
  dan `expires_at`. Respons jalur internal ini **tidak** membawa
  token gabung mentah, dan membalas `404` bila assignment match
  itu belum dibuat lewat endpoint peserta. Server memakai hash
  inilah untuk memverifikasi token yang disajikan klien saat
  hello — pada mode assignment, token yang lolos verifikasi
  menentukan slot klien itu (`token_hash_player1` -> slot 1,
  `token_hash_player2` -> slot 2), bukan urutan connect (lihat
  `docs/06-MULTIPLAYER.md` dan ADR 0003). *Expiry* diteruskan
  apa adanya; dedicated server hanya mewajibkan field itu ada
  dan backend tidak memvalidasi ulang kedaluwarsanya pada sprint
  ini.
- **Endpoint assignment peserta**
  `/api/v1/matches/{id}/assignment` berada di dalam `/api/v1/*`
  sehingga dilindungi autentikasi Bearer seperti endpoint
  peserta lain, dan hanya boleh dipakai peserta match itu
  (pemanggil bukan peserta ditolak). Ia memakai satu pola
  routing dengan dua metode: **`POST`** membuat assignment bila
  belum ada dan selalu membalas `200` dengan token milik
  pemanggil — panggilan ulang idempoten mengembalikan assignment
  dan token yang sama, sedangkan match yang sudah selesai
  ditolak konflik; **`GET`** hanya mengembalikan assignment yang
  sudah dibuat lewat `POST` (`404` bila belum dibuat). Kedua
  metode mengembalikan `match_id`, `player1_id`, `player2_id`,
  `mode`, `join_token` milik pemanggil sendiri, dan
  `expires_at`; token peserta lain tidak pernah dikembalikan
  lewat endpoint ini. Token inilah yang disajikan klien kepada
  dedicated server saat hello pada mode assignment.

- **`GET /internal/matches/{id}/replay`** (sprint per-instance)
  adalah jalur internal untuk menyediakan isi replay yang tersimpan:
  responsnya memuat ringkasan hasil (`match_id`, `winner_id`,
  `replay_hash`, `replay_signature`, `config_version`) beserta
  `replay_json` tersimpan apa adanya dari kolom
  `matches.replay_json` — satu-satunya respons yang memuat field
  itu, karena respons match biasa tidak pernah memuatnya. Match
  tidak ada membalas 404, dan `replay_json` yang belum tersimpan
  (termasuk match yang selesai lewat jalur peserta, hasil internal
  tanpa `replay_json`, dan match yang masih pending) juga membalas
  404. Pengamanannya mengikuti pola endpoint internal yang sudah
  ada (`X-Server-Token` terhadap `GODOT_SERVER_TOKEN`, tanpa token
  Bearer pemain; env kosong 503, token salah 401).
- Endpoint hasil internal **bukan** endpoint pemain: ia tidak memakai token
  Bearer pemain, melainkan wajib membawa header `X-Server-Token`
  yang harus sama dengan nilai lingkungan `GODOT_SERVER_TOKEN`
  pada backend. Bila `GODOT_SERVER_TOKEN` kosong, endpoint
  internal ini **dinonaktifkan** dan membalas `503` — layanan
  tidak menerima penyelesaian hasil lewat jalur internal itu
  sama sekali. Body-nya memakai `winner_id` (0 berarti seri,
  seperti jalur peserta), `replay_hash` yang **wajib berformat
  SHA-256 hex lowercase 64 karakter** (tepat 64 karakter
  heksadesimal `[0-9a-f]{64}`, bentuk yang dihasilkan
  `BackendReporter.sha256_hex()` di sisi Godot) — sprint rantai
  bukti menggantikan aturan lama yang memperlakukan hash sebagai
  string bebas — dan, sejak sprint binding assignment, dua field
  wajib tambahan: `config_version` sesi yang menandatangani hasil
  dan `replay_signature`. `replay_signature` adalah HMAC atas
  tuple persis `(match_id|winner|replay_hash|config_version)`
  dengan kunci token server (`GODOT_SERVER_TOKEN`), dalam bentuk
  hex lowercase 64 karakter; `winner` pada tuple adalah nilai
  `winner_id` yang dikirim pada body yang sama. Backend
  menghitung ulang HMAC atas tuple yang diterima dan hanya
  merekam hasil server bila tanda tangan itu cocok (sejak
  gerbang dua fase, pemeriksaan ini adalah gerbang fase
  perekaman `pending_verification` di store; penyelesaian akhir
  `finished`/Elo adalah fase kedua sesudah atestasi — lihat
  butir verify di bawah); field yang
  hilang atau berformat salah ditolak sebagai kesalahan validasi,
  tanda tangan yang tidak cocok ditolak sebagai tidak valid, dan
  dalam kedua kasus match tidak diselesaikan lewat jalur internal. Hash yang tidak
  memenuhi format itu juga ditolak dan match tidak diselesaikan
  lewat jalur internal. Pada sprint per-instance, body hasil
  internal juga membawa `replay_json` — string rekaman format v2 yang
  di-hash untuk `replay_hash` itu — dan store menyimpannya pada
  kolom `matches.replay_json` dalam penyelesaian yang sama.
  Sprint orkestrasi (tim-orchestrated-proof, ADR 0003) kini
  memperketatnya: `replay_json` pada internal result untuk hasil
  `dedicated_server` **wajib non-kosong** (bukan lagi opsional;
  kosong ditolak 400 dan match tidak diselesaikan), dan sesudah
  HMAC lolos backend memverifikasi isi replay pada taraf hash —
  `SHA-256(replay_json persis) == replay_hash` — sebelum
  merekam hasil server pada fase pertama (hash tidak cocok juga
  ditolak 400 dan match tidak direkam lewat jalur internal).
  `replay_json` tetap tidak ikut dalam pesan HMAC, dan backend
  tetap tidak memutar ulang replay; pemeriksaan itu hanya mengikat
  hash yang ditandatangani ke isi string yang diterima.
- Berbeda dari `POST /api/v1/matches/{id}/result` yang mencatat
  laporan peserta dan menunggu konfirmasi dua pihak, jalur
  internal pada alur satu fase sebelumnya menyelesaikan match
  secara langsung; sejak gerbang verifikasi dua fase, jalur
  internal **merekam** hasil server pada fase pertama melewati
  konfirmasi dua pihak (tanpa Elo), dan penyelesaian akhirnya
  memakai semantik penyelesaian yang sama (Elo `K=32` dan
  `ranking_history` untuk ranked, statistik W/L/D, status
  `finished`) hanya pada fase kedua sesudah atestasi verifier
  (lihat butir verify di bawah). Dalam perekaman fase pertama
  backend menyimpan `result_source = 'dedicated_server'`,
  `replay_hash` terformat yang dikirim pemanggil, dan
  `replay_signature` yang lolos verifikasi HMAC di atas pada
  kolom `matches.replay_signature`. Diskusi
  konsistensi `result_source` yang perlu dijaga: label
  `dedicated_server` pada jalur internal kini **selalu** disertai
  `replay_hash` berformat SHA-256 hex 64 karakter — tidak ada lagi
  kasus hash kosong yang disimpan `NULL` pada jalur ini; jalur
  peserta biasa tetap `result_source = 'participants'` dengan
  `replay_hash = NULL` dan `replay_signature = NULL` (rincian kolom
  di `docs/12-DATABASE.md`). Dengan kata lain, pasangan nilai
  (`dedicated_server` + hash + tanda tangan) dan (`participants` +
  `NULL`) adalah dua semantik penyelesaian yang berbeda dan tidak
  boleh dicampur dalam dokumentasi. Pada per-instance, pasangan
  jalur internal itu diperluas dengan isi `replay_json` pada kolom
  `matches.replay_json` (jalur peserta tetap `NULL` untuk kolom
  tersebut).
- Jalur ini adalah **jalur integritas hasil target**: hasil resmi
  ditujukan untuk berasal dari server pertandingan yang
  authoritative, bukan dari laporan sepihak peserta.
  Batas jujurnya harus dibaca bersama `docs/06-MULTIPLAYER.md`:
  backend Go tetap tidak mensimulasikan bola dan pada sprint ini
  tidak membuktikan bahwa isi yang diterima adalah replay yang
  benar-benar dimainkan. Sejak sprint binding assignment,
  `replay_signature` memang ditandatangani dan diverifikasi
  backend atas tuple hasil, tetapi tanda tangan itu hanya
  mengikat tuple yang dikirimkan. Sprint orkestrasi menambahkan
  ikatan taraf hash: backend memeriksa bahwa hash yang diterima
  cocok dengan string `replay_json` yang diterima — backend tetap
  tidak membaca berkas replay server, tidak memutar ulang replay,
  dan tidak membuktikan bahwa string itu adalah rekaman
  pertandingan tertentu.
  Jadi endpoint ini menyediakan sisi backend dari jalur tersebut,
  bukan klaim anti-cheat yang sudah selesai. Verifier replay
  mandiri sprint per-instance (format v2 saja,
  hash atas string `replay_json` persis, tanda tangan diverifikasi)
  juga bukan syarat wajib sebelum hasil diterima backend pada
  keputusan ini — backend memverifikasi HMAC dan ikatan hash isi
  replay, bukan putar ulang/verifikasi bukti penuh. Pada sprint
  orkestrasi verifier Godot tetap merupakan
  gerbang bukti terpisah: salinan replay server yang disimpan di
  backend (`matches.replay_json`) hanya terverifikasi isinya oleh
  verifier terpisah itu (dengan domain winner backend untuk
  tanda tangan bila `backend_winner_id` diteruskan), dan batas
  tanda tangan per-instance/subkunci tetap terbuka — tanda tangan
  masih memakai shared secret yang sama dengan token server.
  Keputusan gerbang verifikasi sprint ini mengubah kedudukan
  verifier itu dari pemeriksaan terpisah sesudah hasil diterima
  menjadi gerbang fase kedua sebelum penyelesaian akhir, dengan
  pemeriksaan manifest config tambahan di verifier; batas-batas
  di butir ini tetap berlaku untuk penilaian asal-usulnya karena
  atestasi sprint ini adalah self-attestation prototype (butir
  berikutnya).
- **Endpoint verifikasi gerbang dua fase:**
  `POST /internal/matches/{id}/verify` adalah endpoint internal
  untuk atestasi verifier atas hasil `dedicated_server` yang
  sudah direkam pada fase pertama. Body-nya membawa `verdict` dan
  `verifier_instance_id` (persis kontrak yang dikirim
  `BackendReporter.attest_verification_async` di sisi Godot,
  dengan header `X-Server-Token` yang sama): `verdict = verified`
  menyatakan verifier sudah memeriksa putar ulang replay,
  manifest config
  (`config_version -> sidik jari(physics_config)`), dan tanda
  tangan hasil, sedangkan `verdict = rejected` menyatakan
  pemeriksaan itu gagal; `verifier_instance_id` mengidentifikasi
  instance yang memberi atestasi. Handler-nya memakai pola
  pengamanan endpoint internal yang sama (`X-Server-Token`
  terhadap `GODOT_SERVER_TOKEN`, tanpa Bearer pemain; env kosong
  503, token salah 401): `verdict` selain
  `verified`/`rejected` dan `verifier_instance_id` yang kosong
  (sesudah trim) atau lebih dari 64 karakter ditolak 400, match
  yang tidak ada membalas 404, dan match yang tidak sedang
  `pending_verification` membalas 409; kedua verdict yang sah
  membalas 200 dengan match hasil fase kedua. Handler hanya
  memvalidasi bentuk atestasi itu lalu memanggil store —
  `verifier_instance_id` divalidasi tetapi tidak disimpan store,
  dan backend tetap tidak mensimulasikan/memutar ulang replay
  di jalur ini. Semantik dua fasenya di store:
  laporan server pada `POST /internal/matches/{id}/result`
  hanya merekam hasil sebagai `pending_verification` pada
  `status` dan `verification_status` (pemenang versi server pada
  `server_winner_id`, `0` untuk seri; `winner_id` publik terisi
  untuk pemenang non-seri) tanpa menerapkan Elo/statistik dan
  tanpa mengubah status menjadi `finished`; sesudah itu atestasi
  `verified` menyelesaikan match menjadi `finished` dengan
  semantik penyelesaian yang sama (Elo `K=32` dan
  `ranking_history` untuk ranked, statistik W/L/D) dari pemenang
  versi server tersebut, sedangkan atestasi `rejected` mengubah
  status menjadi `rejected_verification` tanpa menyelesaikan
  match dan tanpa menerapkan Elo/statistik itu.
  **Peserta biasa tidak dapat menyelesaikan match yang sudah
  dilaporkan server:** di store, laporan peserta atas match
  berstatus `pending_verification`/`rejected_verification`
  ditolak (`ErrVerificationPending` di store, dipetakan handler
  peserta menjadi 409 "Hasil server menunggu verifikasi
  replay.") sehingga tidak dapat menyelesaikan atau menimpa
  hasil server itu. Pada cakupan
  sprint ini atestasi dilakukan proses server yang sama yang
  memainkan pertandingan (**self-attestation prototype**): bila
  env `OPENCUE_VERIFY_AFTER_REPORT` disetel pada dedicated
  server mode binding, proses itu menjalankan pemeriksaan lokal
  `MatchRecorder.verify_replay_text` atas replay yang dilaporkan
  lalu mengirim verdict-nya (`verified` hanya bila lolos, selain
  itu `rejected` — penolakan pun diatestasikan agar backend
  mencatatnya) dengan `verifier_instance_id` dari env
  `OPENCUE_INSTANCE_ID` (kosong menjadi `server-self-verify-1`);
  tanpa env verify itu server tidak mengatestasi dan match tetap
  menunggu di `pending_verification`. Karena produsen dan
  pengatestasi adalah proses yang sama, atestasi prototype ini
  menandai instance proses server itu sendiri, bukan verifier
  independen; verifier proses terpisah adalah gerbang berikutnya
  (ADR 0003). **Status bacaan terakhir sesi dokumentasi ini:**
  store dua fase, handler/route verify backend, gerbang
  manifest recorder, producer atestasi Godot, dan harness
  orkestrasi serta server-proof yang mensyaratkan `finished` +
  `verification_status = verified` sudah teramati di kode.
  Bagian ini tidak mengklaim hasil pengujian apa pun; hasil
  verifikasi dinyatakan oleh pemimpin tim.

Kelompok rancangan berikut **BELUM diimplementasikan**:

```text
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

## Status recorder replay sprint ini

Recorder replay (`MatchRecorder`, di domain game/server — bukan
backend Go) kini pada format `opencue-replay` versi 2:

- Setiap aksi sukses dicatat sebagai entri `actions`: tembakan
  dicatat sebagai `{"type": "shot", "canonical": ...}` dari
  `canonical_shot` yang benar-benar dipukul sesi, dan penempatan
  bola cue saat ball-in-hand dicatat sebagai
  `{"type": "place", "pos": [x, y]}`. Tanpa aksi `place`, replay
  pertandingan yang memuat foul + ball-in-hand akan berhenti di
  sesi replay karena tembakan berikutnya ditolak saat
  ball-in-hand masih tertunda.
- Rekaman v2 menyimpan `physics_config` penuh milik sesi (seluruh
  field `PhysicsConfig` yang dibekukan sesi per pertandingan),
  bukan hanya `config_version`. Rekaman format versi 1 lama
  (`shots` canonical langsung, tanpa `physics_config`) tetap
  dapat diputar ulang oleh `replay()` dengan `PhysicsConfig`
  default.
- Recorder terintegrasi ke dedicated server loopback: sesi server
  menembak dan menempatkan bola lewat recorder, dan setiap hasil
  tembakan prototype (`shot_result`) disiarkan dengan
  `replay_json` berisi serialisasi rekaman terkini. Klien
  multiplayer loopback menjaga `replay_json` terakhir dan
  menyimpannya ke `user://replays/last_match.json` saat
  pertandingan selesai (rincian di `docs/06-MULTIPLAYER.md`).
- Producer Godot untuk endpoint internal kini ada (sprint rantai
  bukti): `BackendReporter` terhubung dari `server_main` saat
  *game over* dan, bila `match_id` backend terkonfigurasi lewat env
  `OPENCUE_BACKEND_MATCH_ID`, mengirim hasil beserta hash SHA-256
  atas `replay_json` kanonik recorder server — string yang sama
  persis yang dihasilkan recorder untuk rekaman itu — ke endpoint
  internal di atas. Bila env itu tidak terkonfigurasi, tidak ada
  laporan ke backend dan perilaku lama tetap berlaku. Binding lewat
  env itu masih prototype loopback, bukan pengikatan sesi-akun,
  dan uji rantai bukti sprint ini memakai probe reporter dengan
  rekaman sesi lokalnya sendiri — belum ada pertandingan sungguhan
  yang dibuktikan laporannya oleh uji itu (rincian di
  `docs/06-MULTIPLAYER.md` dan ADR 0003).
- Recorder playable lokal **belum terintegrasi**; integrasi sprint
  ini adalah jalur server loopback dan klien multiplayer-nya.
- Pada sprint binding assignment, jalur producer di atas diperketat
  untuk mode assignment: peserta dan token gabung tidak lagi hanya
  datang dari pemetaan env manual — dedicated server mengambil
  assignment record lewat `GET /internal/matches/{id}/assignment`,
  replay server ditulis persisten ke berkas pada game over
  (direktori env `OPENCUE_REPLAY_DIR`, default
  `user://replays/server` bila env itu kosong, disertai berkas
  `.sig` berisi tanda tangan hasil), dan laporan internal wajib
  membawa `replay_signature` atas
  `(match_id|winner|replay_hash|config_version)`. Batasnya tetap
  sama: binding ini masih satu server loopback (bukan assignment
  per-instance dengan peluncuran server per match), token gabung
  mentah assignment masih tersimpan di basis data prototype, dan
  token lobby reconnect tetap dapat ditebak (lihat ADR 0003).
- Pada sprint per-instance, dedicated server satu-proses-per-match
  menulis replay persisten tiap tembakan sukses disertai berkas
  `.sig` (sudah teramati di `server_main` pada pembacaan terakhir),
  laporan internalnya membawa `replay_json` untuk disimpan backend
  pada kolom `matches.replay_json` dan disediakan lewat
  `GET /internal/matches/{id}/replay`.
  Batasnya sama seperti di atas: tanda tangan memakai shared secret
  yang sama dengan token server, belum ada orchestrator multi-match,
  dan verifier mandiri belum menjadi syarat wajib penerimaan backend
  (lihat ADR 0003).
- Pada sprint orkestrasi (tim-orchestrated-proof), `replay_json`
  kini **wajib non-kosong** untuk hasil `dedicated_server` dan
  handler hasil internal memverifikasi
  `SHA-256(replay_json persis) == replay_hash` sesudah HMAC
  (kosong atau tidak cocok ditolak, match tidak diselesaikan;
  lihat ADR 0003). Batasnya tetap: tanda tangan per-instance/
  subkunci belum ada, orkestrasi multi-match belum ada, dan isi
  salinan replay di backend hanya terverifikasi penuh oleh
  verifier Godot terpisah.
- Isi replay **belum terverifikasi penuh backend** (siapa pun
  dapat memfabrikasi JSON yang konsisten), sehingga belum menjadi
  bukti anti-cheat — batasan yang sama berlaku bagi `replay_hash`
  dan `replay_signature` pada endpoint internal di atas:
  pemeriksaan hash mengikat hash yang ditandatangani ke string
  `replay_json` yang diterima dan tanda tangan hanya mengikat
  tuple hasil, tetapi keduanya tidak membuktikan bahwa string itu
  adalah rekaman pertandingan tertentu dan bukan putar ulang
  replay. Bagian ini tidak mengklaim hasil pengujian apa pun;
  verifikasi dinyatakan oleh pemimpin tim.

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
