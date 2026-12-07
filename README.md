# OpenCue

Game billiard open-source yang berfokus pada fisika yang meyakinkan,
permainan kompetitif yang adil, kustomisasi, dan pengembangan berbasis komunitas.

Dikembangkan oleh **ANOMALYID**

## Status proyek

Proyek berada pada **Phase 2 — Core Gameplay (prototype berlangsung)**:
Phase 0 fondasi selesai; Phase 1 physics prototype selesai untuk
cakupan dasar (simulasi kustom di `game/physics/` termasuk throw
antarbola dan rahang pocket, physics laboratory, 13 pengujian
regresi lulus); Phase 2 kini berjalan dengan rules engine 8-ball
(`game/rules/`, 12 pengujian lulus) dan scene permainan lokal
2 pemain yang dapat dimainkan (`game/scenes/game.tscn`).

Pada tahap ini fisika masih prototype yang **belum dikalibrasi lab**,
dan gameplay masih prototype lokal — belum multiplayer, AI lawan,
atau visual final (Phase 3–5 mengikuti `docs/17-ROADMAP.md`).
Dokumen di repositori ini membedakan dengan jelas mana yang sudah
dibuat, mana yang baru direncanakan, dan mana yang belum
terverifikasi — tidak ada klaim palsu.

## Prinsip produk

- Physics first — fisika dan gameplay adalah fondasi, visual menyusul.
- Gameplay before monetization — keadilan kompetitif tidak dikorbankan.
- Competitive fairness — cue dan kosmetik berbayar tidak memberi keunggulan.
- Modular architecture — simulasi fisika, aturan game, multiplayer, dan
  backend dipisahkan sejak awal.
- Open development — semua keputusan penting dicatat (termasuk ADR).

## Teknologi yang direncanakan

| Komponen | Teknologi |
| --- | --- |
| Game engine | Godot 4.x (kerangka awal terverifikasi dengan 4.7.2.stable) |
| Bahasa game | GDScript (C# opsional kelak) |
| Fisika | Modul simulasi billiard kustom, fixed timestep |
| Backend | Go (modular monolith), PostgreSQL, Redis |
| Multiplayer | Server-authoritative (ENet/WebSocket) |
| Testing | GUT + pengujian fisika kustom |
| CI/CD | GitHub Actions |

Rincian dan alasan keputusan ada di `docs/11-TECH-STACK.md` dan
`docs/ADR/0001-godot-dan-fisika-kustom.md`.

## Referensi riset (lisensi terverifikasi)

Verifikasi dilakukan langsung ke GitHub API dan berkas `LICENSE` upstream
pada 7 Desember 2026. Rincian lengkap di `docs/RESEARCH.md`.

- **Godot Engine** — MIT. Engine utama OpenCue.
- **tailuge/billiards** — **GPL-3.0**. Hanya boleh dipelajari modelnya;
  kodenya **tidak boleh disalin** ke proyek MIT ini.
- **sourcequench/pool_physics** — MIT. Referensi model fisika berbasis
  hasil eksperimen Dr. Dave Alciatore; implementasinya Dart.
- **rockymount114/cueforge** — dual-license MIT / Apache-2.0 menurut
  berkas `LICENSE`-nya. Referensi arsitektur dan determinisme simulasi.

## Struktur repositori

```text
game/        Klien Godot (proyek di game/project.godot)
server/      Dedicated server multiplayer (direncanakan, Phase 5)
backend/     Layanan backend Go (direncanakan, Phase 6)
assets/      Model, material, tekstur, audio (dengan registry lisensi)
tests/       Pengujian
tools/       Skrip utilitas pengembangan
docs/        Dokumentasi engineering
.opencode/   Agent dan skill khusus OpenCue untuk OpenCode
.github/     Template issue/PR dan GitHub Actions
```

## Cara berkontribusi

Baca `CONTRIBUTING.md`, `AGENTS.md`, dan `docs/TEAM.md`. Perubahan fisika
wajib melewati pengujian regresi — lihat `docs/04-PHYSICS-ENGINE.md`.

## Lisensi

Kode sumber proyek ini dilisensikan MIT (lihat `LICENSE`).
Aset pihak ketiga mengikuti lisensi masing-masing dan wajib dicatat di
`assets/ASSET-REGISTRY.md` sebelum dipakai.

---

**Anomalyid By Ibra Ramdan**
