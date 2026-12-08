# backend/ — Backend OpenCue Phase 6

**Status: domain Phase 6 terimplementasi sebagai modular monolith Go**
(auth, profil, match, matchmaking, ranking Elo, riwayat rating) dengan
penyimpanan PostgreSQL atau memori. Batas jujur sprint ini dirinci di
bagian **Keterbatasan** dan **BELUM TERVERIFIKASI** di bawah — bacalah
sebelum menganggap layanan ini siap produksi.

Acuan rancangan yang tidak berubah:

- Modular monolith dengan domain terpisah secara logis (bukan
  microservices yang rumit) — `docs/07-BACKEND.md`.
- Multiplayer kompetitif server-authoritative: client hanya mengirim
  parameter tembakan, server memvalidasi dan mensimulasikan —
  `docs/06-MULTIPLAYER.md`. Backend Go ini **tidak** mensimulasikan bola;
  simulasi adalah domain dedicated server Godot yang terpisah.
- Setiap endpoint memiliki autentikasi (selain register/login/healthz/
  readyz), otorisasi kepesertaan untuk result match, validasi input,
  rate limiting in-memory per proses, logging tanpa body, dan versioning
  `/api/v1`. Error selalu `{"error":{"code":string,"message":string}}`.

## Domain yang terimplementasi

