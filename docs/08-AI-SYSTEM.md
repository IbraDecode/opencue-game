# 08 — Sistem AI Lawan

**Status: RANCANGAN (Phase 4). Belum ada AI yang diimplementasikan.**

AI OpenCue tidak memilih tembakan secara acak. AI dibangun bertingkat:

| Level | Karakteristik |
| --- | --- |
| Beginner | Tembakan sederhana |
| Easy | Memahami target dasar |
| Normal | Memperhatikan posisi bola |
| Hard | Mempertimbangkan posisi lanjutan |
| Expert | Menganalisis beberapa kemungkinan tembakan |
| Master | Strategi tinggi dan kontrol posisi |

## Arsitektur AI

AI menggunakan komponen deterministik:

- candidate generation (menghasilkan kandidat tembakan),
- physics simulation rollouts memakai **engine fisika yang sama** dengan
  gameplay (bukan simulasi kedua yang berbeda),
- evaluasi trajectory dan posisi akhir,
- penilaian risiko kegagalan,
- perencanaan sadar aturan (rule-aware planning per mode).

AI **tidak** memakai LLM untuk menghitung tembakan: perhitungan fisika
dan pencarian kandidat jauh lebih tepat dengan algoritma deterministik.
LLM, bila kelak dipakai, hanya untuk fitur pendukung seperti penjelasan
latihan atau bantuan dokumentasi — bukan untuk memutuskan tembakan.

## Kriteria keberterimaan (Phase 4)

AI dapat bermain satu pertandingan utuh sesuai aturan pada setiap level,
dan perbedaan level teramati dari kualitas pemilihan kandidat tembakan
(bukan dari "AI sengaja meleset" secara arbitrer tanpa model).
