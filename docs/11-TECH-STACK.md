# 11 — Technology Stack

| Komponen | Teknologi | Status/fakta |
| --- | --- | --- |
| Game engine | Godot 4.x | Kerangka `game/` terverifikasi dengan 4.7.2.stable (rilis stabil terbaru yang terverifikasi 7 Des 2026 via GitHub API, lisensi MIT — lihat `RESEARCH.md`) |
| Bahasa game | GDScript + C# opsional | GDScript sebagai bahasa utama |
| Fisika | Custom Physics Module | Rancangan Phase 1 (`04-PHYSICS-ENGINE.md`) |
| Rendering 3D | Godot 3D, GL Compatibility | Dipilih di `project.godot` agar ringan di mobile |
| Pemodelan 3D | Blender | Pipeline aset; lisensi tiap aset dicatat di `assets/ASSET-REGISTRY.md` |
| Audio | Godot Audio | Direncanakan Phase 3 |
| Multiplayer | ENet / UDP, WebSocket | Server-authoritative, Phase 5 (`06-MULTIPLAYER.md`) |
| Backend API | Go (modular monolith) | Phase 6 (`07-BACKEND.md`) |
| Database | PostgreSQL | Phase 6 |
| Cache/sesi | Redis | Phase 6 |
| Realtime | WebSocket | Lobby & event, Phase 5–6 |
| Kontrak API | OpenAPI | Phase 6 |
| Testing game | GUT + pengujian fisika kustom | Phase 1+ (`14-TESTING.md`) |
| CI/CD | GitHub Actions | Aktif sejak Phase 0 (validasi fondasi + import Godot headless) |
| Kontainer | Docker | Untuk backend, Phase 6 |
| Agent pengembangan | OpenCode + agent lain yang kompatibel | Instruksi induk `AGENTS.md`; format `.opencode/` mengikuti dokumentasi resmi OpenCode V2 (lihat `RESEARCH.md`) |

Prinsip: jangan mengunci proyek ke satu vendor agent. Instruksi bersama
ada di `AGENTS.md`; `CLAUDE.md`/`GEMINI.md` hanya penunjuk.
