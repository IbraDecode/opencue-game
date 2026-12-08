# 14 — Testing dan Performa

## Kelompok pengujian (target arsitektur)

| Kelompok | Target |
| --- | --- |
| Unit tests | Fungsi-fungsi fisika |
| Collision tests | Interaksi antarbola |
| Regression tests | Mencegah perubahan hasil yang tidak disengaja |
| Rules tests | Validitas aturan permainan |
| Multiplayer tests | Sinkronisasi & validasi server |
| Load tests | Kapasitas server |
| UI tests | Kontrol dan tampilan |
| Performance tests | FPS dan penggunaan memori |
| Platform tests | Android dan desktop |

## Yang sudah berjalan

- `./tools/check-foundation.sh` — validasi berkas wajib, tanda tangan,
  dan frontmatter agent/skill (lokal + CI job `validasi-fondasi`).
- Import headless proyek Godot dengan 4.7.2.stable (CI job
  `validasi-godot`).
- **Suite regresi fisika Phase 1** (`tests/physics/run_tests.gd`,
  13 pemeriksaan dari 12 fungsi uji): jarak berhenti rolling, transisi skid→rolling 5/7,
  restitusi tabrakan, cut 45°/aturan 90°, draw shot, restitusi
  cushion, pocket, sidespin cushion, kehilangan energi, throw &
  transfer spin antarbola, pantulan jaw tip, determinisme &
  non-overlap. Dijalankan via `./tools/run-physics-tests.sh`.
  Physics laboratory visual: `game/physics_lab/lab.tscn`.
- **Suite aturan 8-ball Phase 2** (`tests/rules/run_tests.gd`,
  12 pengujian): meja terbuka & assignment grup, foul (kontak,
  salah grup, tanpa rail, scratch), bola 8 (menang/kalah/respot
  break), bola di tangan. Dijalankan via
  `./tools/run-rules-tests.sh`. Kedua suite di CI pada job
  `validasi-fisika`.
- **Suite benchmark skenario standar** (`tests/physics/run_benchmark.gd`,
  6 pemeriksaan): break rack, draw shot, dan cut shot throw
  deterministik dua run identik persis dan cocok nilai harapan
  regresi model saat ini (jangkar regresi, bukan klaim kalibrasi).
- **Suite uji tepi fisika** (`tests/physics/run_edge_tests.gd`,
  5 pengujian): clamp offset cue, peluruhan sidespin bola diam,
  berhenti kecepatan sangat kecil tanpa jitter, break keras 15 bola
  tetap di meja, dan pocket tepat satu event per bola.
  Ketiga suite fisika dijalankan sekali jalan oleh
  `./tools/run-physics-tests.sh` dan di CI job `validasi-fisika`.
- **Suite AI Phase 4** (`tests/ai/run_ai_tests.gd` dan
  `tests/ai/run_ai_edge_tests.gd`): **ditambahkan sprint ini, hasil
  diverifikasi pemimpin tim**. Suite ini menguji kontrak
  `ShotPlanner` (lihat `docs/08-AI-SYSTEM.md`) dan kasus-kasus
  tepinya. Hasil verifikasi pemimpin tim 7 Des 2026: suite utama
  5 lulus, suite tepi 5 lulus (exit 0).
- **Suite MatchSession** (`tests/core/run_match_session_tests.gd`):
  **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Suite ini menguji seam `MatchSession` (pemilik tunggal simulasi +
  rules dengan `submit_shot`, gerbang otoritas server ADR 0002).
  Seam ini kini dipakai playable sebagai pemilik tunggal simulasi +
  rules lokal setelah migrasi sprint ini, dan bukan server dedicated
  Phase 5. Hasil verifikasi pemimpin tim 7 Des 2026:
  14 lulus, 0 gagal (termasuk penolakan submit saat ball-in-hand
  pending yang ditambahkan pada integrasi). Pada sprint hardening
  ini cakupan suite MatchSession diperluas ke snapshot state v2
  (`snapshot_state_data`: keadaan kompetisi lengkap, `balls`,
  `config_version`, dan `shot_index`), kuantisasi parameter tembakan
  ke grid (direction 1e-4; speed/offset 0,01) beserta `canonical_shot`
  pada hasil tembakan, dan token reconnect per slot dengan semantik
  prototype (slot diklaim ulang dan state terkini diterima setelah
  sesi di-reset — bukan resume pertandingan yang sama).
