# Struktur Tim OpenCue

Dokumen ini jujur soal komposisi tim: siapa yang benar-benar ada,
peran apa yang dibuka, dan peran agent apa yang sudah disiapkan.
Tidak ada nama anggota yang dikarang.

## Tim manusia (saat ini)

| Nama | Peran | Catatan |
| --- | --- | --- |
| Ibra Ramdan (ANOMALYID, GitHub: IbraDecode) | Founder, maintainer utama, pemilik keputusan akhir | Satu-satunya anggota manusia pada Phase 0 |

Repositori ini disiapkan untuk membesar menjadi tim. Peran berikut
**dibuka** untuk kontributor manusia (belum ada pengisinya):

| Peran manusia yang dibuka | Fokus kerja |
| --- | --- |
| Physics Engineer | Simulasi billiard kustom + physics laboratory (Phase 1) |
| Game Developer | Gameplay Godot, rules 8-ball, kontrol & kamera (Phase 2–3) |
| UI/UX Designer-Engineer | HUD, menu, kontrol mobile/desktop (Phase 3) |
| 3D Artist | Model meja/cue/lingkungan via Blender + registry lisensi aset |
| Multiplayer Engineer | Dedicated server authoritative (Phase 5) |
| Backend Engineer | API Go, PostgreSQL, Redis (Phase 6) |
| QA Engineer | Regression, platform, device testing, load test |
| Security Reviewer | Review server-authoritative & backend |
| Documentation Writer | Melengkapi dokumen bertanda "Direncanakan" |

Cara bergabung: baca `../CONTRIBUTING.md`, ambil issue berlabel
`good first issue` (label dibuat maintainer saat issue pertamanya
dibuka), atau buka issue usulan dengan template yang tersedia.

## Tim agent (OpenCode, sudah disiapkan di `.opencode/agents/`)

Format mengikuti dokumentasi resmi OpenCode V2 (Markdown agent dengan
`description`, `mode`, `permissions`) — lihat `RESEARCH.md`.

| Agent ID | Tugas | Akses |
| --- | --- | --- |
| `architect` | Menjaga arsitektur & batas modul; meninjau usulan perubahan besar | read-only terhadap kode (mode plan-like reviewer) |
| `physics-engineer` | Simulasi fisika & pengujian regresi | boleh edit `game/physics/**`, `tests/**`, `docs/04-*`; dilarang push |
| `game-developer` | Gameplay, rules & presentasi | boleh edit `game/gameplay/**`, `game/rules/**`, `game/scenes/**`, `game/presentation/**`; dilarang push |
| `backend-engineer` | Backend Go & database (tidak mensimulasikan bola) | boleh edit `backend/**`; dilarang push |
| `server-engineer` | Dedicated server authoritative & replay kanonik | boleh edit `server/**`, `game/core/**`; dilarang push |
| `qa-engineer` | Pengujian & review regresi | fokus review; perubahan hanya area `tests/` |
| `documentation-agent` | Dokumentasi & konsistensi instruksi | boleh edit `docs/`, berkas root dokumentasi |

Skill prosedural untuk agent ada di `.opencode/skills/`:
`opencue-physics`, `opencue-architecture`, `opencue-git-workflow`.

Semua agent manusia maupun AI tunduk pada `../AGENTS.md`, termasuk
aturan tanpa-palsu dan batas lisensi GPL-3.0 dari referensi riset.

**Anomalyid By Ibra Ramdan**
