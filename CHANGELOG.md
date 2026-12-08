# Changelog

Semua perubahan penting proyek ini dicatat di berkas ini, mengikuti format
[Keep a Changelog](https://keepachangelog.com/id/1.1.0/) dan versi
[Semantic Versioning](https://semver.org/lang/id/).

## [Unreleased]

### Ditambahkan

- Fondasi proyek Phase 0: struktur repositori OpenCue (`game/`, `server/`,
  `backend/`, `assets/`, `tests/`, `tools/`, `docs/`, `.opencode/`,
  `.github/`).
- Dokumentasi induk: visi produk, masterplan, fisika, arsitektur,
  multiplayer, backend, AI, teknologi, pengujian, roadmap, riset
  terverifikasi, dan struktur tim (`docs/`).
- Instruksi induk agent di `AGENTS.md` beserta agent peran khusus dan
  skill prosedural untuk OpenCode di `.opencode/`.
- Kerangka awal proyek Godot 4.x di `game/` (scene utama kosong),
  terverifikasi dapat dibuka dengan Godot 4.7.2.stable headless.
- Lisensi MIT (`LICENSE`), panduan kontribusi, kode etik, kebijakan
  keamanan, template issue/PR, dan pipeline CI validasi fondasi.
- Phase 1 (prototype): modul simulasi billiard kustom deterministik
  di `game/physics/` (gesekan sliding/rolling, spin, tabrakan,
  cushion, pocket) dengan konstanta awal dari literatur Dr. Dave,
  physics laboratory visual di `game/physics_lab/`, dan suite
  regresi `tests/physics/run_tests.gd` (11 pengujian, lulus).

- Fisika Phase 1 dilengkapi: throw antarbola + transfer spin
  (TP A.14/B.5) dan geometri rahang pocket Diamond berbasis segmen
  rail+rahang; suite fisika kini 13 pengujian.
- Phase 2 (prototype): rules engine 8-ball (`game/rules/`, varian
  terdokumentasi di `docs/03-GAME-RULES.md`) dengan 12 pengujian,
  dan scene permainan lokal 2 pemain di `game/scenes/game.tscn`
  (break, aiming + ghost ball, power, spin, ball-in-hand, HUD).
- Panduan playtest manusia Phase 2/3 (`docs/PLAYTEST.md`): kontrol,
  tujuan playtest, checklist per sesi, formulir laporan bug rasa,
  dan pencatatan skenario sebagai data kalibrasi fisika Phase 1.
- Phase 3 (prototype visual/UX oleh tim): menu utama, identitas
  navy/kayu, pita stripe torus, power bar HUD, kamera halus, dan
  kontrol sentuh dasar pada scene permainan.
- Physics benchmark skenario standar dan suite uji tepi fisika
  (baru: 6 + 5 pemeriksaan; total fisika 13+6+5).
- Fondasi backend Phase 6: API Go `/healthz`, Dockerfile,
  docker-compose, dan kontrak OpenAPI minimal. Domain backend
  belum diimplementasikan; build Docker dan `/healthz` terverifikasi
  pemimpin tim pada 7 Desember 2026.
- ADR 0002: jalur replay kanonik `advance_steps` dan otoritas
  server sebagai arah Phase 5 (belum diimplementasikan).
- Phase 4 (prototype AI): `ShotPlanner` — kontrak
  `choose_shot(balls, legal_targets, level 1–6, shot_seed)` dengan
  kandidat ghost ball per pocket dan safety shot, skor rollout
  memakai engine fisika yang sama, error bidik deterministik per
  level, dan batas kandidat per level (lihat `docs/08-AI-SYSTEM.md`).
  Suite AI di `tests/ai/` ditambahkan sprint ini; hasil verifikasi
  dinyatakan oleh pemimpin tim.
- Seam `MatchSession` (ADR 0002): pemilik tunggal simulasi + rules
  dengan `submit_shot`, dengan suite
  `tests/core/run_match_session_tests.gd` yang ditambahkan sprint
  ini. Setelah migrasi sprint ini seam tersebut dipakai playable
  sebagai pemilik tunggal simulasi + rules lokal, dan tetap bukan
  server Phase 5.
- Migrasi playable ke `MatchSession`: playable kini memakai
  `MatchSession` sebagai pemilik tunggal simulasi + rules lokal
  dengan satu jalur tembak. Jalur animasi lokal `step_frame` hanya
  untuk tampilan lokal dan tidak kompetitif; `submit_shot` adalah
  jalur kanonik untuk replay/server. Multiplayer online dan
  dedicated server Phase 5 **belum diimplementasikan**.
- `config_version` pada `MatchSession`: konfigurasi pertandingan
  ditandai versinya agar replay lama dapat terdeteksi tidak
  kompatibel. Kuantisasi parameter tembakan ke grid kini dikerjakan
  pada sprint hardening (lihat bullet snapshot state v2 di bawah).
- Cache pocket untuk rollout AI: `ShotPlanner` memakai cache pocket
  pada evaluasi rollout kandidat tembakan.
- Mode **Lawan AI** (prototype): tombol di menu utama beserta
  pilihan kesulitan Pemula/Mudah/Normal/Sulit/Pakar/Master, memakai
  `ShotPlanner` pada giliran AI (lihat `docs/PLAYTEST.md`).
- Dedicated server loopback prototype Phase 5 (sprint ini): server
  Godot headless di `game/server/server_main.tscn` dengan port dari
  env `OPENCUE_PORT` (default 7000) dan lobby 2 pemain. Tembakan
  divalidasi sesi server dan snapshot otoritatif disiarkan ke klien;
  klien tidak mensimulasikan hasil. Lihat `docs/06-MULTIPLAYER.md`;
  hasil verifikasi dinyatakan oleh pemimpin tim.
- Klien multiplayer prototype (sprint ini): mode loopback di
  permainan dengan menu **Multiplayer Loopback** untuk bergabung ke
  server loopback pada instance game kedua (dua jendela). Panduan
  menjalankannya ada di `docs/PLAYTEST.md`.
- Serialisasi snapshot (sprint ini): `BallState` dapat
  diserialisasikan menjadi snapshot JSON dari sesi otoritatif server
  yang disiarkan ke klien pada jalur loopback di atas.
- Snapshot state v2 (sprint hardening): `snapshot_state_data()` membawa
  keadaan kompetisi lengkap + `balls` + `config_version` +
  `shot_index` dari sesi server ke klien pemain pada jalur loopback.
- Kuantisasi kanonik (sprint hardening): parameter tembakan dikuantisasi
  ke grid tetap (direction 1e-4; speed/offset 0,01), parameter di luar
  batas tetap ditolak, dan hasil tembakan memuat `canonical_shot`.
- Token reconnect prototype (sprint hardening): token per slot disimpan
  klien lokal di `user://`; menyajikan token mengklaim ulang slot dan
  menerima state terkini. Semantik prototype: sesi di-reset saat lawan
  putus, jadi ini **bukan** resume pertandingan yang sama.
- Semantik settled: bola dinyatakan settled bila translasi dan slip
  titik kontaknya berhenti; sidespin yang tersisa tidak menahan status
  settled dan `spin.z` dinolkan saat settle.

- Domain backend Phase 6 (sprint ini): register/login dengan token
  HMAC Bearer, profil pemain, match ranked/casual dengan laporan hasil
  Elo `K=32` (seri dikirim `winner_id=0`, disimpan `NULL` di basis
  data), riwayat pertandingan, rankings, dan
  matchmaking dengan antrean in-memory per-proses (pairing rating
  terdekat). Penyimpanan memakai PostgreSQL (store `pgx`) dengan mode
  memori bila `DATABASE_URL` kosong; Redis **belum dipakai** pada sprint
  ini. Skema database dicatat di `docs/12-DATABASE.md`. Hasil verifikasi
  pengujian dinyatakan oleh pemimpin tim.
- Recorder replay (sprint ini, pekerjaan paralel Physics Engineer):
  `MatchRecorder` menulis replay format `opencue-replay` v1 berisi
  `initial_state`, `shots` (daftar `canonical_shot` yang benar-benar
  dipukul sesi), dan `final_state`, beserta `format`/`version`/
  `config_version`. Hasil verifikasi dinyatakan oleh pemimpin tim.
- Recorder replay v2 (sprint ini): format `opencue-replay` versi 2
  merekam langkah sebagai `actions` — tembakan kanonik dan penempatan
  bola saat ball-in-hand — beserta `initial_state`,
  `physics_config` penuh milik sesi, dan `final_state`; rekaman v1
  lama tetap dapat diputar ulang. Recorder kini terintegrasi ke
  dedicated server loopback: server merekam tembakan kanonik sesi
  dan menyiarkan `replay_json` pada hasil tembakan prototype, dan
  klien multiplayer loopback menyimpan replay pertandingan terakhir
  ke `user://replays/last_match.json` saat pertandingan selesai.
  Replay **belum ditandatangani**, sehingga belum menjadi bukti
  anti-cheat (lihat `docs/06-MULTIPLAYER.md`); recorder playable
  lokal belum terintegrasi. Hasil verifikasi dinyatakan oleh
  pemimpin tim.
- Domain Friends fondasi backend Phase 6 (sprint ini): relasi
  pertemanan antar-pemain dengan permintaan berstatus
  `pending`/`accepted`/`declined` yang disimpan pada tabel
  `friendships` dengan `pair_key` unik per pasangan pemain
  (rincian skema dan semantiknya di `docs/12-DATABASE.md`, endpoint
  di `docs/07-BACKEND.md`).
- Endpoint internal hasil pertandingan (sprint ini):
  `POST /internal/matches/{id}/result` khusus dedicated server yang
  memuat `X-Server-Token`, dinonaktifkan bila token dari lingkungan
  kosong; hasil dari jalur ini tercatat sumbernya beserta hash
  replay pada kolom baru `matches.result_source` dan
  `matches.replay_hash`. Jalur ini adalah jalur integritas hasil
  target — bukan klaim bahwa replay sudah ditandatangani atau
  terverifikasi oleh backend (backend tetap tidak mensimulasikan
  bola). Hasil verifikasi dinyatakan oleh pemimpin tim.
- Rantai bukti hasil server (sprint rantai bukti): producer Godot
  kini ada — `BackendReporter` terhubung dari `server_main` saat
  pertandingan selesai (*game over*) dan, bila `match_id` backend
  terkonfigurasi lewat env `OPENCUE_BACKEND_MATCH_ID`, mengirim hasil
  ke endpoint internal beserta hash SHA-256 atas `replay_json` kanonik
  recorder server (string yang sama persis yang dihasilkan recorder);
  bila env itu tidak terkonfigurasi, perilaku lama tetap berlaku.
  Endpoint internal kini mewajibkan `replay_hash` berformat SHA-256
  hex 64 karakter, disimpan bersama `result_source =
  'dedicated_server'` (jalur peserta tetap `participants` dengan hash
  `NULL`). Harness `tools/run-server-proof-test.sh` menghubungkan
  reporter -> endpoint -> tersimpan end-to-end, tetapi probe reporter
  (`tests/server/probe_reporter.gd`) memakai rekaman sesi lokalnya
  sendiri — belum ada pertandingan sungguhan yang dibuktikan
  laporannya oleh uji ini, replay tetap belum ditandatangani, dan
  binding `match_id` lewat env masih prototype loopback (lihat ADR
  0003 serta `docs/06-MULTIPLAYER.md` dan `docs/07-BACKEND.md`). Hasil
  verifikasi dinyatakan oleh pemimpin tim.
- Recorder fullgame (sprint rantai bukti): recorder kini menangani
  aksi `place` dan `physics_config` penuh untuk pertandingan penuh,
  dan pertandingan penuh terbukti dapat diputar ulang sampai
  `final_state` sama di suite fullgame recorder. Hasil verifikasi
  dinyatakan oleh pemimpin tim.

- Binding assignment peserta (sprint tim-match-binding): match
  backend kini memiliki satu assignment record per match (kedua
  peserta + mode + token gabung mentah per pemain + *expiry* satu
  jam, tabel `match_assignments` di `docs/12-DATABASE.md`).
  Peserta mengambil token gabung miliknya sendiri lewat
  `POST`/`GET /api/v1/matches/{id}/assignment` (`POST`
  membuat/mengembalikan assignment secara idempoten, `GET` hanya
  membaca yang sudah dibuat); dedicated server mengambil
  assignment lewat `GET /internal/matches/{id}/assignment` (hanya
  hash token per pemain) dan memverifikasi join token (SHA-256)
  saat hello, sehingga pada mode assignment slot ditentukan
  token — bukan urutan connect. Batasnya dicatat eksplisit: token
  mentah assignment masih tersimpan di basis data prototype,
  *expiry* assignment belum ditegakkan backend/server, token lobby
  reconnect tetap dapat ditebak, dan binding ini masih satu server
  loopback (bukan assignment per-instance dengan peluncuran server
  per match). Lihat ADR 0003 dan subseksi binding di
  `docs/06-MULTIPLAYER.md`; langkah uji manualnya ada di
  `docs/PLAYTEST.md`. Hasil verifikasi dinyatakan oleh pemimpin tim.
- Replay persisten server (sprint tim-match-binding): pada game
  over, replay server kini ditulis ke satu berkas JSON (disertai
  berkas `.sig` berisi tanda tangan hasil) di dalam direktori
  yang ditentukan env `OPENCUE_REPLAY_DIR` — kosong berarti
  default `user://replays/server` — tidak lagi hanya hidup di
  memori proses. Hasil verifikasi dinyatakan oleh pemimpin tim.
- Tanda tangan hasil internal (sprint tim-match-binding): laporan
  hasil ke endpoint internal kini wajib membawa
  `replay_signature`, yaitu HMAC atas tuple persis
  `(match_id|winner|replay_hash|config_version)`; backend
  menyimpan nilai yang lolos verifikasi itu pada kolom baru
  `matches.replay_signature`. Tanda tangan ini hanya mengikat
  tuple hasil yang dikirimkan — replay tetap **belum terverifikasi
  backend terhadap isi**, sehingga ini bukan klaim anti-cheat yang
  selesai (lihat ADR 0003). Hasil verifikasi dinyatakan oleh
  pemimpin tim.

- Mode per-instance (sprint ini): satu proses server per match lewat
  env assignment — `match_id` dan token server serta direktori
  replay disuntikkan saat launch, dengan env per-instance
  `OPENCUE_EXIT_AFTER_REPORT` (persis "1": keluar sesudah laporan
  backend sukses) dan `OPENCUE_MATCH_DEADLINE_SEC` (timeout bila
  batas terlampaui sebelum pertandingan selesai) pada
  `server_main`. Batasnya: belum ada orchestrator multi-match.
- Persistensi replay server tiap tembakan sukses (sprint ini):
  salinan replay persisten server kini ditulis ke direktori replay
  pada setiap tembakan sukses disertai berkas `.sig` berisi tanda
  tangan hasil, sesudah broadcast `shot_result` — memperluas
  persistensi saat game over pada sprint binding di atas.
- Penyimpanan `replay_json` backend (sprint ini): hasil internal
  per-instance membawa isi `replay_json` (reporter Godot mengirimnya
  sebagai field opsional bila non-kosong; handler menerima field
  itu secara opsional) dan backend menyimpannya pada kolom
  `matches.replay_json` (beserta `matches.config_version`) dalam
  penyelesaian yang sama, yang disediakan lewat
  `GET /internal/matches/{id}/replay` (respons match biasa tidak
  pernah memuat field itu). Tanda tangan memakai shared secret yang
  sama dengan token server, dan backend hanya memverifikasi HMAC —
  bukan isi replay.
- Verifier replay mandiri (sprint ini): pemeriksaan bukti tersendiri
  `MatchRecorder.verify_replay_text` di luar backend dan proses
  server yang memainkan pertandingan, dengan CLI berkas
  `tests/server/run_verifier_cli.gd` — format v2 saja diterima
  sebagai bukti (v1 ditolak), hash SHA-256 atas string
  `replay_json` persis, putar ulang harus mereproduksi
  `final_state`, winner harus game over, dan `replay_signature`
  diverifikasi. Verifier bukan syarat wajib sebelum hasil diterima
  backend pada keputusan ini.
- Harness instance proof (sprint ini):
  `tools/run-instance-proof-test.sh` menjalankan rantai
  per-instance end-to-end (backend match+assignment -> launch server
  env -> klien join token -> persist replay -> lapor bertanda
  tangan -> verifier). Hasil verifikasi dinyatakan oleh pemimpin
  tim.
- Mode per-instance/orkestrasi dan selfplay (sprint ini,
  tim-orchestrated-proof): satu proses server per match
  diluncurkan orkestrator/harness eksternal dengan env assignment
  (binding prototype per-instance), dengan mode selfplay — server
  memainkan pertandingan penuh dari kedua sisi dengan planner
  sebagai bukti rantai, bukan pertandingan dua pemain jaringan
  (env `OPENCUE_SELFPLAY` pada `server_main`). Harness
  `tools/run-orchestrated-match-test.sh` menjalankan rantai itu
  end-to-end sampai verifier CLI sebagai tahap terpisah. Hasil
  verifikasi dinyatakan oleh pemimpin tim (lihat ADR 0003).
- Verifikasi isi replay di backend (sprint ini): `replay_json`
  pada internal result kini wajib non-kosong untuk hasil
  `dedicated_server` dan backend memverifikasi
  `SHA-256(replay_json persis) == replay_hash` sesudah HMAC
  sebelum menyelesaikan match (kosong atau tidak cocok ditolak).
  Pemeriksaan itu taraf hash saja — backend tetap tidak memutar
  ulang replay (lihat `docs/07-BACKEND.md` dan ADR 0003).
- Verifier winner backend (sprint ini): cakupan winner-backend
  pada suite verifier (`tests/core/run_verifier_tests.gd` via
  `tools/run-verifier-tests.sh`, beserta CLI
  `tests/server/run_verifier_cli.gd` env `VERIFY_WINNER_ID`)
  dicatat eksplisit — tanda tangan replay diverifikasi dengan
  domain `player_id` backend bila `backend_winner_id` diteruskan
  (bukan slot sesi), dengan fallback nol ke slot sebagai
  kompatibilitas lokal. Hasil verifikasi dinyatakan oleh pemimpin
  tim.
- Gerbang verifikasi dua fase dan manifest config (keputusan
  sprint ini, tim-verify-gate): keputusan ini menetapkan hasil
  `dedicated_server` disimpan sebagai `pending_verification`
  dan status `finished` beserta Elo/statistik hanya diterapkan
  sesudah atestasi verifier, dengan verifier memeriksa manifest
  config (`config_version -> sidik jari(physics_config)`) di
  samping putar ulang replay dan tanda tangan hasil; kolom
  targetnya adalah `verification_status` dan `server_winner_id`
  pada `matches`, endpoint targetnya
  `POST /internal/matches/{id}/verify` (body `verdict` +
  `verifier_instance_id`), dan peserta biasa tidak dapat
  menyelesaikan match yang sudah dilaporkan server selama
  menunggu atestasi (lihat ADR 0003, `docs/06-MULTIPLAYER.md`,
  `docs/07-BACKEND.md`, dan `docs/12-DATABASE.md`). Atestasi pada
  keputusan sprint ini adalah self-attestation prototype oleh
  proses server yang sama; verifier proses terpisah adalah
  gerbang berikutnya. **Pada pembacaan terakhir dokumentasi ini
  implementasi dua fase tersebut BELUM teramati di kode** —
  handler hasil internal masih menyelesaikan match secara
  langsung lewat `FinishMatchFromServer`, dan belum teramati
  endpoint verify, kolom `verification_status`/`server_winner_id`,
  maupun pemeriksaan manifest di verifier — sehingga bullet ini
  mencatat keputusan dokumentasi sprint ini, bukan fitur yang
  sudah terimplementasi, dan tidak mengklaim hasil verifikasi
  pemimpin tim untuk gerbang ini.

Catatan kejujuran: fisika masih **prototype dan belum dikalibrasi
lab**; gameplay Phase 2 masih prototype lokal (interaksi mouse belum
terverifikasi headless); AI kini ada sebagai **prototype Phase 4
sprint ini, belum produksi**, `MatchSession` kini dipakai playable
sebagai pemilik tunggal simulasi + rules lokal (bukan server
Phase 5), dan prototype multiplayer loopback di atas adalah
loopback/LAN saja — reconnect kini ada sebagai prototype token per
slot dengan semantik sesi di-reset (bukan resume pertandingan), tetapi
multiplayer internet, lobby publik di klien game, spectator/late-join
penuh, enkripsi multiplayer, dan isolation per-pertandingan pada
dedicated server **belum diimplementasikan**. Domain backend fondasi
Phase 6 sprint ini (auth token HMAC, profil, match/ranking fondasi,
matchmaking in-memory per-proses) kini **terimplementasi sebagai
fondasi** — bukan berarti multiplayer internet atau backend produksi
sudah selesai; friends fondasi kini terimplementasi, hasil
resmi pertandingan memiliki jalur internal khusus dedicated server
(`POST /internal/matches/{id}/result`) sebagai jalur integritas
target, dan producer Godot kini ada untuk jalur itu bila
`OPENCUE_BACKEND_MATCH_ID` terkonfigurasi — tetapi binding lewat env
itu masih prototype loopback dan uji rantai buktinya memakai rekaman
sesi lokal probe, bukan pertandingan sungguhan, sedangkan pada mode
assignment sprint binding assignment pengikatan diperketat lewat
assignment record backend sementara binding-nya sendiri masih satu
server loopback (bukan assignment per-instance) — sedangkan inventory,
tournament, achievement, analytics,
dan moderation **belum diimplementasikan**, Redis **belum dipakai**
pada sprint ini, dan isi replay tetap **belum terverifikasi backend
terhadap isi** (tanda tangan HMAC sprint binding assignment hanya
mengikat tuple hasil), sehingga replay belum menjadi bukti
anti-cheat yang selesai. Pada mode per-instance, verifier mandiri
adalah pemeriksaan bukti tersendiri dan bukan syarat wajib backend
sebelum hasil diterima (backend memverifikasi HMAC atas tuple hasil
dan kini ikatan hash isi replay, bukan putar ulang bukti penuh),
sehingga replay tetap belum menjadi bukti anti-cheat yang selesai.
Pada sprint orkestrasi, tanda tangan per-instance/subkunci belum
ada dan orkestrasi multi-match belum ada. Keputusan gerbang
verifikasi sprint ini menargetkan penyelesaian dua fase
(`pending_verification` lalu atestasi verifier, termasuk
pemeriksaan manifest config), tetapi pada pembacaan terakhir
implementasi dua fase itu belum teramati di kode, sehingga
pernyataan catatan ini tentang alur satu fase yang berlaku saat
ini tetap dibaca sebagai status aktual sampai implementasinya
teramati dan terverifikasi pemimpin tim.