| Endpoint | Fungsi |
| --- | --- |
| `POST /api/v1/auth/register` | Registrasi (bcrypt), 201 + token + player. Duplikat email/username → 409. |
| `POST /api/v1/auth/login` | Login, 200 + token + player. Gagal → 401 pesan generik `Email atau kata sandi salah.` |
| `GET /api/v1/players/me` | Profil pemanggil. |
| `PATCH /api/v1/players/me` | Ubah `display_name` (maks. 40 karakter). |
| `GET /api/v1/players/{id}` | Profil publik pemain. |
| `GET /api/v1/players/{id}/matches` | Match pemain itu, terbaru dulu, maks. 50. |
| `POST /api/v1/matches` | Buat match `pending` (`ranked`/`casual`), player1 = pemanggil. |
| `POST /api/v1/matches/{id}/result` | Laporkan hasil (hanya peserta; `winner_id: 0` = seri). Ranked: Elo K=32 + `ranking_history` secara transaksional, balasan memuat `elo_changes`. Casual: hanya statistik W/L/D. Match selesai tidak bisa dilaporkan ulang (409), dan match yang hasil dedicated server-nya menunggu verifikasi (`pending_verification`/`rejected_verification`) juga ditolak 409. Penyelesaian jalur peserta menandai `verification_status="participant_confirmed"`. |
| `POST /api/v1/matchmaking/queue` | Bergabung ke antrean mode; pairing langsung ke pemain antre terdekat rating, tepat satu match dibuat. Idempoten. |
| `GET /api/v1/matchmaking/status` | Status antrean/pairing pemanggil (`queued`/`matched`, `match_id`, `position`). |
| `DELETE /api/v1/matchmaking/queue` | Keluar antrean. Match yang sudah dibuat tetap ada. |
| `GET /api/v1/rankings?limit=10` | Papan peringkat: rating desc, wins desc, id asc. Limit clamp 1..50. |
| `POST /api/v1/friends/requests` | Kirim permintaan pertemanan `{"addressee_id": …}` → 201 pending. Diri sendiri → 400; addressee tak ada → 404; pasangan sudah ada barisnya (termasuk declined) → 409. |
| `GET /api/v1/friends/requests` | Permintaan masuk pemanggil yang masih `pending`: `{"requests":[…]}`. |
| `POST /api/v1/friends/requests/{id}/accept` | Hanya addressee; `pending → accepted`. Non-addressee → 403; sudah ditanggapi → 409. |
| `POST /api/v1/friends/requests/{id}/decline` | Hanya addressee; `pending → declined` (baris dipertahankan, lihat seksi Friends). Non-addressee → 403; sudah ditanggapi → 409. |
| `GET /api/v1/friends` | Teman `accepted` pemanggil sebagai profil publik **tanpa email**: `{"friends":[PublicPlayer…]}`. |
| `DELETE /api/v1/friends/{player_id}` | Hapus relasi `accepted` dengan pemain itu → `{"status":"removed"}`. Tidak ada `accepted` → 404. |
| `POST /api/v1/matches/{id}/assignment` | **Hanya peserta.** Membuat assignment match bila belum ada atau mengembalikan yang ada — selalu 200, idempoten. Balasan hanya memuat `join_token` milik pemanggil. Match selesai → 409. |
| `GET /api/v1/matches/{id}/assignment` | **Hanya peserta.** Mengembalikan assignment yang sudah dibuat lewat POST (404 bila belum dibuat), dengan `join_token` milik pemanggil saja. |
| `POST /internal/matches/{id}/result` | **Khusus server**, di luar `/api/v1`, tanpa Bearer pemain: header `X-Server-Token` (env `GODOT_SERVER_TOKEN`, juga kunci HMAC). Body wajib `winner_id` + `replay_hash` (64-hex) + `config_version` (>= 1) + `replay_signature` (HMAC-SHA256 64-hex atas `"<id>\|<winner>\|<hash>\|<config>"`, tidak berubah dan tidak mencakup `replay_json`) + `replay_json` non-kosong (maks. 1.000.000 karakter; SHA-256 isinya wajib sama dengan `replay_hash`). Hasil hanya **direkam** (fase pertama dua fase) dengan `status`/`verification_status="pending_verification"`, `result_source="dedicated_server"`, `server_winner_id` internal, dan bukti replay dalam satu transaksi — **Elo belum diterapkan** (`elo_changes` null pada balasan 200). Env kosong → 503 `disabled`; token/signature salah → 401; `replay_json` terlalu panjang/tidak cocok hash → 400; match bukan `pending` → 409. |
| `POST /internal/matches/{id}/verify` | **Khusus server** (`X-Server-Token`, pola auth internal yang sama; env kosong → 503, token salah → 401): keputusan verifikator atas hasil yang direkam `pending_verification`. Body wajib `{"verdict":"verified"|"rejected","verifier_instance_id":<string 1..64>}` (verdict lain atau instance kosong/>64 → 400; instance hanya divalidasi bentuknya, tidak disimpan). `verified` menerapkan Elo/statistik/riwayat (200 `finished`/`verified` + `elo_changes` ranked); `rejected` menandai `rejected_verification`/`rejected` tanpa Elo (200). Bukan `pending_verification` → 409 `Pertandingan tidak sedang menunggu verifikasi.`; match tak ada → 404. |
| `GET /internal/matches/{id}/assignment` | **Khusus server** (`X-Server-Token`): assignment match sebagai `token_hash_player1/2` (SHA-256 hex token, bukan token mentah). Belum dibuat → 404. Env kosong → 503; token salah → 401. |
| `GET /internal/matches/{id}/replay` | **Khusus server** (`X-Server-Token`, pola auth internal yang sama: env kosong → 503, token salah → 401): mengembalikan `{"match_id","winner_id","replay_hash","replay_signature","config_version","replay_json"}` dari hasil internal tersimpan. Ini satu-satunya respons yang memuat `replay_json` (`Match.ReplayJSON`/`ConfigVersion` bertag `json:"-"`, tidak muncul pada respons match biasa/daftar). Replay juga tersedia saat match masih `pending_verification` (sesudah perekaman internal, sebelum verify) agar verifikator dapat memeriksanya lebih dulu. Match tak ada → 404 `Pertandingan tidak ditemukan.`; `replay_json` NULL (jalur peserta, hasil internal tanpa replay, atau masih pending) → 404 `Replay belum tersimpan untuk pertandingan ini.` |
| `GET /healthz`, `GET /readyz` | Liveness selalu ok; readiness me-Ping PostgreSQL bila `DATABASE_URL` terisi (401/503 sesuai bentuk error standar). |

### Friends

Relasi disimpan di tabel `friendships` dengan `pair_key` unik
`"<minID>:<maxID>"` kedua pemain, sehingga pasangan yang sama tidak
dapat memiliki dua baris dari arah mana pun. Status hanya bergerak
`pending → accepted|declined`, dan hanya addressee yang boleh
menanggapi.

Keputusan anti-spam yang disengaja: baris **declined dipertahankan**.
Karena `pair_key`-nya unik dan tetap ada, permintaan baru untuk
pasangan yang sama — dari arah mana pun — ditolak 409. Tidak ada
jalur membuka kembali request declined pada sprint ini. Sebaliknya,
unfriend atas relasi `accepted` menghapus barisnya, sehingga pasangan
itu dapat saling mengirim permintaan baru sesudahnya.

### Endpoint internal hasil server (`POST /internal/matches/{id}/result`)

