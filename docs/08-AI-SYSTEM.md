# 08 — Sistem AI Lawan

**Status: PROTOTYPE Phase 4 diimplementasikan pada sprint ini**
(branch `feat/tim-phase4-ai`). Dokumen ini **tidak** mengklaim hasil
pengujian lulus: verifikasi akhir sprint dilakukan oleh pemimpin tim.
Mode Lawan AI yang memakai prototype ini juga masih prototype — bukan
AI produksi dan bukan multiplayer.

AI OpenCue tidak memilih tembakan secara acak. AI dibangun bertingkat:

| Level | Nama kesulitan | Karakteristik maksud desain |
| --- | --- | --- |
| 1 | Pemula | Tembakan sederhana, kandidat terbatas |
| 2 | Mudah | Memahami target dasar |
| 3 | Normal | Memperhatikan posisi bola |
| 4 | Sulit | Mempertimbangkan posisi lanjutan |
| 5 | Pakar | Menganalisis lebih banyak kemungkinan tembakan |
| 6 | Master | Strategi tinggi dan kontrol posisi |

Pemetaan level numerik `1–6` di atas adalah kontrak prototype sprint
ini. Perbedaan antarlevel datang dari batas kandidat yang diperiksa,
besar error bidik, dan kualitas skor rollout — bukan dari klaim bahwa
setiap level sudah terbukti bermain penuh tanpa kesalahan.

## Kontrak ShotPlanner

Komponen perencana tembakan pada prototype ini adalah `ShotPlanner`
dengan kontrak pemanggilan berikut:

```text
choose_shot(balls, legal_targets, level, shot_seed)
  -> direction, speed, strike_offset, target_id, pocket, score
```

- `balls`: keadaan bola (posisi/kecepatan/id) pada saat giliran AI
  dimulai.
- `legal_targets`: daftar bola target yang legal menurut rules pada
  giliran itu. `ShotPlanner` sadar aturan lewat daftar ini: kandidat
  hanya dibangun untuk target legal tersebut. Penentuan legalitasnya
  sendiri tetap milik rules, bukan milik AI.
- `level`: kesulitan `1–6` (Pemula sampai Master).
- `shot_seed`: benih deterministik untuk giliran ini. Input yang sama
  dengan `shot_seed` yang sama menghasilkan tembakan yang sama.
- Hasil: `direction` dan `speed` arah/kecepatan tembakan,
  `strike_offset` titik pukul pada bola putih, `target_id` bola objek
  yang dituju, `pocket` kantong yang dituju (bila ada), dan `score`
  skor kandidat terpilih menurut rollout.

Hasil `ShotPlanner` adalah parameter tembakan, bukan penentu hasil
akhir pertandingan kompetitif. Untuk jalur kompetitif/replay,
parameter tersebut tetap harus melewati validasi otoritas server
sesuai ADR 0002 (`05-GAME-ARCHITECTURE.md`, `06-MULTIPLAYER.md`).

## Strategi kandidat

### Ghost ball per pocket

Untuk setiap bola target legal dan setiap kantong, prototype
menghasilkan kandidat dengan geometri *ghost ball*: posisi bayangan
bola putih tepat sebelum kontak, di garis dari kantong melalui pusat
bola objek. Dari posisi itu diturunkan arah tembakan bola putih,
arah gerak bola objek ke kantong, dan kebutuhan kecepatan/offset
kira-kira. Kandidat yang geometrinya jelas mustahil (mis. arah
bola objek menjauhi kantong) dibuang sebelum rollout.

### Safety shot

Bila tidak ada kandidat pot yang layak, prototype memakai *safety
shot* sebagai cadangan: membidik bola legal agar kontak pertama tetap
legal dan posisi akhir dibuat sesulit mungkin bagi lawan, sebisa
mungkin tanpa foul/scratch. Safety shot adalah fallback terencana,
bukan tembakan acak — tujuannya menghindari foul bila pot tidak
tersedia.

### Skor rollout

Kandidat yang lolos geometri dinilai dengan **rollout**: simulasi
pendek memakai **engine fisika yang sama** dengan gameplay (bukan
simulasi kedua yang berbeda). Skor rollout mempertimbangkan antara
lain: apakah bola objek masuk kantong yang dituju, apakah kontak
pertama legal, apakah terjadi scratch/foul, dan di mana posisi akhir
bola putih dan bola objek lain (kesempatan tembakan berikutnya).
Kandidat dengan skor tertinggi dipilih, setelah error bidik level
diterapkan (lihat bawah). Skor adalah alat perbandingan antar
kandidat dalam satu giliran, bukan jaminan bola akan masuk pada
permainan nyata.

