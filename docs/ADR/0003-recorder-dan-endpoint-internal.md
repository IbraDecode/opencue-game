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

## Keputusan assignment sprint ini (tim-match-binding)

Subseksi ini **melengkapi dan memperketat** butir 3 dan 4 di atas
untuk pertandingan yang memakai mode assignment sprint binding ini.
Jalur lama tanpa assignment (binding `match_id` lewat env saja)
tetap dibaca sebagai prototype loopback seperti tertulis di atas.

1. **Match backend memiliki assignment record.** Setiap match yang
   memakai binding assignment mempunyai tepat satu assignment
   record yang memuat kedua peserta, mode pertandingan, satu
   token gabung (*join token*) mentah per pemain
   (`join_token_player1`/`join_token_player2`), dan *expiry*
   (masa berlaku satu jam sejak assignment dibuat). Record ini
   dibuat secara *lazy* pada panggilan peserta pertama yang
   mengembalikan assignment secara idempoten. Tabel
   penyimpanannya, kolom `matches.replay_signature`, endpoint
   peserta, dan endpoint internal assignment dicatat di
   `docs/12-DATABASE.md` dan `docs/07-BACKEND.md`.
2. **Server Godot mengambil assignment dan memverifikasi token saat
   hello.** Pada mode assignment, dedicated server mengambil
   assignment lewat endpoint internal
   (`GET /internal/matches/{id}/assignment`, header
   `X-Server-Token`) dan memverifikasi token gabung yang disajikan
   klien saat hello dengan membandingkan SHA-256 token terhadap
   `token_hash_player1`/`token_hash_player2` assignment. Pada mode
   assignment, **slot ditentukan oleh token** yang lolos
   verifikasi — bukan oleh urutan connect. Token yang salah atau
   bukan milik peserta match itu tidak memberikan slot (peer
   ditolak). Pengambilan assignment yang gagal pada mode binding
   membuat server fail-closed (keluar tanpa bind), bukan turun ke
   mode loopback lama.
3. **Replay server kini persisten ke berkas.** Pada setiap tembakan sukses,
   replay server ditulis ke satu berkas JSON di dalam direktori
   yang ditentukan env `OPENCUE_REPLAY_DIR` (default
   `user://replays/server` bila env itu kosong), disertai berkas
   `.sig` berisi tanda tangan hasil. Ini menutup batas "salinan
   server hanya hidup di memori proses" dalam cakupan prototype
   loopback sprint ini.
4. **Hasil internal kini ditandatangani HMAC.** Laporan hasil ke
   endpoint internal wajib membawa `replay_signature`, yaitu HMAC
   atas tuple persis
   `(match_id|winner|replay_hash|config_version)`. Backend
   menyimpan tanda tangan itu pada kolom
   `matches.replay_signature` (rincian field dan verifikasinya di
   `docs/07-BACKEND.md`).

### Batas yang masih terbuka setelah keputusan ini

- **Token mentah assignment masih tersimpan di basis data pada
  prototype ini.** Itu batas yang disengaja dicatat, bukan desain
  akhir: desain targetnya token gabung hanya dikembalikan sekali
  kepada peserta yang berhak dan basis data hanya menyimpan
  hash-nya.
- **Expiry assignment belum ditegakkan.** Masa berlaku satu jam
  dicatat pada `expires_at` dan diteruskan ke dedicated server,
  tetapi backend tidak memvalidasi ulang kedaluwarsa token pada
  sprint ini dan server hanya mewajibkan field itu ada. Penegakan
  expiry adalah pekerjaan lanjutan.
- **Token lobby reconnect tetap dapat ditebak.** Token reconnect
  per slot pada lobby loopback tetap penanda resync prototype,
  bukan kontrol akses (lihat ADR 0002 dan `docs/06-MULTIPLAYER.md`).
  Join token assignment pada subseksi ini tidak mengubah batas
  token reconnect tersebut.
- **Binding ini masih satu server loopback.** Sprint ini tidak
  membangun assignment per-instance dengan peluncuran satu proses
  server khusus per match; satu proses server loopback tetap
  melayani binding assignment pada cakupan sprint ini.
