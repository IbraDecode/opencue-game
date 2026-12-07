# Panduan Kontribusi — OpenCue

Terima kasih sudah mau berkontribusi. OpenCue dibangun secara terbuka;
panduan ini memastikan kontribusi tetap rapi, aman secara lisensi, dan
mudah direview.

## Prasyarat

- Git dan akun GitHub.
- Untuk game client: **Godot 4.x** (kerangka awal proyek di `game/`
  diverifikasi dengan 4.7.2.stable). Unduh dari situs resmi Godot.
- Untuk backend (Phase 6): Go, PostgreSQL, Redis — belum diperlukan
  pada Phase 0–1.
- Baca `AGENTS.md` terlebih dahulu; aturan di sana mengikat semua
  kontributor manusia dan agent.

## Alur kerja

1. Fork repositori, lalu kloning fork Anda.
2. Buat branch dari `develop`:
   `feat/<singkat>`, `fix/<singkat>`, `docs/<singkat>`, atau
   `physics/<singkat>` khusus perubahan fisika.
3. Kerjakan perubahan sekecil mungkin dan fokus pada satu tujuan.
4. Jalankan verifikasi yang relevan:
   - Umum: `./tools/check-foundation.sh`
   - Proyek Godot: buka folder `game/` dengan Godot, atau headless:
     `godot --headless --path game --import --quit`
   - Fisika: pengujian regresi di `tests/physics/` (Phase 1).
5. Commit dengan format `<jenis>: <ringkasan>` (Bahasa Indonesia),
   mis. `physics: kalibrasi gesekan menggelinding`.
6. Push branch Anda dan buat Pull Request ke `develop`.
7. Isi checklist pada template PR dengan jujur: apa yang sudah
   diverifikasi dan apa yang belum.

## Aturan kontribusi

- **Tanpa palsu:** jangan menulis klaim (lisensi, performa, "sudah
  teruji") yang tidak benar-benar diverifikasi. Bila belum terverifikasi,
  nyatakan eksplisit.
- **Lisensi:** kode kontribusi dilisensikan MIT mengikuti `LICENSE`.
  Library atau aset baru wajib diperiksa lisensinya dan dicatat
  (library: `docs/RESEARCH.md`; aset: `assets/ASSET-REGISTRY.md`).
- **Dilarang menyalin kode GPL** ke proyek ini (khususnya dari
  `tailuge/billiards` yang berlisensi GPL-3.0). Pelajari modelnya,
  implementasikan secara independen sesuai `docs/04-PHYSICS-ENGINE.md`.
- **Perubahan fisika** wajib menyertakan hasil pengujian regresi
  sebelum dan sesudah perubahan (lihat `docs/14-TESTING.md`).
- Jangan mem-push langsung ke `main` atau `develop`; selalu lewat PR.
- Dokumentasi baru ditulis dalam Bahasa Indonesia.

## Issue

Gunakan template issue di `.github/ISSUE_TEMPLATE/`. Untuk bug fisika,
sertakan langkah reproduksi dan (bila ada) skenario replay deterministik.
