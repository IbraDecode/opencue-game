# ADR 0002 — Replay Kanonik dan Otoritas Server

- Status: **Diterima sebagai arah Phase 5** (implementasi menyusul;
  keputusan ini mengikat desainnya, bukan mengklaim sudah dibangun)
- Tanggal: 7 Desember 2026
- Pemilik keputusan: Ibra Ramdan (ANOMALYID)
- Konteks: audit arsitektur sprint tim (arsitek proyek) atas seam
  otoritas server dan determinisme.

## Keputusan

1. Jalur kompetitif/replay **hanya** boleh berjalan lewat langkah
   substep bilangan bulat (`BilliardsSimulation.advance_steps`),
   bukan akumulator delta frame yang bergantung kecepatan render.
   Parameter tembakan (arah, kecepatan, offset) dikuantisasi ke
   grid tetap dan **divalidasi-tolak** bila di luar batas, bukan
   di-clamp diam-diam.
2. Urutan bola kanonik menurut id, konfigurasi pertandingan
   dibekukan per pertandingan (`config_version` menyertai replay),
   dan pemeriksaan pocket dilakukan dalam substep yang sama setelah
   resolusi tabrakan bola.
3. Dedicated server Godot (satu build headless) adalah satu-satunya
   penentu hasil; client menganimasikan snapshot/event server tanpa
   memprediksi hasil akhir. Karena itu jaminan deterministik saat ini
   hanya diklaim **dalam satu build/proses yang sama**; klaim
   bit-identical lintas platform **BELUM TERVERIFIKASI** sampai ada
   bukti uji atau keputusan fixed-point di masa depan.

## Konsekuensi

- Seam `MatchSession` (pemilik tunggal simulasi + rules dengan
  `submit_shot`) adalah gerbang sebelum Phase 5; prototype lokal
  Phase 2 yang menentukan hasil di client **tidak** diteruskan ke
  mode kompetitif.
- Perubahan fisika yang memengaruhi hasil wajib menaikkan
  `config_version` agar replay lama terdeteksi tidak kompatibel.
- Backend Go tetap hanya layanan akun/data dan tidak mensimulasikan bola.

## Status implementasi (diperbarui 7 Des 2026)

Sudah dikerjakan: `MatchSession` menjadi jalur tunggal playable
(manusia + AI) dan jalur otoritatif server loopback Phase 5;
`config_version` hadir di sesi dan wire snapshot/hasil; kuantisasi
grid parameter sudah dikerjakan (direction 1e-4, speed/offset 0,01)
dengan `canonical_shot` tercatat di hasil; recorder replay kini
hidup di memori server loopback dan disiarkan sebagai
`replay_json` (keputusan dan batas buktinya di ADR 0003;
persistensi berkas server dan tanda tangan belum ada), dan klaim
lintas-platform tetap terbuka (lihat `docs/RESEARCH.md` untuk
pola pencatatan bukti).