- **Replay belum terverifikasi backend terhadap isi.** Backend Go
  tetap tidak mensimulasikan bola, tidak membaca berkas replay di
  server, dan tidak membuktikan bahwa `replay_hash` cocok dengan
  isi replay pertandingan tertentu. Tanda tangan HMAC di atas
  hanya mengikat tuple hasil yang dikirimkan; ia bukan verifikasi
  isi replay dan bukan bukti anti-cheat yang selesai.

## Keputusan per-instance sprint ini

Subseksi ini mencatat keputusan sprint per-instance. **Status
implementasi pada pembacaan terakhir dokumentasi ini: ditambahkan
sprint ini** — sisi server (env per-instance, persistensi tiap
tembakan sukses, reporter membawa `replay_json`), kolom
`replay_json` pada store backend, handler penerimaan hasil internal
beserta route `GET /internal/matches/{id}/replay`, verifier replay
mandiri (`MatchRecorder.verify_replay_text` beserta CLI berkasnya),
dan harness `tools/run-instance-proof-test.sh` sudah teramati di
kode. Fondasi yang sudah ada sebelum sprint ini adalah mode
assignment sprint binding di atas (`OPENCUE_BACKEND_MATCH_ID`, token
server di `GODOT_SERVER_TOKEN`, direktori replay
`OPENCUE_REPLAY_DIR`, serta persistensi replay server saat game over
disertai berkas `.sig`). Keputusan sprint ini:

1. **Satu proses server per match lewat env assignment.** Peluncuran
   dedicated server ditujukan satu proses untuk satu match, dengan
   binding prototype per-instance yang disuntikkan saat launch:
   `match_id` (env `OPENCUE_BACKEND_MATCH_ID`), token server
   (`GODOT_SERVER_TOKEN`, juga kunci HMAC hasil dan header
   `X-Server-Token`), dan direktori replay (`OPENCUE_REPLAY_DIR`).
   Env per-instance lain yang dimaksud mode ini adalah
   `OPENCUE_EXIT_AFTER_REPORT` (persis "1": proses keluar sesudah
   laporan backend sukses) dan `OPENCUE_MATCH_DEADLINE_SEC` (detik:
   proses keluar karena timeout bila batas terlampaui sebelum
   pertandingan selesai).
2. **Replay persisten server ditulis tiap tembakan sukses.** Salinan
   replay server ditulis ke direktori replay pada setiap tembakan
   sukses sesudah broadcast `shot_result` (bukan hanya saat game
   over seperti sprint binding sebelumnya), disertai berkas `.sig`
   berisi tanda tangan hasil untuk tembakan itu.
3. **Verifier replay mandiri.** Verifikasi bukti dilakukan verifier
   tersendiri di luar backend dan di luar proses server yang
   memainkan pertandingan: format v2 saja yang diterima sebagai
   bukti, hash SHA-256 dihitung atas string `replay_json` persis
   (string yang sama dengan yang disiarkan/dihash recorder) dan
   dibandingkan dengan `replay_hash` yang dilaporkan, serta
   `replay_signature` diverifikasi terhadap tuple hasil yang
   dikirimkan. Implementasinya adalah fungsi statis mandiri
   `MatchRecorder.verify_replay_text(...)` (menolak v1 untuk bukti,
   memeriksa putar ulang terhadap `final_state`, dan menolak
   winner 0 yang belum game over) dengan CLI berkas
   `tests/server/run_verifier_cli.gd` untuk berkas replay server
   persisten beserta `.sig`-nya.
4. **Backend menyimpan dan menyediakan isi replay.** Backend
   menyimpan `replay_json` pada hasil internal (kolom
   `matches.replay_json`, lihat `docs/12-DATABASE.md`) dan
   menyediakannya lewat endpoint internal
   `GET /internal/matches/{id}/replay` dengan pola pengamanan
   endpoint internal yang sudah ada (`X-Server-Token`): responsnya
   memuat ringkasan hasil beserta `replay_json` tersimpan apa
   adanya — satu-satunya respons yang memuat field itu — dan
   membalas 404 bila match tidak ada atau replay-nya belum
   tersimpan (lihat `docs/07-BACKEND.md`).

### Batas terbuka per-instance

- **Belum ada orchestrator multi-match.** Satu proses server per
  match adalah binding prototype per-instance; belum ada komponen
  yang meluncurkan, mengawasi, dan memanen banyak proses server
  per match secara terorkestrasi.