Jalur ini adalah satu-satunya jalur hasil selain laporan peserta:
dedicated server Godot mengirim `{"winner_id": …, "replay_hash": …,
"config_version": …, "replay_signature": …, "replay_json": …}`
(`replay_json` wajib non-kosong; `winner_id: 0` = seri; `replay_hash` wajib
SHA-256 hex lowercase tepat 64 karakter; `config_version` wajib
integer >= 1; `replay_signature` wajib HMAC-SHA256 hex lowercase 64
karakter dengan kunci byte `GODOT_SERVER_TOKEN` atas pesan
`"<matchID>|<winnerID>|<replayHash>|<configVersion>"`).
Urutan validasi: token header (503/401) → parse body → `winner_id`
nil (400) → format `replay_hash` (400) → format
`config_version`/`replay_signature` (400) → panjang `replay_json`
(maks. 1.000.000 karakter; lebih → 400 `replay_json melebihi batas
ukuran.`) → verifikasi HMAC constant-time (`hmac.Equal` atas byte
mentah hasil hex-decode; salah → 401 dengan pesan generik `Tanda
tangan hasil tidak valid.`) → store finish. Verifikasi HMAC **tidak
berubah** oleh penambahan `replay_json`: pesannya tetap persis
`(match|winner|hash|config)` dan `replay_json` tidak ikut di
dalamnya. Body endpoint ini dibaca dengan batas khusus 8 MiB (bukan
batas umum 1 MiB) agar `replay_json` yang sah sampai 1.000.000
karakter tetap terbaca dalam bentuk JSON ter-escape-nya; token
server sudah diverifikasi sebelum body dibaca.
`replay_json` wajib disertakan non-kosong untuk hasil
`dedicated_server` dan SHA-256 hex atas string `replay_json` persis
harus sama dengan `replay_hash` yang ditandatangani (kosong atau
tidak cocok → 400 `validation_error` dengan match tetap `pending`),
diperiksa sesudah verifikasi HMAC dan sebelum store finish — backend
tetap tidak memutar ulang replay, hanya mengikat hash ke isi.
Hasil hanya **direkam** lewat `FinishMatchFromServer` — melewati
konfirmasi dua pihak karena sumbernya server pertandingan — sebagai
fase pertama dua fase: dalam satu transaksi perekaman store hanya
boleh dari status `pending` (selain itu 409) dan menyetel
`status`/`verification_status="pending_verification"`,
`result_source="dedicated_server"`, `winner_id` (null untuk seri),
`server_winner_id` internal (= winner yang dilaporkan, 0 untuk seri;
tidak pernah terekspos pada respons), `replay_hash`,
`replay_signature`, `config_version` (kolom `matches.config_version`),
dan `replay_json` (kolom `matches.replay_json`). **Elo, statistik,
dan `ranking_history` tidak diterapkan pada fase ini** — balasan 200
selalu `elo_changes` null — dan baru diterapkan pada fase kedua
`POST /internal/matches/{id}/verify` (lihat seksi berikutnya).
Jalur peserta biasa memakai
`result_source="participants"` (default kolom) dengan `replay_hash`,
`replay_signature`, `config_version`, dan `replay_json` null;
`result_source`/`replay_hash`/`replay_signature` selalu muncul pada
respons match, sedangkan `config_version` dan `replay_json` tidak
pernah muncul pada respons match biasa (keduanya `json:"-"` pada
struct `Match`). Match yang statusnya bukan `pending` (termasuk yang
sudah `pending_verification`) ditolak 409, winner bukan peserta 400.
Selama `pending_verification`/`rejected_verification`, laporan
peserta lewat `POST /api/v1/matches/{id}/result` juga ditolak 409
(`Hasil server menunggu verifikasi replay.`) agar hasil server tidak
dapat ditimpa peserta.

Backend tidak mensimulasikan bola dan tidak memverifikasi isi replay
secara penuh: `replay_hash` disimpan apa adanya sebagai penanda
bukti dari server pertandingan, dan `replay_json` disimpan apa
adanya agar dapat diverifikasi kemudian. Backend hanya memeriksa
pada taraf string bahwa SHA-256 atas `replay_json` persis sama
dengan `replay_hash` yang ditandatangani (sesudah HMAC) — ia tidak
memutar ulang replay dan tidak membuktikan isi rekaman itu milik
pertandingan tersebut; pemeriksaan bukti penuh tetap tugas
verifikator eksternal (lihat ADR 0003). Tanda tangan HMAC hanya
membuktikan pengirim memegang shared secret dan mengikat (match,
winner, hash, config) satu sama lain — ia **bukan** bukti bahwa hash
itu benar-benar hash rekaman pertandingan tersebut (siapa pun
pemegang token dapat menandatangani hash arbitrer; lihat
Keterbatasan).

