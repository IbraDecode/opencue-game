# ADR 0001 — Godot sebagai Engine, Fisika Billiard Kustom sebagai Modul Terpisah

- Status: **Diterima** (Phase 0)
- Tanggal: 7 Desember 2026
- Pemilik keputusan: Ibra Ramdan (ANOMALYID)

## Konteks

OpenCue adalah game billiard open-source lintas platform (Android,
Windows, Linux, macOS) yang membutuhkan fisika sangat presisi
(tabrakan, spin, gesekan, cushion), multiplayer kompetitif yang adil,
dan basis kontributor komunitas jangka panjang. Lisensi harus terbuka
penuh agar komunitas dapat mengembangkan proyeknya.

## Keputusan

1. **Godot 4.x** sebagai engine game client (rendering, scene, UI,
   audio, input, ekspor platform, dedicated server headless).
2. **Simulasi billiard adalah modul kustom dengan fixed timestep**,
   terpisah dari physics bawaan engine dan dari rendering. Hasil
   simulasi harus dapat diuji deterministik dan diregresikan.
3. Bahasa utama **GDScript**; C# hanya opsional bila kebutuhan nyata
   muncul. Backend terpisah dalam Go (diputuskan di ADR lanjutan saat
   Phase 6).

## Fakta terverifikasi yang mendukung keputusan

- Godot berlisensi **MIT** (GitHub API, `godotengine/godot`, diverifikasi
  7 Des 2026 — lihat `../RESEARCH.md`).
- Rilis stabil yang terverifikasi saat keputusan dibuat:
  **4.7.2-stable**; kerangka proyek di `game/` berhasil dibuka headless
  oleh biner resmi versi tersebut (exit 0).
- Fisika bawaan engine umum tidak dirancang untuk presisi billiard
  (spin terhadap permukaan, perilaku cushion, determinisme regressive);
  karena itu modul kustom dipilih, dengan physics laboratory sebagai
  alat kalibrasi (rancangan di `../04-PHYSICS-ENGINE.md`).

## Konsekuensi

- Tim harus menulis dan menguji fisika sendiri (biaya awal lebih besar,
  tetapi kendali penuh atas determinisme dan regresi).
- Model referensi dari proyek lain hanya boleh dipakai sesuai lisensinya;
  khususnya `tailuge/billiards` (GPL-3.0) hanya dipelajari modelnya,
  tidak disalin kodenya.
- Fisika harus bebas dari ketergantungan rendering/networking agar dapat
  dipakai ulang oleh AI (rollout) dan server authoritative.

## Alternatif yang dipertimbangkan

- Engine komersial lain: tidak dipilih karena tujuan open-source
  komunitas jangka panjang dan keluwesan lisensi/tanpa vendor lock-in.
- Physics bawaan engine apa adanya: ditolak karena presisi dan
  determinisme billiard tidak terjamin serta sulit diuji regresi.