- **Tanda tangan memakai shared secret yang sama dengan token
  server.** HMAC `replay_signature` memakai `GODOT_SERVER_TOKEN`
  yang sama dengan token `X-Server-Token` pada endpoint internal —
  shared secret tunggal prototype, bukan kunci per pertandingan.
- **Verifier belum menjadi syarat wajib sebelum hasil diterima
  backend.** Backend hanya memverifikasi HMAC atas tuple hasil;
  backend tetap tidak memverifikasi isi replay (tidak mensimulasikan
  bola dan tidak memeriksa bahwa `replay_hash`/`replay_json` yang
  diterima cocok dengan rekaman pertandingan tertentu). Verifier
  mandiri pada butir 3 di atas adalah pemeriksaan bukti tersendiri,
  bukan gerbang penerimaan backend pada keputusan ini.

### Status implementasi per-instance pada pembacaan terakhir

- Sudah teramati di kode: pengambilan assignment lewat env
  `OPENCUE_BACKEND_MATCH_ID`, token server `GODOT_SERVER_TOKEN`,
  direktori replay `OPENCUE_REPLAY_DIR`, laporan hasil internal
  bertanda tangan HMAC, env per-instance
  `OPENCUE_EXIT_AFTER_REPORT` (nilai persis "1": keluar dengan kode
  0 hanya sesudah laporan backend sukses) dan
  `OPENCUE_MATCH_DEADLINE_SEC` (detik > 0: keluar dengan kode 2 bila
  batas sejak start terlampaui sebelum pertandingan selesai;
  pertandingan yang sudah game over tidak di-timeout oleh jalur
  deadline ini) pada `server_main`, penulisan replay persisten
  server pada **setiap tembakan sukses** beserta `.sig` sesudah
  broadcast `shot_result`, reporter yang membawa `replay_json`
  string persis pada laporan hasil, kolom `replay_json` (beserta
  `config_version`) pada store/migrasi backend, handler backend
  yang menerima `replay_json` opsional pada body hasil internal dan
  route `GET /internal/matches/{id}/replay`, verifier replay
  mandiri, serta berkas harness
  `tools/run-instance-proof-test.sh`.

## Keputusan orkestrasi sprint ini (tim-orchestrated-proof)

Subseksi ini mencatat keputusan sprint orkestrasi. Ia melengkapi
subseksi per-instance di atas untuk satu pertandingan yang
diluncurkan orkestrator/harness eksternal proses. **Status
implementasi pada pembacaan terakhir dokumentasi ini dicatat
eksplisit per butir**: env per-instance pada `server_main`
(`OPENCUE_BACKEND_MATCH_ID`, `GODOT_SERVER_TOKEN`,
`OPENCUE_REPLAY_DIR`, `OPENCUE_EXIT_AFTER_REPORT`, dan
`OPENCUE_MATCH_DEADLINE_SEC`), mode selfplay (`OPENCUE_SELFPLAY`),
verifikasi hash isi replay di backend, dan harness orkestrasi
`tools/run-orchestrated-match-test.sh` sudah teramati di kode
(rincian status ada di akhir subseksi ini). Keputusan sprint ini:

1. **Satu proses server per match diluncurkan orkestrator dengan
   env assignment (binding prototype per-instance).** Peluncuran
   dedicated server ditujukan satu proses untuk satu match, dengan
   binding prototype per-instance yang disuntikkan orkestrator atau
   harness peluncur saat launch: `match_id` (env
   `OPENCUE_BACKEND_MATCH_ID`), token server (`GODOT_SERVER_TOKEN`,
   juga kunci HMAC hasil dan header `X-Server-Token`), direktori
   replay (`OPENCUE_REPLAY_DIR`), `OPENCUE_EXIT_AFTER_REPORT`, dan
   `OPENCUE_MATCH_DEADLINE_SEC`. Ini tetap binding prototype
   per-instance, bukan orkestrasi multi-match dan bukan pengikatan
   sesi-akun produksi.