### Verifikasi hasil server (`POST /internal/matches/{id}/verify`)

Fase kedua penyelesaian dua fase. Khusus pemegang `X-Server-Token`
(pola auth internal yang sama persis: env kosong → 503 `disabled`,
token salah → 401). Body wajib
`{"verdict": "verified" | "rejected", "verifier_instance_id": "<1..64 karakter>"}`:
verdict lain → 400 `verdict harus 'verified' atau 'rejected'.`;
instance kosong atau lebih dari 64 karakter → 400. Instance hanya
divalidasi bentuknya dan **tidak disimpan** pada sprint ini.

- `verified` → store menerapkan penyelesaian yang sama persis
  dengan `FinishMatch` jalur peserta lama (Elo ranked K=32,
  statistik W/L/D, dua baris `ranking_history` untuk ranked) memakai
  winner dari kolom internal `server_winner_id` (0 = seri, karena
  `winner_id` publik bernilai null untuk seri), lalu menandai
  `status="finished"`, `verification_status="verified"`. Balasan
  200 match selesai beserta `elo_changes` ranked.
- `rejected` → `status="rejected_verification"`,
  `verification_status="rejected"`; Elo **tidak pernah** diterapkan.
  Balasan 200 match rejected itu (`elo_changes` null).
- Match yang statusnya bukan `pending_verification` (termasuk
  `pending` biasa, sudah `finished`, atau sudah diputus) → 409
  `Pertandingan tidak sedang menunggu verifikasi.` Match tak ada → 404.

Alur lengkapnya: lapor internal (direkam `pending_verification`,
rating belum berubah) → verifikator membaca `replay_json` lewat
`GET /internal/matches/{id}/replay` → verify `verified`/`rejected`.
Backend sendiri tetap tidak memutar ulang replay dan tidak
memutuskan benar/salahnya isi rekaman; keputusan `verified` adalah
keputusan verifikator eksternal pemegang token server.

### Replay internal (`GET /internal/matches/{id}/replay`)

Khusus pemegang `X-Server-Token` (pola auth internal yang sama:
env kosong → 503 `disabled`, token salah → 401). Balasan 200:
`{"match_id","winner_id","replay_hash","replay_signature","config_version","replay_json"}`
dengan `winner_id` null bila seri dan `config_version` integer
tersimpan dari body hasil internal (nilai 1 hanya fallback baris
lama tanpa kolom terisi). Replay ini juga tersedia saat match masih
`pending_verification` agar verifikator dapat memeriksanya sebelum
memanggil verify. Match tak ada → 404 `Pertandingan tidak
ditemukan.`; match yang `replay_json`-nya NULL — selesai lewat jalur
peserta (`ReportResult`/`FinishMatch` mengeset NULL), hasil internal
tanpa `replay_json`, atau masih pending — → 404 `Replay belum
tersimpan untuk pertandingan ini.` Endpoint ini satu-satunya tempat
`replay_json` terekspos: respons match biasa dan daftar match tidak
pernah memuatnya.

### Assignment match (pengikatan sesi Godot)

Satu match `pending` dapat diikatkan ke sesi dedicated server Godot
lewat assignment (`match_assignments`, satu baris per match): dua
token join acak 32 byte hex (64 karakter), berbeda per pemain,
kedaluwarsa 1 jam sejak dibuat (`DurasiBerlakuAssignment`).

- `POST /api/v1/matches/{id}/assignment` (Bearer, hanya peserta):
  membuat assignment bila belum ada, mengembalikan yang ada bila
  sudah ada; **selalu 200** pada kedua kasus (idempoten — POST ulang
  mengembalikan token yang sama). Balasan:
  `{"match_id","player1_id","player2_id","mode","join_token","expires_at"}`
  dengan `join_token` **hanya milik pemanggil** dan `expires_at`
  RFC3339. Match selesai → 409.
- `GET /api/v1/matches/{id}/assignment` (Bearer, hanya peserta):
  hanya mengembalikan assignment yang sudah dibuat lewat POST;
  bila belum dibuat → 404. Bentuk balasan sama dengan POST.
- `GET /internal/matches/{id}/assignment` (`X-Server-Token`, pola
  auth internal yang sama: env kosong 503, token salah 401):
  `{"match_id","player1_id","player2_id","mode","token_hash_player1","token_hash_player2","expires_at"}`
  dengan tiap hash = SHA-256 hex dari token mentah. Belum dibuat → 404.

Non-peserta pada kedua endpoint peserta → 403; match tak ada → 404.

