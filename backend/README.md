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
| `POST /api/v1/matches/{id}/result` | Laporkan hasil (hanya peserta; `winner_id: 0` = seri). Ranked: Elo K=32 + `ranking_history` secara transaksional, balasan memuat `elo_changes`. Casual: hanya statistik W/L/D. Match selesai tidak bisa dilaporkan ulang (409). |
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
| `POST /internal/matches/{id}/result` | **Khusus server**, di luar `/api/v1`, tanpa Bearer pemain: header `X-Server-Token` (env `GODOT_SERVER_TOKEN`). Hasil dedikasi server diterapkan langsung dengan `result_source="dedicated_server"` + `replay_hash`. Env kosong → 503 `disabled`; token salah → 401. |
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
dedicated server Godot mengirim `{"winner_id": …, "replay_hash": …}`
(`winner_id: 0` = seri, `replay_hash` maks. 128 karakter). Hasil
diterapkan langsung lewat `FinishMatchFromServer` — melewati
konfirmasi dua pihak karena sumbernya server pertandingan — dengan
Elo ranked/statistik/riwayat yang sama persis seperti `FinishMatch`,
dan dalam transaksi yang sama menyimpan
`result_source="dedicated_server"` serta `replay_hash`. Jalur peserta
biasa memakai `result_source="participants"` (default kolom) dengan
`replay_hash` null; kedua field selalu muncul pada respons match.
Match yang sudah selesai ditolak 409, winner bukan peserta 400.

Backend tidak mensimulasikan bola dan tidak memverifikasi isi replay:
`replay_hash` disimpan apa adanya sebagai penanda bukti dari server
pertandingan, bukan bukti yang diverifikasi backend.

Kontrak rinci (skema Player/Match/Error, securityScheme Bearer): lihat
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
│   ├── matches/             Buat match + lapor hasil peserta + hasil internal server (Elo diterapkan store secara transaksional)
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
default `'participants'` dan `replay_hash` —, `friendships`,
`ranking_history`) dibuat idempoten
saat startup bila `DATABASE_URL` terisi. `FinishMatch` pada PostgresStore
berjalan dalam satu transaksi: kunci baris match dan kedua pemain
(`FOR UPDATE`, urutan ID naik), hitung Elo dari rating terkunci, perbarui
rating + statistik W/L/D, sisipkan dua baris `ranking_history` (ranked),
tandai match `finished`, commit. MemoryStore meniru semantik yang sama
dengan satu mutex tulis penuh.

## Konfigurasi lingkungan

| Variabel | Makna | Default |
| --- | --- | --- |
| `PORT` | Port dengar HTTP | `8080` |
| `DATABASE_URL` | DSN PostgreSQL, mis. `postgres://user:pass@host:5432/db?sslmode=disable`. Kosong → store memori per proses | kosong (memori + peringatan keras di log `STORE MEMORI`) |
| `AUTH_SECRET` | Secret penandatanganan token HS256. Kosong → server **menolak start**, kecuali `OPENCUE_DEV_MODE=1` khusus development lokal (secret dev terpublikasi) | wajib diisi |
| `GODOT_SERVER_TOKEN` | Shared secret tunggal dedicated server Godot untuk `POST /internal/matches/{id}/result` (header `X-Server-Token`, dibandingkan constant-time). Kosong → endpoint internal nonaktif (503 `disabled`) | kosong (nonaktif) |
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
queued; tes integrasi PostgreSQL ter-skip pada run tanpa `TEST_DATABASE_URL`).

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
  mana pun; token wajib diperlakukan sebagai rahasia produksi. Rotasi
  token saat ini hanya berarti mengganti env dan restart layanan
  (semua server lama otomatis kehilangan akses).
- **`replay_hash` tidak diverifikasi backend.** Hash disimpan apa
  adanya (maks. 128 karakter) bersama hasil server; backend tidak
  memeriksa formatnya terhadap replay dan tidak dapat membuktikan
  bahwa hash itu benar-benar hash replay pertandingan tersebut.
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