2. **Mode selfplay server memainkan pertandingan penuh dari kedua
   sisi dengan planner.** Pada mode ini (env `OPENCUE_SELFPLAY`
   persis "1") proses server sendiri memulai pertandingan tanpa
   menunggu klien sesudah bind (assignment backend sudah termuat
   pada mode binding, atau langsung pada mode loopback), lalu
   memainkan pertandingan penuh dari kedua sisi: planner memilih
   tembakan pada giliran masing-masing dan tembakan/penempatan
   dijalankan lewat recorder kanonik yang sama dengan jalur RPC,
   sehingga replay persisten dan laporan hasil mengikuti jalur
   yang ada (selesai normal lewat laporan backend; proses keluar
   sendiri hanya bila `OPENCUE_EXIT_AFTER_REPORT` disetel). Mode
   ini dinyatakan **jelas sebagai bukti rantai, bukan pertandingan
   dua pemain jaringan**: kedua sisi digerakkan satu proses server
   yang sama, tidak ada dua klien jaringan yang bergabung dengan
   token masing-masing, dan keberhasilannya tidak membuktikan
   jalur dua pemain jaringan — jalur jaringan yang ada tetap klien
   join token seperti pada alur per-instance di atas.
3. **Backend memverifikasi isi replay pada taraf hash.** Untuk
   hasil `dedicated_server`, `replay_json` pada internal result
   **wajib non-kosong** dan backend memverifikasi isi replay pada
   taraf hash: `SHA-256(replay_json persis) == replay_hash`.
   `replay_json` kosong atau hash yang tidak cocok ditolak (400)
   dan match tidak diselesaikan lewat jalur internal — bukan
   disimpan sebagai `NULL`. Pemeriksaan ini berjalan sesudah
   verifikasi HMAC lolos; `replay_json` tetap tidak ikut dalam
   pesan HMAC. Verifikasi ini hanya taraf hash atas string yang
   diterima; ia bukan simulasi bola oleh backend, bukan putar
   ulang replay, dan bukan verifikasi bukti replay penuh.
4. **Verifier Godot tetap gerbang bukti terpisah.** Pemeriksaan
   bukti penuh tetap dilakukan verifier mandiri di luar backend
   dan di luar proses server yang memainkan pertandingan
   (`MatchRecorder.verify_replay_text` beserta CLI berkasnya;
   format v2 saja sebagai bukti, hash atas string `replay_json`
   persis, putar ulang harus mereproduksi `final_state`, winner
   harus game over, dan `replay_signature` diverifikasi terhadap
   tuple hasil — dengan domain winner tanda tangan adalah
   `player_id` backend bila pemanggil meneruskan
   `backend_winner_id`, bukan slot sesi). Penerimaan hasil oleh
   backend tidak dinyatakan sebagai verifikasi bukti verifier.

### Batas terbuka orkestrasi

- **Tanda tangan per-instance/subkunci belum ada.** HMAC
  `replay_signature` sprint ini masih memakai shared secret yang
  sama dengan token server (`GODOT_SERVER_TOKEN`/`X-Server-Token`),
  bukan kunci per pertandingan atau subkunci per-instance.
- **Salinan replay server di backend terverifikasi isinya oleh
  verifier terpisah.** Isi `matches.replay_json` yang disimpan
  backend dan disediakan lewat `GET /internal/matches/{id}/replay`
  hanya dapat dinyatakan terverifikasi isinya bila verifier
  terpisah memeriksanya; penerimaan backend atas tuple hasil dan
  pemeriksaan hash taraf backend (butir 3) bukan pengganti
  verifikasi bukti verifier itu.
- **Orkestrasi multi-match belum ada.** Peluncuran satu proses
  server untuk satu match oleh orkestrator/harness bukan
  orkestrator multi-match: belum ada komponen yang meluncurkan,
  mengawasi, dan memanen banyak proses server per match secara
  terorkestrasi.

### Status implementasi orkestrasi pada pembacaan terakhir