- **Suite integrasi sesi** (`tests/core/run_session_integration_tests.gd`,
  5 pengujian): ekuivalensi jalur submit vs begin/step/complete,
  penolakan complete dini & double-begin, planner tidak memutasi
  snapshot sesi, dan config_version konsisten. Hasil verifikasi
  pemimpin tim 7 Des 2026: 5 lulus, 0 gagal (dijalankan di CI
  job `validasi-fisika` lewat `tools/run-session-integration-tests.sh`).
- **Pengukuran timing AI** (`tests/ai/run_timing_tests.gd`, alat
  manual via `tools/run-ai-timing.sh`, tidak di CI): mencetak durasi
  `choose_shot` per level tanpa assertion milidetik. Angka terbaru
  ada di `docs/08-AI-SYSTEM.md`.
- **Suite Lobby** (`tests/server/run_lobby_tests.gd`, 31 pemeriksaan):
  lobby prototype dedicated server loopback di `game/server/`
  (server headless Phase 5, lihat `docs/06-MULTIPLAYER.md`) termasuk
  round-trip snapshot-data sesi. Hasil verifikasi pemimpin tim
  7 Des 2026: 17 lulus, 0 gagal; setelah sprint ini (kasus
  `join_as`): 31 lulus, 0 gagal.
- **Suite serialisasi** (`tests/physics/run_serialization_tests.gd`,
  20 pemeriksaan): serialisasi `BallState` yang dipakai protokol
  loopback, termasuk penolakan semua data buruk dan presisi JSON
  pada build yang sama. Hasil verifikasi pemimpin tim: 20 lulus.
- **Uji loopback server+klien nyata** (`tools/run-loopback-test.sh`):
  menjalankan server otoritatif sungguhan plus dua proses klien
  (P1 aktif mengirim break, P2 pasif) pada jalur loopback Phase 5 —
  kedua klien menerima snapshot akhir yang identik dari server.
  Hasil verifikasi pemimpin tim 7 Des 2026: lulus (exit 0 kedua probe).
- **Uji wire negatif loopback** (probe bad + tembakan salah giliran
  p2): **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Probe bad mengirim data/parameter buruk melalui wire dan tembakan
  salah giliran p2 menembak di luar gilirannya; jalur-jalur negatif ini
  menguji penolakan oleh server. Tidak ada angka jumlah pemeriksaan
  yang dicantumkan untuk bullet ini. Uji negatif yang sama juga dapat
  dilakukan manual oleh penguji manusia lewat checklist loopback di
  `docs/PLAYTEST.md`.

- **Suite backend Phase 6** (Go unit dengan `httptest` memakai memory
  store, integration PostgreSQL memakai `TEST_DATABASE_URL`, probe klien
  GDScript di `tests/backend/`, dan harness
  `tools/run-backend-integration-test.sh`): **ditambahkan sprint ini,
  hasil diverifikasi pemimpin tim**. Hasil verifikasi pemimpin tim
  8 Des 2026: `go test ./...` hijau termasuk integrasi PostgreSQL
  sungguhan, probe GDScript selesai (rating A 1016 sesudah
  konfirmasi dua pihak; alur friends request→accept→list terbukti di
  probe yang sama; endpoint internal tanpa token ditolak HTTP 503 di
  harness), harness exit 0. Suite recorder
  (`tests/core/run_recorder_tests.gd`) juga terverifikasi; cakupan
  recorder v2 sprint ini dicatat pada bullet berikutnya.
- **Recorder format v2, ball-in-hand, dan `physics_config`**
  (`tests/core/run_recorder_tests.gd`): **ditambahkan sprint ini,
  hasil diverifikasi pemimpin tim**. Cakupan barunya adalah
  pencatatan dan pemutaran ulang penempatan bola saat ball-in-hand
  sebagai langkah `actions`, penyimpanan `physics_config` penuh
  pada rekaman v2, kemampuan memutar rekaman format v1 yang lama,
  dan verifikasi `replay()` bahwa putaran ulang mereproduksi
  `final_state`. Hasil verifikasi pemimpin tim 8 Des 2026 pada kode
  final: 7 lulus, 0 gagal.
- **Go tests friends dan endpoint internal backend**: **ditambahkan
  sprint ini, hasil diverifikasi pemimpin tim**. Cakupannya adalah
  domain friends fondasi (termasuk semantik status permintaan) dan
  jalur hasil internal khusus dedicated server, lewat unit/handler
  tests Go yang ada di suite backend di atas. Dokumen ini tidak
  mencantumkan angka jumlah pemeriksaan untuk bullet ini.
