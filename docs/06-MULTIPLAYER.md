# 06 — Multiplayer

**Status: Phase 5 BERLANGSUNG — prototype dedicated server loopback
SUDAH dibangun sprint ini. Dokumen ini tidak menyatakan hasil uji
lulus; verifikasi dinyatakan oleh pemimpin tim. Multiplayer internet
tetap BELUM berfungsi.** Seam `MatchSession` sudah ada dan, setelah
migrasi sprint ini, dipakai playable sebagai pemilik tunggal simulasi
+ rules lokal. Di atas seam itulah prototype server-authoritative
loopback sprint ini dibangun: server headless di
`game/server/server_main.tscn`, lobby 2 pemain, tembakan divalidasi
sesi server, dan snapshot otoritatif disiarkan ke klien. Fitur berikut
dirancang sejak awal agar arsitektur client tidak mengasumsikan
permainan lokal abadi.

## Status implementasi (jujur)

- **Sudah ada:** seam `MatchSession` sebagai pemilik tunggal satu
  simulasi dan satu rules untuk satu pertandingan. Setelah migrasi
  sprint ini, playable memakainya untuk permainan lokal, sehingga
  jalur tembak lokal tidak lagi tersebar di luar sesi.
- **Sudah dibangun sprint ini (prototype loopback):** dedicated server
  Godot headless di `game/server/server_main.tscn` dengan port dari
  env `OPENCUE_PORT` (default 7000), lobby 2 pemain, dan jalur
  tembakan server-authoritative: klien mengirim parameter tembakan,
  sesi server memvalidasi dan mensimulasikannya, lalu snapshot
  otoritatif (JSON dari sesi server; bentuk lengkapnya snapshot state
  v2 pada bagian di bawah) disiarkan ke klien. Klien tidak
  mensimulasikan hasil pertandingan. Dokumen ini **tidak** mengklaim
  hasil uji lulus — pemimpin tim yang menyatakan verifikasinya.
  Cakupannya loopback/LAN saja, bukan multiplayer internet.