- Sudah teramati di kode: env per-instance pada `server_main`
  (`OPENCUE_BACKEND_MATCH_ID`, `GODOT_SERVER_TOKEN`,
  `OPENCUE_REPLAY_DIR`, `OPENCUE_EXIT_AFTER_REPORT`, dan
  `OPENCUE_MATCH_DEADLINE_SEC`), mode selfplay `OPENCUE_SELFPLAY`
  pada `server_main` (planner dari kedua sisi lewat jalur recorder
  kanonik yang sama), persistensi replay server tiap tembakan
  sukses, reporter yang membawa `replay_json`, handler hasil
  internal — kini dengan `replay_json` wajib non-kosong dan
  pemeriksaan `SHA-256(replay_json) == replay_hash` sesudah HMAC —
  beserta route `GET /internal/matches/{id}/replay`, verifier
  mandiri termasuk domain winner backend (`backend_winner_id`),
  dan harness orkestrasi `tools/run-orchestrated-match-test.sh`
  (meluncurkan satu proses server per match dengan env assignment
  termasuk `OPENCUE_SELFPLAY=1`, lalu membaca hasil backend dan
  menjalankan verifier CLI sebagai tahap terpisah).
  Peluncuran satu proses per match oleh orkestrator/harness pada
  sprint ini tetap keputusan/binding per-instance lewat env di
  atas, bukan orkestrasi multi-match.

## Keputusan gerbang verifikasi sprint ini (tim-verify-gate)

Subseksi ini menambah keputusan gerbang verifikasi dua fase untuk
hasil `dedicated_server`. Status implementasi pada pembacaan
terakhir dicatat eksplisit pada butir 4 di bawah; keputusan ini
tidak mengklaim hasil pengujian apa pun — hasil verifikasi
dinyatakan oleh pemimpin tim.

1. **Hasil server berstatus `pending_verification` sebelum Elo.**
   Hasil yang dilaporkan dedicated server melalui endpoint internal
   tidak langsung berstatus `finished`: pada fase perekaman store
   menyetel `status` dan `verification_status` menjadi
   `pending_verification`, mencatat pemenang versi server pada
   `server_winner_id` (0 untuk seri; `winner_id` publik ikut
   diisi pada fase ini, `NULL` untuk seri), dan tidak menerapkan
   Elo/statistik/`ranking_history`. Status `finished` beserta
   penerapan Elo/statistik hanya diterapkan pada fase kedua
   sesudah atestasi verifier diterima backend
   (`verification_status` menjadi `verified`); atestasi yang
   menolak mengubah status menjadi `rejected_verification`
   (`verification_status` menjadi `rejected`) tanpa penerapan
   Elo. Selama `pending_verification`/`rejected_verification`,
   jalur peserta tidak dapat menimpa hasil server itu di store.
   Rincian endpoint atestasinya ada di `docs/07-BACKEND.md`,
   kolom penyimpannya di `docs/12-DATABASE.md`, dan alurnya di
   `docs/06-MULTIPLAYER.md`.
2. **Verifier memeriksa manifest config di samping replay dan
   tanda tangan.** Selain putar ulang replay terhadap
   `final_state`, format v2 sebagai bukti, hash atas `replay_json`
   persis, dan verifikasi `replay_signature`, verifier wajib
   memeriksa manifest config: pemetaan
   `config_version -> sidik jari(physics_config)`. Artinya, untuk
   `config_version` yang dibawa replay/hasil, sidik jari yang
   dihitung atas `physics_config` replay harus cocok dengan entri
   manifest untuk versi itu; ketidakcocokan ditolak. Keputusan ini
   melengkapi butir 1 di keputusan awal ADR ini (bahwa
   `config_version` sendiri **bukan** sidik jari): versi hanya
   menjadi kunci manifest, dan nilai `physics_config` replaylah
   yang harus menghasilkan sidik jari yang terdaftar untuk versi
   tersebut. Implementasi manifest yang teramati pada pembacaan
   terakhir adalah `CONFIG_MANIFEST` manual di recorder dengan
   kunci versi sesi kini, dan sidik jari `config_fingerprint`
   adalah SHA-256 atas representasi kanonik `field=value;` untuk
   seluruh field `PhysicsConfig` terurut nama field dengan nilai
   `str(value)` GDScript apa adanya. Gerbangnya fail-closed:
   versi tanpa entri manifest atau sidik jari yang berbeda
   menolak verifikasi sebagai penolakan tersendiri, terpisah dari
   keberhasilan putar ulang. Batasnya dicatat kode sumbernya
   sendiri: representasi `str(value)` hanya stabil dalam satu
   build yang sama, jadi manifest dan sidik jari ini hanya
   berlaku untuk build yang menghitungnya; kesamaan lintas
   build/platform **BELUM TERVERIFIKASI**.
