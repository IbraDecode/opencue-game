# 05 — Arsitektur Game

## Prinsip pemisahan

Empat hal berikut **dipisahkan sejak awal** dan tidak boleh dicampur
dalam satu modul/script/node:

1. Simulasi fisika (physics simulation)
2. Aturan permainan (game rules)
3. Networking multiplayer
4. Layanan backend/akun

```text
GAME CLIENT (Godot: rendering, input, UI, audio)
        │  parameter tembakan saja
        ▼
MULTIPLAYER GAME SERVER (match manager, rules, simulasi authoritative, anti-cheat)
        │
        ▼
BACKEND SERVICES (Go API: auth, matchmaking, profile, ranking)
        ├── PostgreSQL (data persisten)
        └── Redis (cache & sesi)
```

## Struktur folder target (diimplementasikan bertahap)

```text
game/                     Klien Godot (project.godot di sini)
  (modul Phase 1+ mengikuti struktur di bawah secara bertahap)
server/                   Dedicated server (Phase 5)
backend/                  API Go (Phase 6)
assets/                   Model, material, tekstur, audio
tests/                    Pengujian
tools/                    Utilitas pengembangan
docs/                     Dokumentasi ini
.opencode/                Agent & skill OpenCode
```

Struktur internal `game/` yang direncanakan untuk Phase 1–3:

```text
game/
├── core/
├── physics/              ball, collision, friction, spin,
│                         cushion, pocket, simulation
├── gameplay/
├── rules/
├── input/
├── camera/
├── audio/
├── ui/
└── modes/
```

Setiap subdomain dibuat saat phase-nya tiba; folder kosong tanpa isi
bermakna tidak dibuat lebih dulu.

## Alasan pemilihan Godot

Engine open-source (MIT, terverifikasi di `RESEARCH.md`), mendukung 2D
dan 3D serta ekspor desktop/Android/web, multiplayer ENet/WebSocket,
dan dedicated server headless. Dipilih karena mudah dikembangkan
komunitas dan tidak terlalu berat — bukan karena engine lain tidak
mampu. Konsekuensinya dicatat di `docs/ADR/0001-godot-dan-fisika-kustom.md`.

## Batas modul yang dijaga

- Modul fisika tidak tahu soal UI, akun, atau jaringan.
- Modul rules menerima keadaan hasil simulasi, bukan sebaliknya.
- Client tidak memuat logika penentu hasil pertandingan kompetitif.
- Backend tidak mensimulasikan bola; itu tugas game server.
