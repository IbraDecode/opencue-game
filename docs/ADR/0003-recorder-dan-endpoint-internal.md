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
   kriptografis per pertandingan.
4. **Replay belum menjadi bukti anti-cheat**: rekaman tidak
   ditandatangani, disimpan server hanya di memori proses, dan
   `replay_hash` pada backend adalah hash opaque yang tidak
   diverifikasi backend terhadap isi rekaman. Mengklaim sebaliknya
   dilarang dokumentasi proyek sampai rantai asal-usul server-side
   (hash kanonik + tanda tangan + salinan server) dibangun.

## Konsekuensi

- Recorder yang memuat foul + ball-in-hand + config non-default
  harus dapat diputar ulang sampai `final_state` sama (teruji).
- Keputusan recorder masa depan wajib memutuskan: manifest
  `config_version -> hash(physics_config)` di verifier, tanda
  tangan rekaman, persistensi server, dan pengikatan match backend
  <-> sesi Godot (peserta + nomor urut) sebelum endpoint internal
  dipakai dari server sungguhan.
- Token reconnect lobby tetap penanda resync prototype yang dapat
  ditebak (bukan kontrol akses) — lihat ADR 0002 dan docs/06.