3. **Atestasi sprint ini adalah self-attestation prototype oleh
   proses server yang sama.** Pada cakupan keputusan sprint ini,
   atestasi dilakukan proses dedicated server yang sama yang
   memainkan pertandingan dan melaporkan hasilnya — bukan proses
   verifier terpisah yang independen. Batas ini dinyatakan eksplisit:
   self-attestation hanya membuktikan proses yang sama menjalankan
   pemeriksaan replay+manifest+tanda tangan sebelum meminta
   penyelesaian; ia tidak menutup risiko proses itu sendiri,
   karena produsen dan pengatestasi adalah proses yang sama.
   **Verifier proses terpisah adalah gerbang berikutnya** dan
   bukan bagian yang sudah selesai pada keputusan sprint ini.
   Mekanisme self-attestation yang teramati pada pembacaan
   terakhir adalah opt-in lewat env `OPENCUE_VERIFY_AFTER_REPORT`
   (persis "1") pada dedicated server mode binding: sesudah
   laporan hasil sukses, proses server yang sama menjalankan
   `MatchRecorder.verify_replay_text` atas `replay_json` persis
   yang dilaporkan (dengan winner backend), lalu reporter-nya
   mengirim `POST /internal/matches/{id}/verify` dengan header
   `X-Server-Token` dan body `verdict` + `verifier_instance_id`
   (`verified` hanya bila pemeriksaan lokal lolos, selain itu
   `rejected` — atestasi penolakan tetap dikirim agar backend
   mencatatnya; instance id dari env `OPENCUE_INSTANCE_ID`,
   kosong menjadi default `server-self-verify-1`). Tanpa env
   verify itu server tidak mengatestasi dan hasil yang sudah
   direkam backend tetap menunggu di `pending_verification`.
4. **Status implementasi pada pembacaan terakhir: teramati di
   kode per komponen berikut.** (a) Store dua fase —
   `FinishMatchFromServer` kini hanya merekam fase pertama
   menjadi `pending_verification` tanpa Elo,
   `ApplyServerVerification` menerapkan fase kedua (`verified`
   -> `finished` + Elo dari `server_winner_id`, `rejected` ->
   `rejected_verification` tanpa Elo), jalur peserta di store
   ditolak menimpa match
   `pending_verification`/`rejected_verification`, dan kolom
   `verification_status`/`server_winner_id` ada di DDL dan
   struktur `Match`; (b) gerbang manifest di
   `MatchRecorder.verify_replay_text` beserta
   `config_fingerprint`/`CONFIG_MANIFEST`; (c) handler dan
   routing backend untuk `POST /internal/matches/{id}/verify`
   (`InternalVerify`, pola token server yang sama: env kosong
   503, token salah 401; verdict selain
   `verified`/`rejected` atau `verifier_instance_id` kosong/
   lebih dari 64 karakter ditolak 400; match yang tidak sedang
   `pending_verification` membalas 409; match tidak ada 404) —
   handler ini tetap tidak mensimulasikan/memutar ulang replay,
   `verifier_instance_id` divalidasi tetapi tidak disimpan
   store; (d) sisi producer Godot — `server_main` mode
   `OPENCUE_VERIFY_AFTER_REPORT` dan
   `BackendReporter.attest_verification_async` yang mengirim
   atestasi ke endpoint verify; dan (e) harness orkestrasi dan
   harness server-proof yang teramati mensyaratkan gerbang itu
   serta membaca `finished` +
   `verification_status = verified` sesudahnya. Dokumen ini
   tidak mengklaim hasil pengujian apa pun untuk gerbang ini;
   hasil verifikasi dinyatakan oleh pemimpin tim.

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

Catatan pelengkap: tiga gerbang di atas adalah status sprint rantai
bukti. Keputusan assignment sprint binding ini (subseksi
"Keputusan assignment sprint ini" di atas) memperketat ketiganya
untuk mode assignment — binding peserta lewat assignment record,
tanda tangan HMAC hasil internal, dan persistensi replay server ke
`OPENCUE_REPLAY_DIR` — dengan batas terbuka yang dinyatakan eksplisit
di subseksi tersebut.