Kontrak rinci (skema Player/Match/Assignment/InternalAssignment/Error, securityScheme Bearer): lihat
`api/openapi.yaml`.

## Struktur

```text
backend/
├── go.mod / go.sum          Dependensi HANYA: jackc/pgx/v5 (driver stdlib) + golang.org/x/crypto/bcrypt
├── cmd/api/main.go          Server + routing mux stdlib Go 1.22, pemilihan store dari DATABASE_URL
├── internal/
│   ├── httputil/            Error JSON, decode body, konteks auth, logging, rate limiter
│   ├── auth/                Bcrypt, token HS256 buatan sendiri, middleware Bearer, register/login
│   ├── players/             Profil diri/publik dan daftar match pemain
│   ├── matches/             Buat match + lapor hasil peserta + hasil internal server + assignment sesi (Elo diterapkan store secara transaksional)
│   ├── friends/             Permintaan pertemanan, tanggapan addressee, daftar teman, unfriend
│   ├── ranking/elo.go       Matematika Elo K=32 murni (tanpa I/O)
│   ├── rankings/            Handler papan peringkat (GET /rankings)
│   ├── matchmaking/         Antrean in-memory per proses + pairing terdekat rating
│   └── store/               Interface Store + MemoryStore + PostgresStore (semua query terparameterisasi)
│       ├── migrate.go     DDL CREATE TABLE IF NOT EXISTS saat startup
│       └── postgres_integration_test.go  Tes integrasi PG (skip tanpa TEST_DATABASE_URL)
├── api/openapi.yaml         Kontrak v1 lengkap
├── Dockerfile               Multi-stage golang:1.22-alpine -> distroless/static
└── docker-compose.yml       api (DATABASE_URL ke postgres) + postgres + redis (redis belum dipakai kode)
```

Skema database (`players`, `matches` — termasuk `result_source`
default `'participants'`, `verification_status` TEXT default
`'unverified'`, `server_winner_id` BIGINT nullable khusus internal
(winner laporan server, 0 = seri; tidak pernah terekspos pada
respons), `replay_hash`, `replay_signature`,
`config_version` INT, dan `replay_json` TEXT — keduanya terakhir
hanya terekspos lewat endpoint replay internal, tidak pada respons
match biasa —, `match_assignments`, `friendships`,
`ranking_history`) dibuat idempoten
saat startup bila `DATABASE_URL` terisi. `FinishMatch` pada PostgresStore
berjalan dalam satu transaksi: kunci baris match dan kedua pemain
(`FOR UPDATE`, urutan ID naik), hitung Elo dari rating terkunci, perbarui
rating + statistik W/L/D, sisipkan dua baris `ranking_history` (ranked),
tandai match `finished`, commit. MemoryStore meniru semantik yang sama
dengan satu mutex tulis penuh. Jalur dedicated server dua fase:
`FinishMatchFromServer` hanya merekam `pending_verification` (+
bukti replay) dalam satu transaksi, dan
`ApplyServerVerification` pada transaksi terpisah menerapkan
penyelesaian yang sama persis dengan `FinishMatch` di atas
(`finished`/`verified`) atau menolaknya
(`rejected_verification`/`rejected`, tanpa Elo).

## Konfigurasi lingkungan

| Variabel | Makna | Default |
| --- | --- | --- |
| `PORT` | Port dengar HTTP | `8080` |
| `DATABASE_URL` | DSN PostgreSQL, mis. `postgres://user:pass@host:5432/db?sslmode=disable`. Kosong → store memori per proses | kosong (memori + peringatan keras di log `STORE MEMORI`) |
| `AUTH_SECRET` | Secret penandatanganan token HS256. Kosong → server **menolak start**, kecuali `OPENCUE_DEV_MODE=1` khusus development lokal (secret dev terpublikasi) | wajib diisi |
| `GODOT_SERVER_TOKEN` | Shared secret tunggal dedicated server Godot untuk endpoint internal (`POST /internal/matches/{id}/result`, `POST /internal/matches/{id}/verify`, `GET /internal/matches/{id}/assignment`, `GET /internal/matches/{id}/replay`): header `X-Server-Token` dibandingkan constant-time **dan** byte token yang sama menjadi kunci HMAC-SHA256 `replay_signature`. Kosong → endpoint internal nonaktif (503 `disabled`) | kosong (nonaktif) |
| `TEST_DATABASE_URL` | Hanya untuk tes integrasi store; kosong → tes di-skip | kosong |

