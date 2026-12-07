# backend/ — Fondasi Backend OpenCue (Phase 6)

**Status jujur: FONDASI AWAL Phase 6. Endpoint domain BELUM ada.**

Folder ini baru berisi fondasi terkecil yang dapat dijalankan:
server HTTP Go standar dengan satu endpoint pemeriksaan kesehatan.
Domain yang dirancang di `docs/07-BACKEND.md` — autentikasi,
profil pemain, pertandingan, matchmaking, dan ranking — **belum
diimplementasikan**. Paket-paket domain hanya berisi komentar paket
(`doc.go`) yang menyatakan status tersebut; tidak ada logika palsu,
handler domain, skema basis data, atau integrasi PostgreSQL/Redis
di kode fondasi ini.

Rancangan yang tetap menjadi acuan:

- Modular monolith dengan domain terpisah secara logis (bukan
  microservices yang rumit) — `docs/07-BACKEND.md`.
- Multiplayer kompetitif server-authoritative: client hanya
  mengirim parameter tembakan, server memvalidasi dan
  mensimulasikan — `docs/06-MULTIPLAYER.md`.
- Setiap endpoint domain nantinya wajib memiliki autentikasi,
  otorisasi, validasi input, rate limiting, logging, dan
  versioning — `docs/07-BACKEND.md` dan `SECURITY.md`.

## Struktur

```text
backend/
├── go.mod                 Modul opencue/backend, tanpa dependensi eksternal
├── cmd/api/main.go        Server HTTP standar (net/http), GET /healthz saja
├── internal/
│   ├── auth/doc.go        Domain identitas — BELUM DIIMPLEMENTASIKAN
│   ├── players/doc.go     Domain profil pemain — BELUM DIIMPLEMENTASIKAN
│   ├── matches/doc.go     Domain pertandingan — BELUM DIIMPLEMENTASIKAN
│   ├── matchmaking/doc.go Domain pencarian lawan — BELUM DIIMPLEMENTASIKAN
│   └── rankings/doc.go    Domain ranking — BELUM DIIMPLEMENTASIKAN
├── api/openapi.yaml       Kontrak awal versi v1: hanya /healthz + skema Error
├── Dockerfile             Build multi-stage, image akhir distroless/static
└── docker-compose.yml     api + postgres + redis untuk pengembangan lokal
```

## Pilihan versi Go

`go.mod` menetapkan `go 1.22`. Alasannya konservatif dan disengaja:

- Kode fondasi saat ini hanya memakai `net/http` dan `encoding/json`
  dari pustaka standar, sehingga tidak memerlukan fitur terbaru
  maupun fitur eksperimental dari rilis Go yang lebih baru.
- Versi yang tidak terlalu baru membuat fondasi ini lebih mudah
  dibuka oleh toolchain yang tersedia di berbagai mesin/CI dan
  menghindari kejutan perubahan perilaku antarversi baru.
- Kenaikan versi Go sebaiknya dilakukan secara terencana dan
  terverifikasi kemudian (mis. setelah toolchain tersedia dan
  `go vet ./...` / `go test ./...` benar-benar dijalankan), bukan
  sekadar menaikkan angka di `go.mod`.

Tag image Docker di `Dockerfile`/`docker-compose.yml` diselaraskan
dengan pilihan konservatif ini, tetapi ketersediaan dan isi tag
tersebut **belum terverifikasi** di mesin ini (lihat bagian
BELUM TERVERIFIKASI).

## Perilaku layanan saat ini

- `GET /healthz` membalas `200` dengan JSON `{"status":"ok"}`.
- Jalur lain, dan metode selain `GET`, membalas `404` dengan
  skema error standar pada `api/openapi.yaml`:

  ```json
  {"error":{"code":"not_found","message":"jalur atau metode tidak ditemukan"}}
  ```

- Port dibaca dari variabel lingkungan `PORT` (default `8080`).

## Menjalankan secara lokal

Prasyarat jalur Go: toolchain Go terpasang (versi sesuai `go.mod`
atau lebih baru yang kompatibel). Dari folder `backend/`:

```bash
go run ./cmd/api
# di terminal lain:
curl -i http://localhost:8080/healthz
curl -i http://localhost:8080/jalur-lain
```

Port kustom, misalnya:

```bash
PORT=18080 go run ./cmd/api
curl -i http://localhost:18080/healthz
```

Prasyarat jalur Docker: Docker Engine beserta Compose terpasang.
Dari folder `backend/`:

```bash
docker compose up --build
curl -i http://localhost:8080/healthz
```

Hentikan dengan `docker compose down`. Peringatan: kredensial
PostgreSQL pada `docker-compose.yml` adalah **contoh lokal melalui
variabel lingkungan dan tidak boleh dipakai di produksi**. Untuk
lingkungan nyata, gunakan rahasia dari secret manager dan jangan
pernah menulis rahasia asli ke repositori (`.env` sudah di-ignore
oleh `.gitignore` root). Port layanan hanya diikat ke `127.0.0.1`
pada host secara default.

PostgreSQL dan Redis dalam komposisi ini masih berupa prasyarat
infrastruktur untuk domain Phase 6 berikutnya; kode fondasi
saat ini belum terhubung ke keduanya. Image akhir `api` berbasis
distroless/static tidak memiliki shell, sehingga tidak ada
healthcheck di dalam kontainer `api`; healthcheck Compose dipasang
pada `postgres` dan `redis`, dan `api` menunggu keduanya sehat
sebelum mulai (`depends_on` dengan `service_healthy`).

## Kontrak API

`api/openapi.yaml` adalah kontrak awal minimal versi v1
(`info.version: 0.1.0` pada tahap fondasi ini): hanya `/healthz`
dan skema `Error` standar. Endpoint domain `/api/v1/*` yang
dirancang di `docs/07-BACKEND.md` sengaja **tidak** dinyatakan
dalam kontrak ini karena belum ada, agar kontrak tidak mengklaim
fitur yang belum tersedia.

## BELUM TERVERIFIKASI

Daftar berikut dinyatakan eksplisit sesuai aturan tanpa palsu di
`AGENTS.md`, berdasarkan pemeriksaan pada mesin tugas ini:

- **Kompilasi Go di host: BELUM TERVERIFIKASI.** `go` tidak
  terpasang di mesin pemimpin tim (`go: command not found`), jadi
  `go vet ./...`, `go test ./...`, dan `go run ./cmd/api` lokal
  **belum dijalankan**. Kompilasi kode fondasi ini dibuktikan
  lewat `go build` di dalam Dockerfile (lihat bullet berikut);
  vet/test native tetap pekerjaan lanjutan di mesin bertolchain Go.
- **Build Docker + runtime: TERVERIFIKASI 7 Desember 2026 oleh
  pemimpin tim.** `docker build` image fondasi berhasil (builder
  `golang:1.22-alpine` menarik dan mengompilasi), container yang
  dijalankan membalas `GET /healthz` dengan HTTP 200
  `{"status":"ok"}` dan jalur tak dikenal dengan HTTP 404 skema
  error yang sama. Tag image postgres/redis pada compose **belum**
  dijalankan sebagai service penuh oleh pemeriksaan ini.
- **Validasi OpenAPI penuh: BELUM TERVERIFIKASI** dengan validator
  OpenAPI. Pemeriksaan struktur YAML (bila dijalankan) hanya
  membuktikan YAML dapat diuraikan, bukan bahwa seluruh aturan
  OpenAPI 3.0.3 telah diperiksa oleh validator resmi.
- **Endpoint dan logika domain: memang BELUM DIIMPLEMENTASIKAN**
  (autentikasi, profil, pertandingan, matchmaking, ranking,
  skema PostgreSQL, sesi/antrean Redis, dan simulasi
  server-authoritative belum ada).
- **Performa/kapasitas: tidak ada klaim terukur.** Tidak ada
  pengujian beban yang dilakukan pada tahap fondasi ini.