- **Probe friends klien GDScript** (`tests/backend/`): **ditambahkan
  sprint ini, hasil diverifikasi pemimpin tim**. Probe ini
  menjalankan alur friends fondasi lewat HTTP sungguhan — kirim
  permintaan, daftar permintaan masuk, terima (accept), lalu daftar
  teman — sebagai pelengkap Go tests di atas. Dokumen ini tidak
  mencantumkan angka jumlah pemeriksaan atau nilai hasil untuk
  bullet ini.
- **Harness bukti server** (`tools/run-server-proof-test.sh`):
  **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Harness ini menjalankan rantai bukti reporter Godot (`BackendReporter`)
  -> endpoint internal backend -> hasil tersimpan. Probe reporter
  (`tests/server/probe_reporter.gd`) yang dipakai harness ini memakai
  **rekaman sesi lokalnya sendiri**, sehingga yang dibuktikan adalah
  keterhubungan rantai tersebut — bukan laporan dari pertandingan
  sungguhan (lihat `docs/06-MULTIPLAYER.md` dan ADR 0003). Hasil
  verifikasi pemimpin tim 8 Des 2026: exit 0 — match tersimpan
  `result_source=dedicated_server` dengan `replay_hash` 64-hex;
  tanpa token ditolak 503 (token kosong di compose harness).
- **Uji assignment dan tanda tangan hasil**: **ditambahkan sprint
  ini, hasil diverifikasi pemimpin tim**. Cakupannya adalah
  assignment record per match (kedua peserta + mode + token gabung
  per pemain + *expiry*), endpoint assignment peserta yang hanya
  mengembalikan token milik pemanggil (`POST` membuat/mengembalikan
  assignment secara idempoten, `GET` hanya membaca yang sudah
  dibuat), endpoint internal assignment yang hanya mengembalikan
  hash token (`token_hash_player1`/`token_hash_player2`),
  verifikasi join token (SHA-256) saat hello dengan slot yang
  ditentukan token pada mode assignment (token salah ditolak tanpa
  slot), serta tanda tangan hasil internal: suite konsumen
  `tests/core/run_signature_tests.gd` (via
  `tools/run-signature-tests.sh`) mengunci konstruksi pesan
  HMAC-SHA256 atas `(match_id|winner|replay_hash|config_version)`
  secara independen dari kode produsen, dan di sisi backend
  `replay_signature` yang hilang/berformat salah atau tidak cocok
  ditolak sedangkan yang cocok tersimpan pada
  `matches.replay_signature`. *Expiry* assignment belum ditegakkan
  backend/server pada sprint ini, sehingga tidak ada cakupan uji
  penolakan kedaluwarsa yang diklaim di sini. Hasil verifikasi
  pemimpin tim 8 Des 2026: suite tanda tangan 5 lulus; harness
  assignment exit 0 (slot menurut token terbukti, token salah
  ditolak, match belum selesai oleh loopback).
- **Harness bukti assignment** (`tools/run-server-proof-test.sh`,
  tahap assignment-nya): **ditambahkan sprint ini, hasil
  diverifikasi pemimpin tim**. Tahap ini menghubungkan rantai
  assignment pada satu server loopback sampai verifikasi slot:
  setup match di backend -> assignment dibuat/diambil lewat
  endpoint peserta -> dedicated server mengambil assignment lewat
  endpoint internal dan memverifikasi join token (SHA-256) saat
  hello -> probe/klien dengan token masing-masing memperoleh
  slot sesuai tokennya. Batas yang dinyatakan harness itu sendiri:
  rantai assignment-nya berhenti pada verifikasi slot/kebenaran
  token dan match belum selesai — penyelesaian game over
  sungguhan dari sesi assignment dan persistensi replay ke berkas
  (`OPENCUE_REPLAY_DIR`) bukan bukti tahap assignment ini.
  Batasnya sama seperti ADR 0003: harness ini satu server
  loopback, bukan assignment per-instance dengan peluncuran
  server per match, dan backend tetap tidak memverifikasi isi
  replay terhadap berkasnya. Dokumen ini tidak mencantumkan
  angka jumlah pemeriksaan atau nilai hasil untuk bullet ini.