Jangan pernah menulis rahasia asli ke repositori (`.env` sudah
di-ignore). Kredensial pada `docker-compose.yml` adalah contoh lokal
lewat variabel lingkungan — **tidak boleh dipakai di produksi**.

## Menjalankan

### Jalur Docker Compose (PostgreSQL)

```bash
cd backend
docker compose up --build
curl -i http://localhost:8080/healthz
curl -i http://localhost:8080/readyz
# berhenti:
docker compose down        # tambah -v untuk menghapus data postgres lokal
```

Service `api` mendapat `DATABASE_URL` ke service `postgres` dan menunggu
postgres sehat sebelum mulai. Service `redis` ada sebagai prasyarat
infrastruktur, tetapi **kode sprint ini belum memakainya** (antrean masih
in-memory); `api` tetap menunggunya sehat lewat `depends_on`.

### Jalur Go langsung (store memori)

Prasyarat: toolchain Go 1.22 (sesuai `go.mod`). Di host tugas ini `go`
tidak terpasang, jadi pada sprint ini jalur Go langsung **belum
dijalankan** di host — semua verifikasi dilakukan lewat container
`golang:1.22-alpine` (lihat Perintah verifikasi). Di mesin bertolchain:

```bash
cd backend
go run ./cmd/api                      # tanpa DATABASE_URL -> STORE MEMORI
curl -i http://localhost:8080/healthz
```

Untuk memakai PostgreSQL tanpa Compose, setel `DATABASE_URL` dan
`AUTH_SECRET` lalu jalankan perintah yang sama.

### Contoh alur API (curl)

```bash
# register
curl -s -X POST localhost:8080/api/v1/auth/register -H 'Content-Type: application/json' \
  -d '{"email":"andi@contoh.id","password":"rahasia123","username":"andi_1"}'
# pakai token dari balasan untuk memanggil endpoint terproteksi, mis.:
curl -s localhost:8080/api/v1/players/me -H "Authorization: Bearer <token>"
curl -s -X POST localhost:8080/api/v1/matchmaking/queue -H "Authorization: Bearer <token>" \
  -H 'Content-Type: application/json' -d '{"mode":"ranked"}'
```

## Pengujian

### Unit + handler httptest (tanpa database)

```bash
cd backend
docker run --rm -v "$PWD:/src" -w /src golang:1.22-alpine \
  sh -c "go mod tidy && go vet ./... && go test ./..."
```

Hasil sprint ini: `go vet` bersih, seluruh tes lulus (Elo, token
round-trip/rusak/kedaluwarsa, validasi register, hash bcrypt, alur
register→login→me→patch, duplikat 409, tanpa token 401, match ranked
rating ±16 dan replay 409, seri casual, urutan rankings, pairing
matchmaking dua pemain matched dengan `match_id` sama dan pemain ketiga
queued; assignment peserta/internal (token sendiri saja, idempoten,
non-peserta 403, hash internal = SHA-256 token), tanda tangan hasil
internal (benar tersimpan, salah/format-invalid/winner-lain ditolak),
dan replay_json hasil internal (tersimpan lalu terbaca identik lewat
GET replay internal beserta hash/signature/`config_version` cocok,
>1.000.000 karakter → 400, tanpa token → 401, match selesai via
peserta → 404, tidak terekspos pada respons match biasa);
verifikasi dua fase hasil server (lapor internal →
`pending_verification` dengan rating belum berubah dan replay
terbaca via GET replay → verify `verified` menerapkan Elo, verify
`rejected` tidak pernah menerapkan Elo, seri server terverifikasi
lewat `server_winner_id`, verify kedua → 409, laporan peserta dan
laporan internal kedua selama `pending_verification` → 409,
validasi `verdict`/`verifier_instance_id` → 400);
tes integrasi PostgreSQL ter-skip pada run tanpa `TEST_DATABASE_URL`).

### Integration PostgreSQL

`internal/store/postgres_integration_test.go` berjalan tanpa build tag
khusus tetapi **di-skip bila `TEST_DATABASE_URL` kosong**. Ia membuat dua
pemain dan satu match ranked lewat store, menyelesaikannya, membaca balik
rating/riwayat, memverifikasi finish kedua ditolak, lalu menghapus hanya
baris ujinya (email berawalan `test-phase6-<nano-waktu>`; tabel tidak
dihapus).

Cara menjalankan terhadap PostgreSQL dari Compose dengan container Go
(jaringan host menjangkau port postgres yang diterbitkan ke loopback):

