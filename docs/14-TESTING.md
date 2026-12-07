# 14 — Testing dan Performa

## Kelompok pengujian (target arsitektur)

| Kelompok | Target |
| --- | --- |
| Unit tests | Fungsi-fungsi fisika |
| Collision tests | Interaksi antarbola |
| Regression tests | Mencegah perubahan hasil yang tidak disengaja |
| Rules tests | Validitas aturan permainan |
| Multiplayer tests | Sinkronisasi & validasi server |
| Load tests | Kapasitas server |
| UI tests | Kontrol dan tampilan |
| Performance tests | FPS dan penggunaan memori |
| Platform tests | Android dan desktop |

## Yang sudah berjalan

- `./tools/check-foundation.sh` — validasi berkas wajib, tanda tangan,
  dan frontmatter agent/skill (lokal + CI job `validasi-fondasi`).
- Import headless proyek Godot dengan 4.7.2.stable (CI job
  `validasi-godot`).
- **Suite regresi fisika Phase 1** (`tests/physics/run_tests.gd`,
  11 pengujian): jarak berhenti rolling, transisi skid→rolling 5/7,
  restitusi tabrakan, cut 45°/aturan 90°, draw shot, restitusi
  cushion, pocket, sidespin cushion, kehilangan energi,
  determinisme & non-overlap. Dijalankan via
  `./tools/run-physics-tests.sh` dan CI job `validasi-fisika`.
  Physics laboratory visual: `game/physics_lab/lab.tscn`.

## Target performa (target engineering — BUKAN hasil terukur)

| Parameter | Target awal |
| --- | --- |
| Mobile gameplay | 60 FPS |
| Opsi kelas atas | 90/120 FPS bila didukung perangkat |
| Physics timestep | 120 Hz sebagai titik mulai pengujian |
| Multiplayer | Server-authoritative |
| Reconnection | Pemulihan pertandingan |
| Simulasi | Tidak bergantung FPS rendering (fixed timestep) |

Angka di atas adalah sasaran desain dari masterplan. Menulisnya sebagai
"hasil" sebelum diukur dilarang oleh aturan tanpa-palsu di `AGENTS.md`.
Frekuensi simulasi 120 Hz pun harus dibuktikan lewat uji kestabilan,
performa, dan kebenaran fisika — bukan diasumsikan otomatis paling akurat.

## Pengujian perangkat (rencana)

Android kelas bawah/menengah/atas, Windows, Linux, macOS. Fokus optimasi:
draw calls, memori tekstur, kompleksitas shader, object pooling, beban
fisika, bandwidth jaringan, dan loading aset.