- **Suite fullgame recorder**
  (`tests/core/run_recorder_fullgame_tests.gd`): **ditambahkan sprint
  ini, hasil diverifikasi pemimpin tim**. Suite ini membuktikan
  recorder menangani aksi `place` dan `physics_config` penuh pada
  pertandingan penuh: rekaman pertandingan penuh dapat diputar ulang
  sampai `final_state` sama (lihat `docs/06-MULTIPLAYER.md` dan ADR
  0003). Hasil verifikasi pemimpin tim 8 Des 2026: pertandingan
  deterministik selesai 22 tembakan + 1 place sampai game over
  (winner Pemain 2) dan `replay()` mereproduksi `final_state`
  persis. Suite ini alat manual di luar CI (±4 menit).

- **Suite verifier replay mandiri**
  (`tests/core/run_verifier_tests.gd` via
  `tools/run-verifier-tests.sh`, beserta CLI berkas
  `tests/server/run_verifier_cli.gd`): **ditambahkan sprint ini,
  hasil diverifikasi pemimpin tim**. Cakupannya adalah pemeriksaan
  bukti `MatchRecorder.verify_replay_text` di luar backend dan di
  luar proses server yang memainkan pertandingan: format v2 saja
  yang diterima sebagai bukti (v1 ditolak), hash SHA-256 atas
  string `replay_json` persis, putar ulang harus mereproduksi
  `final_state`, winner harus game over, dan `replay_signature`
  diverifikasi terhadap tuple hasil. Verifier ini kini menjadi
  gerbang penerimaan: hasil dedicated_server berstatus
  `pending_verification` dan Elo/status finished hanya diterapkan
  sesudah atestasi verifier (backend sendiri tidak memutar ulang
  replay — pemeriksaan isi adalah verifier Godot). Hasil verifikasi
  pemimpin tim 8 Des 2026 pada kode final: 12 lulus, 0 gagal
  (termasuk manifest config, domain winner backend eksplisit, dan
  sidik jari round-trip JSON).
- **Harness instance proof** (`tools/run-instance-proof-test.sh`):
  **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Harness ini menjalankan rantai per-instance end-to-end: backend
  match+assignment -> launch server env (satu proses per match) ->
  klien join token -> persist replay -> lapor bertanda tangan ->
  verifier. Hasil verifikasi pemimpin tim 8 Des 2026: exit 0 —
  assignment terambil server, kedua klien ber-token di slot yang
  benar, bad bertoken salah ditolak, berkas replay persisten
  terverifikasi CLI (mode in-progress).
- **Harness orkestrasi** (`tools/run-orchestrated-match-test.sh`):
  **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Harness ini menjalankan rantai orkestrasi satu pertandingan:
  backend match+assignment -> launch server env (satu proses per
  match oleh orkestrator, termasuk mode selfplay dua sisi) ->
  persist replay -> lapor bertanda tangan -> baca hasil backend ->
  verifier CLI sebagai tahap terpisah (dengan winner backend dari
  backend). Mode selfplay pada harness ini dinyatakan sebagai
  bukti rantai, bukan pertandingan dua pemain jaringan dan bukan
  bukti jalur join token/RPC klien. Hasil verifikasi pemimpin tim
  8 Des 2026: exit 0 — selfplay 22 tembakan sampai game over,
  server melaporkan hasil bertanda tangan, backend menyimpan
  winner + replay_hash + replay_json, dan verifier CLI memvalidasi
  berkas persisten server dengan winner backend cocok.
- **Suite verifier winner-backend**
  (`tests/core/run_verifier_tests.gd` via
  `tools/run-verifier-tests.sh`, beserta CLI berkas
  `tests/server/run_verifier_cli.gd` env `VERIFY_WINNER_ID`):
  **ditambahkan sprint ini, hasil diverifikasi pemimpin tim**.
  Cakupannya adalah domain winner backend pada
  `MatchRecorder.verify_replay_text`: bila pemanggil meneruskan
  `backend_winner_id`, tanda tangan diverifikasi atas tuple dengan
  `player_id` backend itu (bukan slot sesi 1/2); tanda tangan yang
  dihitung memakai slot ditolak bila diverifikasi dengan winner
  backend, dan fallback `backend_winner_id=0` ke winner slot tetap
  dikunci sebagai kompatibilitas lokal. Verifier ini tetap
  pemeriksaan bukti terpisah di luar backend dan di luar proses
  server yang memainkan pertandingan. Dokumen ini tidak
  mencantumkan angka jumlah pemeriksaan untuk bullet ini.