```bash
cd backend
docker compose up -d postgres
docker run --rm --network host -v "$PWD:/src" -w /src \
  -e TEST_DATABASE_URL='postgres://opencue:opencue_local_only_change_me@127.0.0.1:5432/opencue?sslmode=disable' \
  golang:1.22-alpine go test ./internal/store/ -run TestPostgresIntegration -v -count=1
docker compose down
```

Pada sprint ini tes integrasi tambahan juga dijalankan terhadap
container `postgres:16-alpine` ephemeral terpisah dan **lulus** (dibuat
hanya untuk verifikasi lalu dihapus; bukan bagian compose). Jalur compose
penuh oleh pemimpin/QA — termasuk menjalankan `api` melawan postgres
compose dan memanggil endpoint lewat HTTP — dinyatakan terpisah dari
sprint ini (lihat BELUM TERVERIFIKASI).

## Keterbatasan (jujur)

- **Antrean matchmaking in-memory per proses.** Hilang saat proses mati;
  pemain di proses/replika lain tidak dapat dipasangkan. **Redis belum
  dipakai sprint ini**, meski service-nya ada di compose dan rancangan
  Redis tetap di `docs/07-BACKEND.md`.
- **Token HS256 buatan sendiri** di `internal/auth/token.go` (tanpa library
  JWT): tanpa refresh token, tanpa revocation/logout, tanpa daftar blokir.
  Verifikator mengunci `alg=HS256`. Umur token 7 hari.
- **Hasil match jalur peserta adalah laporan peserta** (`winner_id` dari
  peserta), bukan bukti replay/simulasi. Backend Go memang tidak
  mensimulasikan bola (domain dedicated server Godot); penipuan oleh
  peserta yang melaporkan hasil fiktif **belum** dicegah pada jalur itu.
  Hanya kepesertaan dan penyelesaian-tunggal (409) yang ditegakkan.
- **Token server adalah shared secret tunggal.** `GODOT_SERVER_TOKEN`
  adalah satu kredensial bersama untuk semua dedicated server: tidak
  ada identitas per-server, tidak ada rotasi token, dan tidak ada
  pencabutan per-server pada sprint ini. Siapa pun yang memegang token
  itu dapat mengirim hasil resmi (`dedicated_server`) untuk match
  mana pun (termasuk menandatangani hash arbitrer secara valid);
  token wajib diperlakukan sebagai rahasia produksi. Rotasi token
  saat ini hanya berarti mengganti env dan restart layanan (semua
  server lama otomatis kehilangan akses, dan tanda tangan hasil lama
  tidak lagi dapat diverifikasi dengan kunci baru).
- **`replay_hash`/`replay_json` tidak diverifikasi backend terhadap
  isi replay secara penuh.** Format `replay_hash` wajib SHA-256 hex 64 karakter dan
  `replay_signature` HMAC-SHA256 kini diverifikasi handler, dan
  `replay_json` disimpan apa adanya (maks. 1.000.000 karakter) untuk
  dapat diperiksa verifikator eksternal lewat GET replay internal.
  Backend hanya mengikat hash ke isi pada taraf string
  (SHA-256 atas `replay_json` harus sama dengan `replay_hash`);
  backend tidak mensimulasikan bola, tidak memutar ulang replay,
  dan tidak membuktikan bahwa isi replay itu milik pertandingan
  tersebut (lihat ADR 0003). Penyimpanan dan pengikatan hash
  bukan verifikasi bukti replay.
- **Hasil server menunggu verifikator eksternal.** Sesudah
  perekaman `pending_verification`, match tidak dapat diselesaikan
  lewat jalur peserta (409) dan Elo belum diterapkan sampai
  pemegang token server memanggil `POST /internal/matches/{id}/verify`.
  Pada sprint ini **belum ada** timeout/kadaluarsa
  `pending_verification`, antrean verifikasi, atau eskalasi;
  match yang tidak pernah diverifikasi akan tertahan pada status itu.
  Keputusan `verified` sepenuhnya bergantung pada pemeriksaan
  verifikator eksternal atas replay — backend sendiri tidak
  memutar ulang replay untuk memutuskannya. `verifier_instance_id`
  hanya divalidasi bentuknya (1..64) dan tidak disimpan.
