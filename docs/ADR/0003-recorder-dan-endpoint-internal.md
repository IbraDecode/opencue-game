# ADR 0003 — Recorder Replay v2 dan Endpoint Hasil Internal

- Status: **Diterima** (keputusan sprint hardening Phase 5/6, 8 Desember 2026)
- Pemilik keputusan: Ibra Ramdan (ANOMALYID)
- Konteks: audit arsitek atas recorder, snapshot v2, dan endpoint
  internal setelah sprint server loopback + backend Phase 6.

## Keputusan

1. **Format rekaman v2** adalah satu-satunya format tulis baru:
   `initial_state` (snapshot v2), `physics_config` penuh (23 field),
   `actions` bertipe (`shot` berisi canonical_shot terkuantisasi,
   `place` berisi posisi), dan `final_state`. Replay v1 lama tetap
   dapat diputar dengan config default. `config_version` adalah
   gerbang versi format/penolakan ketidakcocokan — **bukan** sidik
   jari config; otoritas numerik replay adalah `physics_config`
   di dalam berkas, yang hanya lolos bila seluruh field lengkap,
   finite, dan dalam rentang masuk akal yang divalidasi `replay()`.
2. **Dedicated server wajib merekam**: jalur server fail-closed —
   tembakan/penempatan tanpa recorder aktif ditolak, tidak pernah
   dijalankan tanpa tercatat. `replay_json` disiarkan pada setiap
   `shot_result` selama prototype loopback (ukuran JSON penuh);
   pengiriman hanya pada tembakan penutup adalah optimasi lanjutan.
3. **Endpoint internal backend** (`POST /internal/matches/{id}/result`,
   header `X-Server-Token`) adalah jalur hasil target dari dedicated
   server Godot dan **bypasses konfirmasi dua peserta** secara
   disengaja. Ia nonaktif (503) bila token env kosong; tokennya
   adalah shared secret tunggal prototype — bukan bukti asal-usul
   kriptografis per pertandingan. Producer Godot untuk jalur ini
   kini **ada**: komponen `BackendReporter` dihubungkan dari
   `server_main` dan berjalan saat pertandingan selesai (*game over*)
   bila binding prototype `OPENCUE_BACKEND_MATCH_ID` terkonfigurasi;
   ia menghitung hash SHA-256 atas `replay_json` kanonik recorder
   server — string persis yang dihasilkan recorder untuk rekaman
   itu — lalu mengirimkan hasil beserta hash tersebut ke endpoint
   internal. Binding `match_id` lewat env itu masih
   **prototype loopback, bukan pengikatan sesi-akun**: ia tidak
   membuktikan bahwa sesi Godot dan match backend adalah
   pertandingan yang sama dengan peserta yang sama. Bila env itu
   tidak terkonfigurasi, tidak ada laporan ke backend dan perilaku
   server lama tetap berlaku.
4. **Replay belum menjadi bukti anti-cheat**: rekaman tidak
   ditandatangani, disimpan server hanya di memori proses, dan
   `replay_hash` pada backend kini **wajib berformat SHA-256 hex 64
   karakter**, tetapi format itu tidak diverifikasi backend terhadap
   isi rekaman — backend tidak mensimulasikan bola dan tidak
   membuktikan bahwa hash yang diterimanya cocok dengan rekaman
   pertandingan tertentu. Hash yang berformat benar dengan demikian
   bukan bukti asal-usul atau isi. Mengklaim sebaliknya dilarang
   dokumentasi proyek sampai rantai asal-usul server-side (tanda
   tangan rekaman + salinan server yang persisten + verifikasi
   asal-usul) dibangun; hash kanonik dari sisi producer saja tidak
   menutup gerbang itu.

## Konsekuensi

- Recorder menangani aksi `place` (penempatan bola saat
  ball-in-hand) dan `physics_config` penuh, dan pertandingan penuh
  terbukti dapat direkam serta diputar ulang sampai `final_state`
  sama di suite fullgame sprint rantai bukti (hasil dinyatakan oleh
  pemimpin tim; dokumen ini tidak mencantumkan angka).
- Keputusan recorder masa depan wajib memutuskan: manifest
  `config_version -> hash(physics_config)` di verifier, tanda
  tangan rekaman, persistensi server, dan pengikatan match backend
  <-> sesi Godot (peserta + nomor urut) untuk pertandingan
  sungguhan sebelum endpoint internal dipakai dari server sungguhan
  sebagai bukti hasil. Binding `match_id` lewat env pada sprint ini
  adalah prototype loopback, bukan pengikatan tersebut.
- Token reconnect lobby tetap penanda resync prototype yang dapat
  ditebak (bukan kontrol akses) — lihat ADR 0002 dan docs/06.

## Status setelah sprint rantai bukti

Bagian ini membedakan dengan jujur apa yang sudah terhubung pada
sprint rantai bukti dari apa yang masih menjadi gerbang. Hasil
pengujian sprint ini dinyatakan oleh pemimpin tim; bagian ini tidak
mencantumkan angka jumlah pemeriksaan.

### Sudah terhubung end-to-end (dalam cakupan harness sprint ini)

- **Producer Godot**: `BackendReporter` beserta wiring di
  `server_main` saat *game over* kini ada. Bila
  `OPENCUE_BACKEND_MATCH_ID` terkonfigurasi, hash SHA-256 dihitung
  atas `replay_json` kanonik recorder server — string yang sama
  persis yang dihasilkan recorder untuk rekaman itu — dan dikirim
  bersama hasil pertandingan ke endpoint internal. Bila env itu
  tidak terkonfigurasi, perilaku lama tetap berlaku (tidak ada
  laporan ke backend).
- **Endpoint internal backend**: `replay_hash` kini wajib berformat
  SHA-256 hex 64 karakter, dan hasil jalur internal tersimpan
  dengan `result_source = 'dedicated_server'` beserta hash tersebut.
- **Rantai reporter -> endpoint -> tersimpan** terhubung
  end-to-end dalam harness bukti server
  (`tools/run-server-proof-test.sh`). Probe reporter yang dipakai
  harness itu, `tests/server/probe_reporter.gd`, memakai **rekaman
  sesi lokalnya sendiri** — jadi yang terbukti adalah keterhubungan
  rantai tersebut, bukan laporan dari pertandingan sungguhan.
- **Recorder**: menangani `place` dan `physics_config` penuh, dan
  pertandingan penuh terbukti dapat diputar ulang di suite fullgame
  recorder (hasil dinyatakan oleh pemimpin tim).

### Masih gerbang (belum selesai)

- **Asal-usul match backend <-> sesi Godot untuk pertandingan
  sungguhan**: binding `match_id` masih lewat env
  `OPENCUE_BACKEND_MATCH_ID` (prototype loopback). Belum ada
  pengikatan yang membuktikan bahwa sesi Godot, peserta, dan match
  backend adalah pertandingan sungguhan yang sama — dan belum ada
  pertandingan sungguhan yang dibuktikan laporannya oleh uji sprint
  ini (probe reporter memakai rekaman sesi lokalnya).
- **Tanda tangan rekaman**: replay belum ditandatangani. Validasi
  format 64-hex di backend bukan verifikasi isi dan bukan bukti
  asal-usul kriptografis.
- **Persistensi server**: rekaman server masih hanya hidup di
  memori proses; belum ada salinan server persisten yang dapat
  diaudit belakangan.