- **Gerbang verifikasi dua fase hasil dedicated server**:
  keputusan gerbangnya ditambahkan sprint ini (lihat ADR 0003,
  `docs/06-MULTIPLAYER.md`, `docs/07-BACKEND.md`, dan
  `docs/12-DATABASE.md`), tetapi implementasi dua fasenya
  **BELUM teramati di kode pada pembacaan terakhir dokumentasi
  ini**. Karena itu status
  “ditambahkan sprint ini, hasil diverifikasi pemimpin tim”
  **tidak diklaim untuk gerbang ini** sampai implementasi dan
  pengujian aktualnya terverifikasi pemimpin tim. Cakupan yang
  wajib dibuktikan oleh pengujian gerbang ini sebelum klaim
  tersebut boleh ditulis adalah: laporan server tersimpan sebagai
  `pending_verification` tanpa penerapan Elo/statistik dan tanpa
  status `finished`; peserta biasa tidak dapat menyelesaikan
  match yang sudah dilaporkan server selama menunggu atestasi;
  verifier menolak replay yang manifest config-nya tidak cocok
  (`config_version -> sidik jari(physics_config)`) di samping
  penolakan putar ulang dan tanda tangan yang sudah ada; dan
  penyelesaian `finished` beserta Elo hanya terjadi sesudah
  atestasi verifier menerima, sedangkan atestasi menolak tidak
  menerapkan penyelesaian itu. Atestasi pada keputusan sprint ini
  adalah self-attestation prototype oleh proses server yang sama,
  sehingga cakupan uji ini juga tidak boleh menyatakan verifier
  proses terpisah sudah terbukti. Dokumen ini tidak mencantumkan
  angka jumlah pemeriksaan untuk bullet ini.
- **Harness orkestrasi — pembaruan gerbang verifikasi**:
  pembaruan harness orkestrasi untuk gerbang verifikasi juga
  **BELUM teramati terpasang pada pembacaan terakhir dokumentasi
  ini**, sehingga status
  “ditambahkan sprint ini, hasil diverifikasi pemimpin tim”
  **tidak diklaim untuk pembaruan gerbang ini** sampai harness
  aktualnya berubah dan terverifikasi pemimpin tim; status itu
  pada bullet harness orkestrasi sprint sebelumnya di atas tetap
  berlaku hanya untuk harness sprint sebelumnya sesuai catatan
  di bullet tersebut. Harness aktual yang teramati pada
  pembacaan terakhir masih membaca hasil backend dengan syarat
  match sudah `finished` dari dedicated server sebelum verifier
  CLI dijalankan sebagai tahap terpisah, tanpa tahap membaca
  `pending_verification`, mengirim atestasi verifier, lalu
  membaca penyelesaian sesudah atestasi. Pembaruan harness yang
  ditargetkan keputusan gerbang verifikasi adalah: sesudah
  laporan server, harness membaca status yang masih menunggu
  verifikasi, menjalankan verifier atas replay persisten
  termasuk pemeriksaan manifest config, mengirim atestasi
  verifier (`verdict` + `verifier_instance_id`), dan sesudah itu
  baru membaca hasil backend yang selesai beserta penerapan
  Elo-nya; jalur atestasi menolak juga perlu cabang uji tanpa
  penyelesaian Elo. Dokumen ini tidak mencantumkan angka jumlah
  pemeriksaan untuk bullet ini.

## Target performa (target engineering — BUKAN hasil terukur)

| Parameter | Target awal |
| --- | --- |
| Mobile gameplay | 60 FPS |
| Opsi kelas atas | 90/120 FPS bila didukung perangkat |
| Physics timestep | 1/480 s per substep (prototype anti-tunneling; biaya performa BELUM TERVERIFIKASI) |
| Multiplayer | Server-authoritative |
| Reconnection | Pemulihan pertandingan |
| Simulasi | Tidak bergantung FPS rendering (fixed timestep) |

Angka di atas adalah sasaran desain dari masterplan. Menulisnya sebagai
"hasil" sebelum diukur dilarang oleh aturan tanpa-palsu di `AGENTS.md`.
Substep 1/480 s pun harus dibuktikan lewat uji kestabilan,
performa, dan kebenaran fisika — bukan diasumsikan otomatis paling akurat.

## Pengujian perangkat (rencana)

Android kelas bawah/menengah/atas, Windows, Linux, macOS. Fokus optimasi:
draw calls, memori tekstur, kompleksitas shader, object pooling, beban
fisika, bandwidth jaringan, dan loading aset.