- **Token join assignment mentah tersimpan di database (prototipe
  loopback).** `match_assignments.join_token_player1/2` menyimpan
  token mentah apa adanya agar endpoint peserta dapat mengembalikan
  token yang sama secara idempoten dan endpoint internal dapat
  menghitung hashnya. Siapa pun yang membaca database/kebocoran DB
  dapat memakai token itu untuk bergabung ke sesi. **Ini hanya aman
  untuk prototipe loopback lokal**; sebelum produksi token harus
  disimpan sebagai hash saja dan diberikan sekali saat pembuatan,
  dengan rotasi/kedaluwarsa yang ditegakkan server. Backend saat ini
  juga tidak menolak token kedaluwarsa pada pembacaan assignment —
  `expires_at` dicatat untuk ditampilkan/ditegakkan dedicated server.
- **Friends: declined memblokir permanen pasangan itu.** Baris declined
  dipertahankan agar spam ulang tertolak 409 (lihat seksi Friends);
  konsekuensinya pasangan yang pernah menolak tidak dapat berteman
  lewat API ini sebelum ada mekanisme reset/kedaluwarsa request,
  yang **belum ada**.
- **Rate limiter kasar per proses per IP** (1200 request/menit, healthz/
  readyz dibebaskan; batas longgar agar polling status matchmaking tidak
  mudah ter-throttle), bukan limiter terdistribusi.
- **Migrasi hanya `CREATE TABLE/INDEX IF NOT EXISTS` saat startup**, bukan
  sistem migrasi berversi; perubahan skema destruktif belum ada jalurnya.
- Tidak ada: password reset, ubah email, inventory/tournament/
  achievement/analytics/moderation (masih rancangan `docs/07-BACKEND.md`),
  WebSocket realtime, backup/restore, dan load test.

## BELUM TERVERIFIKASI

- **Smoke test compose penuh** (`docker compose up --build` dengan
  api↔postgres↔endpoint HTTP, termasuk probe GDScript klien) belum
  dijalankan pada sprint ini; dinyatakan sebagai langkah verifikasi
  pemimpin/QA terpisah (skrip `tools/run-backend-integration-test.sh` di
  root repo menyiapkan tahap itu). Yang **sudah** dijalankan sprint ini:
  kompilasi/tes lintas container golang, `docker build` Dockerfile
  berhasil, smoke test image hasil build dengan store memori
  (healthz/readyz/register/me membalas benar), dan tes integrasi store
  terhadap postgres ephemeral — lihat bagian Pengujian.
- **`go run ./cmd/api` langsung di host: BELUM TERVERIFIKASI** karena
  `go` tidak terpasang di host tugas (`go: command not found`); jalur Go
  native menunggu mesin bertolchain.
- **Jalur PostgreSQL lewat HTTP untuk assignment, `replay_signature`,
  kolom `config_version`/`replay_json`/`verification_status`/
  `server_winner_id`, dan endpoint verify: BELUM TERVERIFIKASI
  terhadap PostgreSQL nyata lewat HTTP pada sprint ini.** Kode
  PostgresStore-nya terkompilasi/lolos `go vet` dan tes handler
  MemoryStore lulus. Yang **sudah** dijalankan sprint ini: tes
  integrasi store `TestPostgresIntegration` terhadap container
  `postgres:16-alpine` ephemeral terpisah (dijalankan lewat
  `TEST_DATABASE_URL`, dibuat hanya untuk verifikasi lalu dihapus)
  **lulus** — mencakup migrasi startup, `FinishMatch`
  (`participant_confirmed`), dan transaksi dua fase store
  (perekaman `pending_verification` tanpa perubahan rating,
  `ApplyServerVerification` verified dan rejected, penolakan
  laporan peserta/internal kedua selama menunggu). Alur HTTP
  `api`↔PostgreSQL nyata (termasuk assignment dan verify lewat
  HTTP di atas Postgres) tetap langkah verifikasi pemimpin/QA
  terpisah; run biasa tanpa `TEST_DATABASE_URL` tetap me-skip tes
  integrasi itu.
- **Validasi OpenAPI dengan validator resmi: BELUM TERVERIFIKASI.**
  Struktur YAML dapat diuraikan, tetapi kepatuhan penuh OpenAPI 3.0.3
  terhadap validator resmi belum diperiksa pada sprint ini.
- **Lisensi/versi dependensi**: `jackc/pgx/v5 v5.7.1` dan
  `golang.org/x/crypto v0.28.0` dipin di `go.mod/go.sum` dan ter-download
  oleh `go mod tidy` di container Go 1.22 pada sprint ini; lisensi
  upstream keduanya **belum** diverifikasi ke berkas `LICENSE` primer
  oleh tugas ini — tambahkan ke `docs/RESEARCH.md` sebelum rilis.
- **Performa/kapasitas: tidak ada klaim terukur.** Tidak ada pengujian
  beban yang dilakukan pada sprint ini.
