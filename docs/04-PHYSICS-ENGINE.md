# 04 — Physics Engine

**Status: PROTOTYPE Phase 1 SUDAH DIIMPLEMENTASIKAN** di `game/physics/`
(`PhysicsConfig`, `BallState`, `BilliardsSimulation`) dengan physics
laboratory di `game/physics_lab/` dan suite regresi di
`tests/physics/run_tests.gd` (13 pemeriksaan dari 12 fungsi uji, lulus pada 7 Des 2026).
**Belum dikalibrasi** terhadap pengukuran lab; konstanta masih nilai
awal literatur (lihat `docs/RESEARCH.md`).

Fisika adalah jantung OpenCue dan prioritas teknis tertinggi. Bola
billiard bukan sekadar benda yang bergerak lalu berhenti: ada sliding
friction, rolling friction, spin (topspin, backspin, sidespin, stun),
efek spin pada pantulan cushion, hingga interaksi banyak bola yang
saling bersentuhan.

## Sistem yang harus tersedia

| Sistem | Tanggung jawab |
| --- | --- |
| Ball dynamics | Pergerakan bola |
| Ball collision | Tabrakan antarbola |
| Rolling friction | Perlambatan saat menggelinding |
| Sliding friction | Gesekan saat bola masih meluncur |
| Spin physics | Topspin, backspin, sidespin |
| Cue impact | Transfer energi dari cue |
| Cushion physics | Pantulan dari bantalan meja |
| Pocket detection | Deteksi bola masuk lubang |
| Ball settling | Kondisi bola berhenti |
| Ball stacking | Interaksi beberapa bola bersentuhan |

## Keputusan arsitektur fisika

- **Custom billiards simulation layer**, bukan physics bawaan engine
  yang dipakai mentah-mentah. Godot menangani rendering, scene, audio,
  input, UI, dan integrasi platform; simulasi billiard berjalan sebagai
  modul khusus dengan **fixed timestep** (tidak bergantung FPS render).
- Alasan: presisi gerakan bola, hasil tabrakan yang dapat diuji secara
  matematis, pengaruh spin terhadap permukaan, konsistensi hasil, dan
  kebutuhan pengujian kasus khusus (regression).
- Substep prototype saat ini **1/480 s** (`PhysicsConfig.substep_dt`),
  dipilih anti-tunneling pada kecepatan puncak awal. Biaya
  performanya **BELUM TERVERIFIKASI** di perangkat/server dan
  frekuensi harus dievaluasi terhadap kestabilan, performa, dan
  hasil fisika (lihat `14-TESTING.md`).

## Physics laboratory (target Phase 1)

Aplikasi/skenario internal khusus pengujian fisika:

- collision test, cushion rebound test, spin test,
- friction calibration, visualisasi trajectory tembakan,
- pengukuran kehilangan energi, penempatan bola,
- automated regression test, physics replay deterministik.

Prinsip: jangan mengandalkan *feeling*. Setiap perubahan harus dapat
dibandingkan dengan hasil sebelumnya secara numerik.

## Referensi model dan batas lisensinya (terverifikasi)

Rincian bukti ada di `docs/RESEARCH.md` (verifikasi 7 Desember 2026):

- **tailuge/billiards — GPL-3.0.** Referensi utama simulasi billiard
  (TypeScript/Three.js, mendukung 8-ball/9-ball/snooker/carom).
  **Hanya dipelajari model dan pendekatan pengujiannya; kode tidak
  boleh disalin** ke proyek MIT ini.
- **sourcequench/pool_physics — MIT.** Model fisika Dart yang dibatasi
  oleh hasil eksperimen Dr. Dave Alciatore. Boleh menjadi referensi
  implementasi dengan atribusi benar.
- **rockymount114/cueforge — MIT/Apache-2.0 (dual).** Referensi
  determinisme dan ekstensibilitas simulasi cue sports.
- Model pantulan cushion oleh Mathavan, Jackson, dan Parkin disebut di
  masterplan proyek. **Status: BELUM TERVERIFIKASI langsung** oleh tim
  (jurnal belum dibaca/diakses pada Phase 0) — verifikasi bibliografis
  adalah tugas riset Phase 1 sebelum model tersebut dipakai.

## Status implementasi Phase 1 (prototype)

Sudah berjalan dan teruji regresi (13 pengujian di
`tests/physics/run_tests.gd`, lulus 7 Des 2026): dinamika bola,
gesekan sliding→rolling beserta spin horizontal, pukulan cue dengan
offset (follow/draw/sidespin), tabrakan antarbola **termasuk throw
gesekan tangensial (TP A.14) dan transfer spin (TP B.5)**, pantulan
cushion termasuk efek sidespin, **geometri rahang pocket Diamond**
(capture sesudah resolusi segmen rail+rahang; pantulan jaw tip
teruji), dan deterministik dalam satu build/proses yang sama
(input sama → hasil sama persis pada build yang sama; lintas
platform **BELUM TERVERIFIKASI**, lihat ADR 0002).

**Keterbatasan yang diakui (belum dimodelkan / belum dikalibrasi):**

- Kontak cushion memakai model Coulomb + grip Phase 1; perlu
  kalibrasi terhadap literatur lanjutan (mis. HSV B.15) dan lab.
  Dinamika bola "menggantung" di rahang (jaw hang) belum ada.
- Kurva trajectory akibat spin follow/draw sesudah tabrakan
  diabaikan (TP A.24 menunjukkan besarnya ~0,06 derajat — kecil).
- Semua konstanta adalah nilai awal literatur Dr. Dave
  (lihat `RESEARCH.md`), **belum** hasil kalibrasi pengukuran.

## Aturan perubahan fisika

Perubahan konstanta/model fisika hanya sah bila: (1) ada alasan tertulis,
(2) pengujian regresi dijalankan sebelum–sesudah, (3) hasil perbandingan
dicatat. Agent dan kontributor dilarang mengubah konstanta fisika
"sembarangan" — lihat skill `opencue-physics` di `.opencode/skills/`.