- **Sudah dibangun sprint ini (prototype loopback):** reconnect token
  per slot dan snapshot state v2 (lihat bagian "Snapshot state v2 dan
  reconnect (prototype)"). Reconnect ini **bukan** resume pertandingan
  yang sama: sesi di-reset saat lawan putus, dan token hanya memicu
  pengiriman state terkini ke klien yang menyajikannya (pada mode
  lobby tanpa assignment, penugasan slot mengikuti urutan connect,
  bukan token; pada mode assignment sprint binding ini slot
  ditentukan token gabung — lihat subseksi binding di bawah).
- **Sudah dibangun sprint ini (prototype loopback):** recorder replay
  server — server merekam tembakan kanonik sesi dan hasil tembakan
  prototype disiarkan dengan `replay_json`; klien multiplayer loopback
  menyimpan replay pertandingan terakhir ke
  `user://replays/last_match.json` saat pertandingan selesai
  (*game over*). Rincian dan batas kejujurannya ada di bagian
  "Recorder replay server (prototype)" di bawah. Recorder playable
  lokal **belum terintegrasi**.
- **Sudah dibangun sprint rantai bukti (producer Godot):**
  `BackendReporter` yang terhubung dari `server_main` saat *game over*
  — bila `match_id` backend terkonfigurasi lewat env
  `OPENCUE_BACKEND_MATCH_ID`, hash SHA-256 atas `replay_json` kanonik
  recorder server dikirim ke endpoint internal backend (lihat
  `docs/07-BACKEND.md`); bila tidak terkonfigurasi, perilaku lama
  tetap berlaku. Binding lewat env itu masih prototype loopback,
  bukan pengikatan sesi Godot ke match/peserta akun backend untuk
  pertandingan sungguhan. Winner sesi adalah nomor slot; server
  memetakannya ke `player_id` backend lewat env
  `OPENCUE_BACKEND_PLAYER1_ID`/`OPENCUE_BACKEND_PLAYER2_ID` dan
  melewati pelaporan bila pemetaan itu belum lengkap.
- **Sudah dibangun sprint binding assignment (prototype loopback):**
  match backend kini memiliki satu assignment record per match
  (kedua peserta + mode + token gabung per pemain + *expiry* satu
  jam). Dedicated server
  mengambil assignment itu lewat endpoint internal dan
  memverifikasi join token (SHA-256) yang disajikan klien saat
  hello; pada mode assignment slot ditentukan token, bukan urutan
  connect. Replay server kini juga ditulis persisten ke berkas
  (direktori env `OPENCUE_REPLAY_DIR`), dan hasil internal
  ditandatangani HMAC atas
  `(match_id|winner|replay_hash|config_version)`. Batas terbukanya
  tetap dicatat: token mentah assignment masih tersimpan di basis
  data prototype, *expiry* assignment belum ditegakkan
  backend/server, token lobby reconnect tetap dapat ditebak, dan
  binding ini masih satu server loopback — bukan assignment
  per-instance dengan peluncuran server per match (lihat ADR 0003).
- **Sprint per-instance (ditambahkan sprint ini):** satu proses
  server per match dengan binding env saat launch (`match_id`, token
  server, direktori replay, `OPENCUE_EXIT_AFTER_REPORT`,
  `OPENCUE_MATCH_DEADLINE_SEC` pada `server_main`), penulisan replay
  persisten tiap tembakan sukses disertai `.sig`, reporter yang
  membawa `replay_json` pada laporan hasil, kolom `replay_json`
  pada store backend, handler hasil internal yang meneruskan isi
  replay itu, route `GET /internal/matches/{id}/replay`, dan
  verifier replay mandiri — semuanya sudah teramati di kode pada
  pembacaan terakhir dokumentasi ini. Fondasi sebelumnya adalah
  pengambilan assignment, verifikasi token gabung saat hello, dan
  laporan hasil internal bertanda tangan HMAC (lihat subseksi
  per-instance di bawah dan ADR 0003). Pada keputusan per-instance
  itu backend hanya memverifikasi HMAC, bukan isi replay.
- **Sprint orkestrasi (tim-orchestrated-proof):** alur per-instance
  di bawah kini juga mencakup peluncuran satu proses server per
  match oleh orkestrator/harness eksternal dengan env assignment
  dan mode selfplay sebagai alternatif bukti rantai (server
  memainkan pertandingan penuh dari kedua sisi dengan planner —
  bukan pertandingan dua pemain jaringan). Pada pembacaan terakhir
  dokumentasi ini mode selfplay **sudah teramati di kode** (env
  `OPENCUE_SELFPLAY` persis "1" pada `server_main.gd`), dan
  verifikasi hash isi replay di backend (`SHA-256(replay_json) ==
  replay_hash` sesudah HMAC, `replay_json` kosong ditolak untuk
  hasil dedicated server) **juga sudah teramati** di handler
  backend, dan harness orkestrasi
  `tools/run-orchestrated-match-test.sh` (peluncur satu proses per
  match dengan selfplay) sudah teramati ada — lihat subseksi alur
  per-instance di bawah dan ADR 0003.
- **Sprint gerbang verifikasi (tim-verify-gate — keputusan
  ditambahkan sprint ini; implementasi teramati parsial per
  komponen pada pembacaan terakhir):** alur dua fase sesudah
  laporan server adalah persist replay server, hash, tanda
  tangan, backend menyimpan hasil sebagai
  `pending_verification`, verifier memeriksa putar ulang replay
  sekaligus manifest config
  (`config_version -> sidik jari(physics_config)`) dan tanda
  tangan, lalu atestasi verifier membuka penyelesaian
  `finished`/Elo (lihat subseksi alur gerbang verifikasi di bawah
  dan ADR 0003). Sudah teramati di kode pada pembacaan terakhir:
  store dua fase (perekaman `pending_verification` tanpa Elo,
  fase kedua `verified`/`rejected`), gerbang manifest di
  verifier recorder, sisi producer Godot untuk atestasi
  (mode verify-after-report pada server + reporter), dan harness
  orkestrasi yang mensyaratkan `finished` +
  `verification_status = verified`. Yang belum teramati pada
  bacaan terakhir sesi dokumentasi ini adalah handler/route
  backend untuk endpoint verify itu sendiri, sehingga rantai
  dua fase belum dinyatakan terhubung end-to-end hanya dari
  bacaan ini. Atestasi pada keputusan sprint ini juga dinyatakan
  jujur sebagai self-attestation prototype oleh proses server
  yang sama, bukan verifikasi independen; verifier proses
  terpisah adalah gerbang berikutnya.
- **Belum ada:** lobby publik, matchmaking, dan ranking backend,
  spectator/late-join penuh, multiplayer internet-ready (prototype ini
  loopback/LAN saja), serta enkripsi dan autentikasi. Dengan kata
  lain, prototype loopback ini bukan berarti Phase 5 selesai dan
  bukan berarti pertandingan online publik sudah dapat dimainkan.
- **Sudah dikerjakan pada jalur sesi:** `config_version` untuk
  menandai konfigurasi pertandingan/replay, dan kuantisasi parameter
  tembakan ke grid tetap (lihat ADR 0002 dan bagian snapshot v2 di
  bawah). Penolakan parameter di luar batas tetap berlaku: parameter
  yang tidak sah ditolak, bukan di-clamp diam-diam.
- **Jalur animasi lokal (`step_frame`):** dipakai playable untuk
  menampilkan gerak bola per frame pada permainan lokal. Ini jalur
  visual lokal dan **tidak kompetitif**: hasil pertandingan online
  tidak boleh ditentukan dari jalur ini.
- **Jalur kanonik (`submit_shot`):** tembakan dijalankan sampai
  selesai lewat langkah substep bilangan bulat (`advance_steps`)
  di dalam `MatchSession`. Jalur inilah yang dirancang sebagai
  jalur replay/server menurut ADR 0002, dan prototype dedicated
  server loopback sprint ini memakainya di sisi server: hasil akhir
  datang dari snapshot otoritatif sesi server, bukan dari simulasi
  di klien.

## Fitur target

Quick Match, Private Room, Invite Friend, Room Code, Ranked Match,
Casual Match, Reconnect, Match Spectator, Match History, Rematch,
Player Reporting.

## Server-authoritative (keputusan arsitektur kunci)

Client **tidak** menentukan hasil akhir pertandingan:

1. Pemain mengatur arah, power, dan spin di client.
2. Client mengirim **parameter tembakan** ke server.
3. Server memvalidasi input (giliran, posisi bola, batas power/spin).
4. Server menjalankan simulasi fisika yang sama (modul kustom).
5. Server menentukan hasil dan status pertandingan.
6. Client menerima hasil dan menampilkannya sebagai animasi.

Dengan pola ini, pemain tidak bisa begitu saja mengirim hasil
pertandingan yang diinginkannya. Replay deterministik (dibangun dari
data tembakan + state simulasi) menjadi penguat anti-cheat sekaligus
fitur analisis.

## Snapshot state v2 dan reconnect (prototype)

**Status: prototype loopback yang dibangun sprint ini.** Bagian ini
tidak menyatakan hasil uji lulus — verifikasi dinyatakan oleh
pemimpin tim. Cakupannya tetap loopback/LAN, bukan multiplayer
internet.

### Isi snapshot state v2

Snapshot state v2 adalah paket data siap-JSON dari sesi server
(melalui `snapshot_state_data()`) yang membawa, dalam satu paket:

- **`balls`** — keadaan semua bola, dengan bentuk per bola yang sama
  seperti snapshot bola yang sudah ada (`id`, posisi, kecepatan,
  spin, `active`, `pocketed`).
- **Keadaan kompetisi lengkap** dari rules/sesi server — antara lain
  giliran pemain aktif, penugasan grup pemain, bola-bola yang sudah
  masuk, status selesai dan pemenang, serta flag sesi seperti break
  berikutnya dan ball-in-hand yang masih tertunda. Dengan paket ini
  klien yang terhubung sebagai pemain slot dapat menyelaraskan
  tampilannya ke keadaan otoritatif server tanpa mensimulasikan
  hasil pertandingan.
- **`config_version`** — versi konfigurasi pertandingan yang dibekukan
  sesi, agar penerima dapat mendeteksi ketidaksesuaian konfigurasi.
- **`shot_index`** — penanda urutan tembakan dalam pertandingan yang
  sedang berjalan.

Paket ini melengkapi snapshot bola sebelumnya; ia adalah bentuk yang
dikirim server ke klien pemain pada jalur loopback. Peran
spectator/late-join penuh yang memakainya sebagai pihak ketiga
**belum** ada (lihat daftar gerbang di bawah).

### Kuantisasi parameter tembakan dan `canonical_shot`

Parameter tembakan yang diterima pada jalur kanonik kini dikuantisasi
ke grid tetap sebelum dipakai simulasi server:

- `direction` ke grid 1e-4,
- `speed` dan `strike_offset` ke grid 0,01.

Validasi batas tidak berubah: parameter di luar batas tetap
**ditolak**, bukan di-clamp diam-diam (ADR 0002). Hasil tembakan yang
diterima memuat `canonical_shot` — parameter terkuantisasi yang
benar-benar dipakai simulasi server — sehingga record replay/server
berangkat dari nilai kanonik yang sama, bukan dari representasi float
mentah yang dikirim klien. Dengan masuknya kuantisasi ini, kuantisasi
**tidak lagi** menjadi gerbang tersisa (daftar di bawah tidak lagi
menyebutnya sebagai belum dikerjakan).

### Token reconnect per slot (semantik prototype)

- Server menerbitkan token reconnect **per slot** pemain. Klien
  menyimpan token slotnya secara lokal di `user://` pada mesinnya
  sendiri; token ini bukan kredensial akun/backend.
- Bila klien yang sama bergabung lagi, ia menyajikan token tersebut
  dan server mengirimkan snapshot state v2 terkini kepadanya.
  Catatan jujur: penugasan slot terjadi saat connect (urutan datang
  pertama), bukan karena token — token di sini hanya pemicu resync
  dan penanda reservasi prototype, bukan kontrol akses (formatnya
  dapat ditebak; aman hanya untuk loopback tepercaya).
- **Semantik prototype — bukan resume pertandingan yang sama:**
  apabila seorang pemain putus di tengah pertandingan, sesi server
  di-reset. Token yang kembali karena itu menerima state terkini dari
  sesi yang sudah di-reset itu (keadaan pertandingan baru), bukan
  kelanjutan posisi bola dan progres kompetisi sebelum putus. Jangan
  membaca reconnect prototype ini sebagai jaminan *match resume*.
- Token loopback ini juga bukan autentikasi internet: ia hanya
  mengikat klaim ulang slot pada proses server loopback yang sama.

### Gerbang internet-facing yang masih tersisa setelah sprint ini

1. **Snapshot kompetisi untuk penonton/late-join penuh** — snapshot
   state v2 sudah melengkapi paket untuk dua pemain slot, tetapi
   peran spectator dan late-join ke pertandingan yang sedang berjalan
   sebagai pihak ketiga belum diimplementasikan.
2. **Enkripsi dan autentikasi** — belum ada. Token reconnect loopback
   di atas tidak menggantikan autentikasi akun maupun enkripsi
   transport untuk jalur internet.
3. **Isolation per-pertandingan** — server loopback masih memakai satu
   `MatchSession` global untuk satu pertandingan; pemisahan banyak
   pertandingan/ruangan yang terisolasi satu sama lain belum ada.
4. **Lobby publik, matchmaking, dan ranking backend** — belum ada;
   prototype ini tetap dua pemain pada satu server loopback/LAN.

Kuantisasi parameter tembakan sengaja tidak masuk daftar di atas:
pekerjaan itu sudah masuk pada sprint ini (lihat subbagian
kuantisasi).

## Binding assignment loopback (sprint ini)

**Status: prototype satu server loopback sprint binding assignment.**
Bagian ini tidak menyatakan hasil uji lulus — verifikasi dinyatakan
oleh pemimpin tim. Langkah uji manual lengkapnya ada di
`docs/PLAYTEST.md` (bagian uji manual binding assignment); subseksi
ini hanya merangkum alurnya tanpa perintah panjang.

1. **Setup lewat API.** Match backend dibuat lebih dulu (alur
   setup curl/python yang sama dengan harness bukti yang ada:
   dua pemain terdaftar, lalu match dibuat/di-matchmakingkan).
   Untuk match itu backend membuat (pada panggilan peserta
   pertama) satu assignment record yang memuat kedua peserta,
   mode, token gabung per pemain, dan *expiry* satu jam.
2. **Token gabung ke klien.** Masing-masing peserta mengambil
   token gabung **miliknya sendiri** lewat endpoint assignment
   peserta (`POST` membuat/mengembalikan assignment-nya,
   `GET` hanya membaca yang sudah dibuat —
   `/api/v1/matches/{id}/assignment`, `docs/07-BACKEND.md`) dan
   mengisinya ke config klien lokal `user://opencue_mp.cfg`
   (bagian `multiplayer`, kunci `join_token`; diisi manual karena
   belum ada UI untuk itu). Token peserta lain tidak dibagikan
   lewat endpoint itu, dan bila `join_token` terisi klien
   mengirimkannya saat hello (bukan token reconnect lobby).
3. **Server membaca assignment lewat env + endpoint internal.**
   Dedicated server dijalankan pada mode assignment dengan env
   yang menunjuk backend dan match assignment-nya
   (`OPENCUE_BACKEND_MATCH_ID`, `OPENCUE_BACKEND_URL`,
   `GODOT_SERVER_TOKEN` yang sama dengan backend, dan
   `OPENCUE_REPLAY_DIR` untuk berkas replay persisten — kosong
   berarti default `user://replays/server`). Server mengambil
   assignment lewat `GET /internal/matches/{id}/assignment`
   (hanya hash token per pemain); bila pengambilan itu gagal pada
   mode binding (`OPENCUE_BACKEND_MATCH_ID` disetel), server
   fail-closed: keluar tanpa bind, bukan turun ke mode loopback
   lama (audit arsitek).
4. **Join token menentukan slot.** Setelah assignment termuat,
   peer yang terhubung menunggu dalam keadaan pending sampai
   hello-nya terverifikasi: server membandingkan SHA-256 token
   yang disajikan terhadap
   `token_hash_player1`/`token_hash_player2` assignment. Pada mode
   assignment, slot klien ditentukan token yang lolos verifikasi
   itu — bukan urutan connect. Token salah ditolak (pesan lalu
   putus); *expiry* pada assignment belum ditegakkan server
   (field-nya hanya diwajibkan ada). Token reconnect lobby loopback tetap seperti
   sebelumnya (penanda resync prototype yang dapat ditebak) dan
   tidak berubah oleh binding ini.
5. **Hasil bertanda tangan.** Saat game over, replay server
   ditulis ke berkas pada `OPENCUE_REPLAY_DIR`, dan hasil internal
   dikirim bertanda tangan HMAC atas
   `(match_id|winner|replay_hash|config_version)`. Backend tetap
   tidak memverifikasi isi replay terhadap berkas itu (lihat
   subseksi recorder di bawah dan ADR 0003).

Batas yang masih terbuka pada alur ini: token mentah assignment
masih tersimpan di basis data prototype, *expiry* assignment belum
ditegakkan backend/server, dan binding ini masih satu server
loopback — belum ada assignment per-instance dengan peluncuran
satu proses server khusus per match.

## Alur per-instance (sprint ini)

**Status: ditambahkan sprint ini.** Yang sudah teramati di kode
pada pembacaan terakhir dokumentasi ini adalah assignment backend,
pengambilan assignment oleh server, verifikasi join token saat hello,
env per-instance pada `server_main`, persistensi replay server tiap
tembakan sukses, reporter yang membawa `replay_json`, kolom
`replay_json` pada store backend, handler hasil internal, route
`GET /internal/matches/{id}/replay`, verifier mandiri, dan laporan
hasil internal bertanda tangan HMAC. Sprint orkestrasi
(tim-orchestrated-proof) menambahkan peluncuran oleh
orkestrator/harness (`tools/run-orchestrated-match-test.sh`) dan
mode selfplay sebagai alternatif bukti rantai; keduanya sudah
teramati di kode pada pembacaan terakhir (lihat langkah 2–3 dan
ADR 0003). Ringkasan alurnya:

1. **Backend membuat match + assignment.** Match backend dibuat
   lebih dulu dan assignment record-nya memuat kedua peserta, mode,
   token gabung per pemain, dan *expiry* (lihat subseksi binding
   assignment di atas).
2. **Launch server per-instance lewat env oleh orkestrator.** Satu
   proses dedicated server diluncurkan orkestrator/harness
   eksternal untuk satu match dengan binding prototype
   per-instance (env assignment) yang disuntikkan saat launch:
   `match_id`
   (`OPENCUE_BACKEND_MATCH_ID`), token server (`GODOT_SERVER_TOKEN`),
   dan direktori replay (`OPENCUE_REPLAY_DIR`). Env per-instance
   lain mode ini adalah `OPENCUE_EXIT_AFTER_REPORT` (persis "1":
   proses keluar sesudah laporan backend sukses) dan
   `OPENCUE_MATCH_DEADLINE_SEC` (detik > 0: proses keluar karena
   timeout bila batas sejak start terlampaui sebelum pertandingan
   selesai) — keduanya sudah ada sebagai pembacaan env pada
   `server_main` saat pembacaan terakhir.
3. **Dua sisi dimainkan: selfplay ATAU klien join token.** Pada
   jalur klien join token, masing-masing peserta menyajikan join
   token miliknya saat hello; server memverifikasi SHA-256 token
   terhadap hash assignment sehingga slot ditentukan token, bukan
   urutan connect. Pada mode selfplay sprint orkestrasi (env
   `OPENCUE_SELFPLAY` persis "1", sudah teramati pada `server_main`
   saat pembacaan terakhir), proses server memulai pertandingan
   tanpa menunggu klien sesudah bind lalu memainkan pertandingan
   penuh dari kedua sisi dengan planner lewat jalur recorder
   kanonik yang sama dengan jalur RPC. Mode selfplay itu dinyatakan
   **sebagai bukti rantai, bukan pertandingan dua pemain
   jaringan** — kedua sisi digerakkan satu proses server yang sama
   dan tidak ada dua klien jaringan yang bergabung. Keberhasilan
   selfplay karenanya tidak membuktikan jalur klien join token di
   atas; kedua jalur adalah alternatif yang berbeda.
4. **Persist replay server.** Setiap tembakan sukses menuliskan
   salinan replay persisten server ke direktori replay disertai
   berkas `.sig`, sesudah broadcast `shot_result` — kode yang
   teramati pada pembacaan terakhir sudah menulisnya pada jalur
   tiap tembakan sukses ini.
5. **Lapor bertanda tangan.** Saat pertandingan selesai, hasil
   internal dilaporkan ke endpoint internal backend bertanda
   tangan HMAC atas `(match_id|winner|replay_hash|config_version)`;
   laporan per-instance juga membawa isi `replay_json` (string
   persis yang di-hash), yang disimpan backend pada kolom
   `matches.replay_json` dan disediakan lewat
   `GET /internal/matches/{id}/replay` (lihat `docs/07-BACKEND.md`).
   Sprint orkestrasi juga sudah teramati di handler backend:
   sesudah HMAC lolos, backend menolak `replay_json` kosong untuk
   hasil `dedicated_server` dan memverifikasi
   `SHA-256(replay_json persis) == replay_hash` sebelum
   menyelesaikan match (kosong atau tidak cocok ditolak, match
   tidak diselesaikan). Pemeriksaan itu taraf hash saja — backend
   tetap tidak memutar ulang replay.
6. **Verifier mandiri.** Verifier tersendiri
   (`MatchRecorder.verify_replay_text`, dengan CLI berkas
   `tests/server/run_verifier_cli.gd`) memeriksa bukti di luar
   backend dan tetap merupakan gerbang bukti terpisah: format v2
   saja yang diterima sebagai bukti, hash SHA-256 atas string
   `replay_json` persis dibandingkan dengan `replay_hash`, putar
   ulang harus mereproduksi `final_state`, winner harus game over
   (1/2, bukan 0), dan `replay_signature` diverifikasi — dengan
   domain winner tanda tangan adalah `player_id` backend bila
   pemanggil meneruskan `backend_winner_id` (bukan slot sesi).

Batas terbuka alur ini dinyatakan eksplisit: belum ada orchestrator
multi-match yang meluncurkan banyak proses server per match, tanda
tangan per-instance/subkunci belum ada (masih memakai shared secret
yang sama dengan token server `GODOT_SERVER_TOKEN`/`X-Server-Token`),
salinan replay server di backend hanya terverifikasi isinya oleh
verifier terpisah, dan verifier belum menjadi syarat wajib sebelum
hasil diterima backend — backend memverifikasi HMAC dan ikatan
hash isi replay (langkah 5), tetapi bukan putar ulang/verifikasi
bukti penuh verifier, dan tidak mensimulasikan bola. Keputusan
gerbang verifikasi sprint ini (subseksi di bawah) mengubah batas
terakhir itu menjadi gerbang dua fase di store dan verifier
(pemeriksaan manifest recorder sudah teramati; handler backend
untuk endpoint atestasi verify belum teramati pada bacaan
terakhir sesi dokumentasi ini).

## Alur gerbang verifikasi sesudah laporan (keputusan sprint ini)

**Status: sprint gerbang verifikasi (tim-verify-gate) —
implementasi teramati parsial per komponen pada pembacaan
terakhir.** Langkah persist, hash, dan tanda tangan adalah
langkah yang sudah teramati pada alur per-instance di atas.
Penyimpanan `pending_verification` tanpa Elo di store,
pemeriksaan manifest oleh verifier recorder, mekanisme
self-attestation di proses server, serta harness orkestrasi
yang mensyaratkan `finished` + `verification_status = verified`
sudah teramati di kode. Yang belum teramati pada bacaan
terakhir sesi dokumentasi ini adalah handler/route backend
untuk endpoint atestasi verify itu sendiri, jadi alur di bawah
dibaca sebagai semantik gerbang dua fasenya dengan perbedaan
handler itu dicatat pada langkah 6–7. Alur dua fase sesudah
laporan adalah:

1. **Persist replay server.** Dedicated server menulis salinan
   replay persistennya ke direktori replay (`OPENCUE_REPLAY_DIR`)
   pada setiap tembakan sukses disertai berkas `.sig`, seperti
   pada alur per-instance di atas.
2. **Hash.** Hash SHA-256 dihitung atas `replay_json` persis
   (string kanonik recorder server), dan isi itu yang dikirim
   sebagai `replay_json` pada laporan hasil internal.
3. **Tanda tangan.** Hasil ditandatangani HMAC atas tuple
   `(match_id|winner|replay_hash|config_version)` dengan kunci
   token server yang sama seperti pada alur yang sudah ada.
4. **Backend menyimpan sebagai `pending_verification`.** Backend
   memverifikasi HMAC dan ikatan
   `SHA-256(replay_json) == replay_hash` seperti sekarang,
   kemudian hanya menyimpan laporan server itu sebagai
   `pending_verification` pada `status` dan
   `verification_status` (dengan pemenang versi server pada
   `server_winner_id` — `0` untuk seri; `winner_id` publik
   terisi untuk pemenang non-seri dan tetap `NULL` untuk seri;
   lihat `docs/12-DATABASE.md`) tanpa menerapkan Elo/statistik
   dan tanpa mengubah match menjadi `finished`. Selama status
   itu, peserta biasa tidak dapat menyelesaikan match yang sudah
   dilaporkan server lewat laporan hasil peserta — di store
   penolakan itu adalah `ErrVerificationPending`, juga berlaku
   sesudah penolakan verifikator (lihat `docs/07-BACKEND.md`).
5. **Verifier memeriksa replay + manifest.** Verifier memeriksa
   putar ulang replay terhadap `final_state`, hash atas
   `replay_json` persis, dan `replay_signature`, **di samping**
   manifest config `config_version -> sidik jari(physics_config)`:
   `physics_config` pada replay harus menghasilkan sidik jari yang
   terdaftar untuk `config_version`-nya, selain pemeriksaan
   kelengkapan/rentang `physics_config` yang sudah ada.
   Manifest yang teramati adalah `CONFIG_MANIFEST` manual di
   recorder (kunci versi sesi kini) dengan sidik jari atas
   representasi kanonik seluruh field `PhysicsConfig`; ia hanya
   berlaku dalam satu build yang sama — kesamaan lintas
   build/platform **BELUM TERVERIFIKASI** — dan ketidakcocokan
   adalah penolakan tersendiri yang fail-closed, terpisah dari
   keberhasilan putar ulang.
6. **Atestasi.** Hasil pemeriksaan itu diatestasikan ke backend
   lewat `POST /internal/matches/{id}/verify` (body `verdict` +
   `verifier_instance_id`, header `X-Server-Token` sama seperti
   laporan hasil). Pada keputusan sprint ini atestasi itu
   dilakukan **proses server yang sama** yang memainkan
   pertandingan (**self-attestation prototype**): bila env
   `OPENCUE_VERIFY_AFTER_REPORT` disetel pada mode binding,
   proses yang melaporkan hasil juga menjalankan pemeriksaan
   langkah 5 atas replay persis yang dilaporkan lalu mengirim
   verdict-nya sendiri (`verified` hanya bila lolos, selain itu
   `rejected` — penolakan pun diatestasikan agar backend
   mencatatnya; instance id dari env `OPENCUE_INSTANCE_ID`,
   kosong menjadi `server-self-verify-1`; tanpa env verify
   server tidak mengatestasi dan match tetap menunggu).
   Itu bukan verifier independen — produsen hasil dan
   pengatestasi adalah proses yang sama, sehingga gerbang ini
   pada fase prototype hanya memastikan pemeriksaan itu
   dijalankan sebagai syarat penyelesaian, bukan membuktikan
   asal-usul independen. Verifier proses terpisah adalah gerbang
   berikutnya dan dinyatakan eksplisit sebagai belum selesai.
   Pada bacaan terakhir sesi dokumentasi ini producer atestasi
   Godot itu sudah teramati, tetapi handler/route backend untuk
   endpoint verify belum teramati — lihat `docs/07-BACKEND.md`.
7. **Finished/Elo hanya sesudah atestasi menerima.** Atestasi
   `verified` membuka penyelesaian match menjadi `finished`
   (`verification_status = verified`) beserta penerapan
   Elo/statistik dari pemenang versi server; atestasi
   `rejected` mengubahnya menjadi `rejected_verification`
   (`verification_status = rejected`) tanpa penyelesaian itu.
   Backend Go tetap tidak mensimulasikan bola dan tidak memutar
   ulang replay pada rancangan ini — pemeriksaan replay
   dilakukan verifier Godot (pada fase prototype: di dalam
   proses server yang sama), dan backend hanya
   menerima/menyimpan atestasinya di store fase kedua.

## Recorder replay server (prototype)

**Status: prototype loopback yang dibangun sprint ini.** Bagian ini
tidak menyatakan hasil uji lulus — verifikasi dinyatakan oleh
pemimpin tim. Cakupannya tetap jalur server loopback, bukan bukti
kompetitif internet.

### Cara kerja sprint ini

- **Server merekam tembakan kanonik.** Sesi server tetap pemilik
  simulasi dan rules; recorder server merekam langkah-langkah
  pertandingan dari jalur kanonik itu — tembakan yang sudah
  terkuantisasi (`canonical_shot` yang benar-benar dipukul sesi,
  bukan parameter mentah klien) dan penempatan bola saat
  ball-in-hand.
- **`replay_json` pada hasil tembakan prototype.** Setiap hasil
  tembakan (`shot_result`) pada jalur loopback kini disiarkan
  bersama `replay_json`: serialisasi rekaman pertandingan sampai
  saat itu, dalam format `opencue-replay` versi 2. Versi 2 memakai
  kunci `actions` untuk langkah yang dapat diputar ulang —
  `{"type": "shot", "canonical": ...}` untuk tembakan kanonik dan
  `{"type": "place", "pos": [x, y]}` untuk penempatan ball-in-hand —
  dan menyimpan `physics_config`
  penuh yang membekukan konfigurasi sesi, bukan hanya
  `config_version`. Rekaman format versi 1 yang lama (kunci
  `shots`) tetap dapat diputar ulang oleh `replay()`.
- **Klien multiplayer menyimpan replay terakhir.** Klien multiplayer
  loopback menyimpan replay pertandingan terakhir ke
  `user://replays/last_match.json` (di folder data pengguna proses
  klien itu sendiri) saat pertandingan selesai (*game over*), dari
  `replay_json` terakhir yang diterimanya dari server. Bila
  `replay_json` terakhir kosong/tidak tersedia dari server, klien
  tidak menulis berkas itu dan hanya menampilkan pesan di HUD.
- **`replay()` memverifikasi reproduksi state akhir.** Pemutaran
  ulang oleh recorder (`MatchRecorder.replay()`) membangun sesi
  baru, memuat `initial_state` (dan, untuk format v2,
  `physics_config` rekaman), mengulang tiap langkah, lalu
  membandingkan snapshot akhir hasil putaran dengan `final_state`
  rekaman. Ketidakcocokan dilaporkan dengan nama kunci pertama
  yang berbeda; keberhasilan hanya berarti kedua state akhir itu
  sama setelah putaran, dalam satu build/proses yang sama.
- **Reporter backend saat *game over* (sprint rantai bukti).**
  `server_main` kini menghubungkan `BackendReporter`: saat
  pertandingan selesai, bila `match_id` backend terkonfigurasi
  lewat env `OPENCUE_BACKEND_MATCH_ID`, hash SHA-256 dihitung dari
  `replay_json` recorder server — string kanonik yang sama persis
  yang dihasilkan recorder untuk rekaman itu — dan dikirim bersama
  hasil pertandingan ke endpoint internal backend
  (`POST /internal/matches/{id}/result`, rincian di
  `docs/07-BACKEND.md`). Bila env itu tidak terkonfigurasi, tidak
  ada laporan ke backend dan perilaku lama tetap berlaku:
  broadcast `replay_json` pada jalur loopback serta penyimpanan
  `user://replays/last_match.json` oleh klien seperti di atas.
  Binding `match_id` lewat env ini adalah prototype loopback —
  bukan pengikatan sesi Godot ke match/peserta akun backend untuk
  pertandingan sungguhan. Pada mode assignment sprint binding ini,
  pengikatan itu diperketat lewat assignment record backend
  (subseksi binding di atas): match_id, peserta, mode, dan expiry
  datang dari assignment yang diambil server lewat endpoint
  internal, dan hasil internal kini wajib bertanda tangan HMAC
  atas `(match_id|winner|replay_hash|config_version)`.
- **Batas jujur soal bukti rantai ini:** uji rantai bukti sprint ini
  memakai probe reporter (`tests/server/probe_reporter.gd`) yang
  memakai **rekaman sesi lokalnya sendiri**. Jadi keterhubungan
  reporter -> endpoint -> tersimpan terbukti sebagai rantai, tetapi
  **belum ada pertandingan sungguhan yang dibuktikan laporannya
  oleh uji ini**.

### Batas jujur: replay belum menjadi bukti anti-cheat

- **Isi replay belum ditandatangani sebagai bukti isi.** Tidak ada
  tanda tangan server atau bukti asal-usul yang melekat pada isi
  `replay_json` itu sendiri. Siapa pun dapat memfabrikasi berkas
  JSON yang konsisten secara internal — `initial_state`,
  langkah-langkah, dan `final_state` karangan yang saling cocok
  saat diputar ulang. Tanda tangan HMAC sprint binding assignment
  mengikat tuple hasil internal `(match_id|winner|replay_hash|config_version)`,
  bukan isi berkas replay; backend tidak membaca berkas replay di
  server untuk memverifikasi bahwa hash yang diterima cocok
  dengan isinya.
- Karena itu, untuk saat ini `replay()` hanya membuktikan
  **konsistensi reproduksi** (rekaman yang jujur berputar ulang ke
  state akhir yang sama), **bukan** bukti anti-cheat dan bukan
  bukti bahwa server otoritatif benar-benar memainkan
  pertandingan itu. Jalur integritas hasil target — dedicated
  server menyampaikan hasil resmi dan hash replay yang tercatat
  ke backend — dirancang terpisah di `docs/07-BACKEND.md` dan
  tidak boleh dibaca sebagai sudah menutup celah ini.
- Pengiriman hash oleh `BackendReporter` sejak sprint rantai bukti
  **tidak mengubah batas itu**: backend kini mewajibkan
  `replay_hash` berformat SHA-256 hex 64 karakter, tetapi backend
  tetap tidak mensimulasikan bola dan tidak membuktikan bahwa hash
  yang diterima cocok dengan isi rekaman pertandingan tertentu.
  Sejak sprint binding assignment, rekaman server kini ditulis
  persisten ke berkas pada direktori `OPENCUE_REPLAY_DIR` saat
  pertandingan selesai, dan hasil internal wajib bertanda tangan
  HMAC atas tuple hasil — tetapi kedua hal itu **tidak mengubah
  batas verifikasi isi** di atas: backend tetap tidak
  mensimulasikan bola, tidak membaca berkas replay tersebut, dan
  binding assignment pun masih satu server loopback. Binding
  `match_id` lewat env tanpa mode assignment masih prototype
  loopback seperti sebelumnya. Lihat subseksi "Status setelah
  sprint rantai bukti" dan subseksi binding assignment di ADR 0003.
  Sprint orkestrasi (ADR 0003) memperketat batas itu pada taraf
  hash: handler backend kini menolak `replay_json` kosong untuk
  hasil `dedicated_server` dan memeriksa
  `SHA-256(replay_json) == replay_hash` sesudah HMAC. Itu mengikat
  hash yang ditandatangani ke isi yang diterima, tetapi batas di
  atas tetap berlaku untuk verifikasi bukti penuh: backend tetap
  tidak memutar ulang replay dan tidak membuktikan isi itu
  direproduksi dari pertandingan tertentu — itu pekerjaan verifier
  Godot terpisah.
- **Recorder playable lokal belum terintegrasi.** Permainan lokal
  playable belum merekam atau memutar replay lewat recorder;
  integrasi sprint ini adalah jalur dedicated server loopback dan
  klien multiplayer-nya saja.

## Dua sistem progres yang berbeda

| Sistem | Fungsi |
| --- | --- |
| Skill Rating | Mengukur kemampuan bermain (titik awal: Elo/Glicko) |
| Player Level | Mengukur progres akun |

Tier awal yang direncanakan: Bronze, Silver, Gold, Platinum, Diamond,
Master, Grandmaster. Ranking **tidak** ditentukan jumlah kemenangan
semata; formula dievaluasi memakai data pertandingan nyata saat beta.

## Matchmaking

Mempertimbangkan skill rating, ping, region, mode permainan, waktu
antrean, dan ketersediaan lawan. Rentang rating diperluas bertahap bila
antrean terlalu lama. Implementasi memakai Redis untuk antrean/sesi
(rancangan backend di `docs/07-BACKEND.md`).

## Catatan kejujuran

Tidak ada klaim performa atau kapasitas server yang sudah terukur.
Pengujian beban (load test) adalah bagian Phase 5, lihat `14-TESTING.md`.