## Error bidik deterministik per level

Setiap level menerapkan error bidik yang diturunkan secara
deterministik dari `shot_seed` (dan level): benih yang sama selalu
menghasilkan error yang sama, sehingga perilaku AI dapat diulang dan
diuji. Level rendah mendapat error yang lebih besar daripada level
tinggi, sehingga perbedaan kesulitan teramati sebagai sebaran hasil
bidikan — bukan sebagai AI yang sengaja meleset tanpa model. Nilai
error eksak mengikuti konstanta di implementasi `ShotPlanner`;
dokumen ini tidak menulis angka yang belum diverifikasi di sini.

## Batas kandidat per level

Jumlah kandidat yang dihasilkan dan di-rollout dibatasi per level:
level rendah memeriksa lebih sedikit kandidat, level tinggi memeriksa
lebih banyak kombinasi bola target × pocket × kecepatan/offset.
Pembatasan ini menjaga biaya satu giliran AI tetap terbatas dan
membuat perbedaan kualitas antarlevel dapat dijelaskan dari model.
Angka batas eksaknya mengikuti implementasi `ShotPlanner` pada sprint
ini dan diverifikasi oleh pemimpin tim, bukan diklaim di dokumen ini.

## Arsitektur AI

AI menggunakan komponen deterministik:

- candidate generation (ghost ball per pocket + safety shot),
- physics simulation rollouts memakai **engine fisika yang sama** dengan
  gameplay (bukan simulasi kedua yang berbeda),
- evaluasi trajectory dan posisi akhir,
- penilaian risiko kegagalan,
- perencanaan sadar aturan (rule-aware planning per mode).

AI **tidak** memakai LLM untuk menghitung tembakan: perhitungan fisika
dan pencarian kandidat jauh lebih tepat dengan algoritma deterministik.
LLM, bila kelak dipakai, hanya untuk fitur pendukung seperti penjelasan
latihan atau bantuan dokumentasi — bukan untuk memutuskan tembakan.

## Keterbatasan yang diakui jujur

- **Belum ada kurva masse lanjutan.** Prototype belum merencanakan
  dan menilai tembakan masse sebagai strategi tersendiri; tembakan
  yang dihasilkan pada dasarnya tembakan lurus/miring biasa dengan
  offset yang diatur.
- **Evaluasi satu tembakan secara greedy, bukan pencarian pohon.**
  `ShotPlanner` menilai kandidat satu tembakan ke depan lewat
  rollout dan memilih skor terbaik; ia tidak mencari pohon beberapa
  giliran, tidak bernegosiasi dengan strategi lawan, dan tidak
  menjamin posisi ideal dua atau tiga tembakan kemudian.
- **Performa per giliran terukur di desktop, belum di perangkat.**
  Suite timing (`tests/ai/run_timing_tests.gd`, alat manual) mengukur
  satu panggilan `choose_shot` pada layout uji di desktop headless
  sprint ini: Pemula ±1,2 dtk, Normal ±3,6 dtk, Master ±4,9 dtk
  (kandidat 8/24/32). Angka perangkat mobile **belum terukur**; AI
  berpikir sinkron sehingga jeda level tinggi terasa — memecah
  rollout per frame adalah pekerjaan lanjutan berbasis pengukuran.
- **Mode Lawan AI prototype lokal lewat `MatchSession`.** Tembakan
  AI kini melewati `begin_shot` sesi yang sama dengan manusia
  (migrasi sprint ini), tetapi dedicated server/RPC Phase 5 belum
  ada; kualitasnya pada playtest manusia adalah bahan penilaian,
  bukan bukti lulus.

## Kriteria keberterimaan (Phase 4)

AI dapat bermain satu pertandingan utuh sesuai aturan pada setiap level,
dan perbedaan level teramati dari kualitas pemilihan kandidat tembakan
(bukan dari "AI sengaja meleset" secara arbitrer tanpa model).
Kriteria ini tetap menjadi syarat Phase 4 di `docs/17-ROADMAP.md`;
statusnya belum dinyatakan terpenuhi sampai pemimpin tim memverifikasi
hasil sprint ini dan playtest manusia mencatat perilaku AI per level
(lihat `docs/PLAYTEST.md`).
