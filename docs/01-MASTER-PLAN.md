# 01 — Masterplan Pengembangan

Ringkasan keputusan final OpenCue. Dokumen ini adalah peta; rincian
teknis ada di dokumen per topik (lihat indeks di `docs/README.md`).

## Keputusan final awal

| Area | Keputusan |
| --- | --- |
| Produk | OpenCue |
| Tanda tangan developer | Anomalyid By Ibra Ramdan |
| Kode sumber | MIT |
| Engine | Godot 4.x |
| Bahasa utama | GDScript (C# opsional) |
| Fisika | Simulasi kustom (bukan physics bawaan engine mentah) |
| Mode pertama | 8 Ball Pool |
| Platform pertama | Android + Windows (Linux/macOS menyusul) |
| Multiplayer | Server-authoritative |
| Backend | Go (modular monolith) |
| Database | PostgreSQL |
| Cache | Redis |
| Pemodelan 3D | Blender |
| Agent pengembangan | Multi-agent compatible (OpenCode dkk.) |
| Dokumentasi | Markdown, Bahasa Indonesia |
| Pengembangan | Milestone-driven (phase dengan exit criteria) |

## Urutan yang tidak boleh dibalik

1. Buktikan fisika benar (Phase 1) — satu meja, bola putih, beberapa
   bola objek, satu cue, dan physics laboratory.
2. Buktikan satu pertandingan 8-ball utuh dapat dimainkan (Phase 2).
3. Baru visual/UX, AI, multiplayer, backend, lalu ekspansi mode.

Arsitektur multiplayer dan backend **disiapkan sejak awal** (dipisahkan
dari client), tetapi **diimplementasikan belakangan** mengikuti roadmap
di `docs/17-ROADMAP.md`.

## Riset sebelum implementasi

OpenCue tidak menemukan ulang teori billiard dari nol. Kita mempelajari
model fisika yang sudah dipublikasikan, mengimplementasikannya secara
independen, lalu menguji dan mengkalibrasinya sendiri. Batas lisensinya
terverifikasi dan dicatat di `docs/RESEARCH.md` — khususnya:
`tailuge/billiards` berlisensi **GPL-3.0** sehingga **hanya boleh
dipelajari modelnya, tidak boleh disalin kodenya** ke proyek MIT ini.
