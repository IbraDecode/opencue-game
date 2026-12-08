# Panduan Playtest — OpenCue Phase 2/3

Panduan ini untuk manusia yang menguji prototipe permainan lokal OpenCue
dengan mouse dan keyboard. Tujuannya bukan sekadar mencari bug yang
membuat permainan berhenti, melainkan menilai **rasa** permainan:
bidikan, power, spin, kamera, dan penempatan bola di tangan.

> **Status saat dokumen ini ditulis (jujur):**
>
> - Scene yang diuji adalah prototipe lokal 2 pemain di
>   `game/scenes/game.tscn` dengan logika di
>   `game/gameplay/playable_game.gd`.
> - Scene lokal ini **bukan** multiplayer online, **bukan** tampilan
>   final Phase 3, dan fisika masih **prototype yang belum
>   dikalibrasi lab** (lihat catatan kejujuran di `CHANGELOG.md`).
>   Backend **belum diimplementasikan**. Lawan AI kini ada sebagai
>   **prototype Phase 4 sprint ini** (mode "Lawan AI" di menu): ujilah
>   sebagai prototype, bukan sebagai AI produksi, dan catat perilaku
>   per level apa adanya. Hasil verifikasi sprint dinyatakan oleh
>   pemimpin tim, bukan oleh panduan ini.
> - Di luar scene lokal itu, **prototype multiplayer loopback Phase 5
>   sudah dibangun sprint ini** (dijelaskan pada bagian
>   "Multiplayer loopback (2 proses)" di bawah): dedicated server
>   headless + dua klien di mesin yang sama/jaringan lokal. Itu
>   **bukan** multiplayer internet — matchmaking, ranking backend,
>   spectator/late-join penuh, enkripsi, dan autentikasi **belum ada**.
>   Reconnect kini ada sebagai **prototype token per slot loopback**
>   dengan semantik sesi di-reset saat lawan putus — token mengklaim
>   ulang slot dan menerima state terkini, **bukan** resume
>   pertandingan yang sama (detailnya pada bagian loopback). Panduan
>   ini tidak menyatakan hasil uji lulus sprint tersebut.
> - Interaksi mouse belum terverifikasi secara headless; sesi
>   playtest manusia justru cara untuk memeriksanya secara nyata.
>   Laporkan apa yang benar-benar Anda amati, bukan apa yang
>   seharusnya terjadi menurut dokumen.

## Prasyarat

- Komputer dengan mouse dan keyboard.
- **Godot 4.x dari situs resmi Godot.** Kerangka proyek di `game/`
  diverifikasi dengan 4.7.2.stable (lihat `docs/RESEARCH.md` dan
  `CONTRIBUTING.md`). Catat versi Godot yang Anda pakai pada laporan.
- Salinan repositori ini (folder `game/` adalah proyek Godot-nya).

### Cara membuka proyek

1. Buka Godot, lalu pada Project Manager pilih **Import**.
2. Arahkan ke berkas `game/project.godot` — folder yang diimpor adalah
   `game/`, bukan folder root repositori.
3. Pilih **Import & Edit** (atau **Edit** bila proyek sudah terdaftar).
4. Jalankan proyek dengan tombol **Run Project** / **Play** di editor.
   Scene utama proyek (`run/main_scene`) adalah
   `res://scenes/game.tscn`, jadi permainan langsung dimulai.

Alternatif untuk memicu import tanpa membuka editor (mis. untuk
memeriksa proyek dapat dibuka):

```bash
godot --headless --path game --import --quit
```

Ganti `godot` dengan nama biner Godot di sistem Anda bila berbeda.

## Kontrol lengkap (perilaku kode saat ini)

Kontrol di bawah berasal dari `_unhandled_input` dan HUD di
`game/gameplay/playable_game.gd`. Bila perilaku di layar berbeda dari
tabel ini, itu temuan playtest — catat dan laporkan.

| Kontrol | Aksi | Catatan |
| --- | --- | --- |
| Gerakan mouse | Membidik | Pada fase membidik, arah bidik mengikuti posisi mouse di meja. Saat bola di tangan, gerakan mouse memindahkan bola putih. |
| Tahan LMB (klik kiri) | Mengisi power | Power naik-turun (ping-pong) antara 0% dan 100% selama tombol ditahan; HUD menampilkan `Power: %`. Selama menahan, bidikan tidak berubah mengikuti mouse. |
| Lepas LMB | Menembak | Tembakan dilepas dengan kecepatan berdasarkan power saat tombol dilepas (interpolasi 1,0–8,0 menurut kode). |
| `Q` | Spin samping ke satu sisi (`+0,1` per tekanan) | Nilai spin samping tampil di HUD. Batas rentang −0,75 sampai +0,75. |
| `E` | Spin samping ke sisi sebaliknya (`−0,1` per tekanan) | Sama seperti `Q`, arah sebaliknya. |
| `R` | Spin atas/bawah (`+0,1` per tekanan) | Nilai tampil di HUD sebagai spin atas/bawah. Rentang −0,75 sampai +0,75. |
| `F` | Spin atas/bawah (`−0,1` per tekanan) | Kebalikan `R`. |
| Klik LMB saat bola di tangan | Menempatkan bola putih, lalu kembali membidik | Gerakkan mouse dulu ke posisi yang diinginkan, lalu klik. Posisi dijepit tetap di atas meja dan tidak menembus bola lain. |
| `C` | Ganti kamera | Bergantian antara kamera meja penuh (overview) dan kamera di belakang bola putih searah bidikan. |
| `Enter` (atau keypad `Enter`) | Tanding ulang | Hanya bekerja setelah pertandingan selesai (`GAME_OVER`); di fase lain tidak melakukan apa-apa. |
| `Esc` | Buka menu utama | Menampilkan menu utama (Mulai/Laboratory/Tentang, ditambah Lawan AI) dan membatalkan charge. Catatan: simulasi **tidak** berhenti di belakang menu (belum ada pause) — laporkan sebagai masukan playtest bila membingungkan. |
| Klik tombol **Lawan AI** di menu utama | Mulai mode lawan AI (prototype Phase 4) | Pada giliran AI, tembakan dijalankan sendiri oleh AI prototype (`ShotPlanner`, lihat `docs/08-AI-SYSTEM.md`); Anda mengamati, bukan membidik. Bila tombol tidak ada/tidak berfungsi, catat sebagai temuan. |
| Pilihan kesulitan di menu Lawan AI | Memilih level AI: Pemula / Mudah / Normal / Sulit / Pakar / Master | Catat level yang dipilih untuk setiap sesi/giliran yang Anda amati. Urutan dan tampilan pilihan mengikuti menu di layar — laporkan bila berbeda dari daftar ini. |

Bantuan kontrol juga ditampilkan HUD saat membidik:

```text
Mouse: bidik | Tahan LMB: power, lepas: tembak | Q/E spin | R/F atas-bawah | C kamera
```

HUD juga menampilkan giliran pemain, grup bola (bila sudah terbentuk),
pesan hasil tembakan terakhir, power, dan nilai spin saat ini.

## Tujuan playtest

Nilai kelima hal berikut secara terpisah. Tuliskan kesan Anda dengan
kata-kata sendiri; frasa “terasa enak / tidak enak” tanpa contoh
tembakan tidak cukup untuk ditindaklanjuti.

### 1. Rasa bidikan

- Apakah garis bidik, bola hantu (*ghost ball*), dan garis arah bola
  objek mudah dibaca?
- Apakah gerakan mouse terasa langsung mengikuti kursor, atau terasa
  tertinggal / terlalu sensitif / terlalu lambat?
- Apakah sudut tipis (cut) masih bisa dibaca dari bola hantu?

### 2. Kurva power

- Power bergerak ping-pong saat LMB ditahan. Apakah kecepatan
  naik-turunnya terasa wajar untuk memilih tembakan pelan sampai
  keras, atau terlalu cepat/lambat?
- Pada power rendah, apakah bola berhenti dan bergulir seperti yang
  Anda harapkan dari tembakan pelan? Pada power penuh, apakah break
  terasa terlalu lemah / terlalu kuat?
- Apakah nilai persen di HUD cukup membantu untuk mengulang power
  yang sama?

### 3. Spin

- Apakah penanda titik pukul (bola kecil merah pada bola putih)
  mudah dilihat dan sesuai dengan nilai spin di HUD?
- `Q`/`E` (samping) dan `R`/`F` (atas/bawah): apakah arah efeknya
  sesuai harapan Anda — misalnya spin bawah untuk *draw shot*,
  spin atas untuk *follow*, spin samping untuk pantulan cushion?
- Apakah efek spin terasa terlalu kuat, terlalu lemah, atau hilang
  sebelum sempat berpengaruh?

### 4. Kamera

- Kamera meja penuh (`C` untuk berpindah): apakah semua bola dan
  kantong terlihat cukup jelas untuk membidik?
- Kamera di belakang bola putih: apakah membantu membidik lurus,
  atau justru mengganggu karena sudut pandang berubah?
- Apakah perpindahan kamera mengganggu bidikan yang sedang disiapkan?

### 5. Ball-in-hand

- Setelah foul / scratch, bola putih dapat digerakkan dengan mouse.
  Apakah gerakannya mudah dikendalikan dan berhenti di tempat yang
  Anda maksud?
- Apakah bola putih pernah menumpuk/menembus bola lain, atau terjepit
  di tempat yang tidak bisa dipindahkan?
- Apakah klik untuk menempatkan terjadi tepat pada lepas/klik yang
  Anda maksud, tanpa langsung menembak?

### 6. Lawan AI (prototype Phase 4)

Mode ini baru di sprint ini, jadi tujuan playtest-nya adalah mencatat
perilaku teramati per level, bukan menyatakan AI sudah baik/buruk
secara umum. Untuk setiap level yang dicoba (Pemula, Mudah, Normal,
Sulit, Pakar, Master), catat:

- Level yang dipilih dan giliran AI ke-berapa yang Anda amati.
- **Legalitas kontak:** apakah kontak pertama bola putih dengan bola
  objek legal menurut grup/giliran saat itu, atau justru foul
  (salah bola / tanpa kontak / tanpa rail)?
- **Scratch:** apakah giliran AI berakhir dengan bola putih masuk
  kantong (scratch)?
- **Kewajaran posisi akhir:** seberapa alami posisi akhir bola putih
  dan bola objek setelah giliran AI — apakah menyisakan tembakan yang
  wajar bagi pemain berikutnya, atau justru posisi yang terasa janggal
  (mis. bola putih menempel cushion/bola lain tanpa alasan)?
- Apakah AI tampak menargetkan kantong tertentu, atau bermain aman
  (*safety shot*) ketika pot sulit?

## Multiplayer loopback (2 proses)

Bagian ini menguji **prototype dedicated server loopback Phase 5 yang
dibangun sprint ini** (lihat `docs/06-MULTIPLAYER.md`): satu server
Godot headless dan dua klien permainan, semuanya loopback/LAN saja —
**bukan** multiplayer internet. Pada prototype ini tembakan divalidasi
oleh sesi server dan klien menerima snapshot otoritatif server; klien
tidak mensimulasikan hasil. Panduan ini tidak menyatakan hasil uji
lulus — hasil verifikasi sprint dinyatakan oleh pemimpin tim; tugas
Anda di sini mencatat apa yang benar-benar teramati di kedua jendela.

### Menjalankan server

Jalankan server lebih dulu di terminal terpisah, lalu biarkan terminal
itu tetap terbuka selama uji:

```bash
godot --headless --path game res://server/server_main.tscn
```

- Ganti `godot` dengan nama biner Godot di sistem Anda bila berbeda.
- Server membaca port dari env `OPENCUE_PORT`; bila env itu tidak
  diatur, port default-nya 7000. Catat port yang dipakai pada laporan
  Anda bila Anda mengubahnya.
- Server ini adalah proses headless tanpa jendela permainan: tampilannya
  hanya di terminal tempat ia dijalankan. Catat pesan/error terminal
  server apa adanya pada laporan, terutama bila klien gagal bergabung.

### Klien kedua bergabung

1. Jalankan permainannya seperti biasa (instance pertama) dan bergabung
   ke server loopback melalui menu **Multiplayer Loopback**.
2. Untuk lawan mainnya, jalankan **instance game kedua** — misalnya
   jalankan proyek sekali lagi dari editor/biner yang sama sehingga ada
   dua jendela permainan — lalu pilih **Multiplayer Loopback** dan
   bergabung ke server loopback yang sama. Di satu komputer ini berarti
   dua jendela permainan berdampingan.
3. Lobby prototype menampung 2 pemain. Catat kapan kedua klien terlihat
   sudah berada di lobby yang sama (atau catat bila klien kedua tidak
   pernah masuk — itu temuan, bukan kegagalan sesi uji).

### Urutan uji manual

Lakukan berurutan sejauh memungkinkan, dan amati **kedua jendela**
setiap kali:

1. **Host break:** dari klien host, lakukan tembakan break. Catat
   apakah susunan bola dan geraknya muncul sama di jendela lawan,
   termasuk bola yang masuk kantong bila ada.
2. **Giliran berganti:** mainkan tembakan sampai giliran berpindah
   (mis. tembakan tanpa pot atau foul). Catat apakah indikator giliran
   di kedua jendela sepakat siapa yang boleh membidik berikutnya, dan
   apakah jendela yang bukan gilirannya tidak dapat menentukan hasil
   tembakan — yang menentukan adalah snapshot dari server.
3. **Ball-in-hand:** bila muncul (mis. setelah foul/scratch), tempatkan
   bola putih dari jendela pemain yang berhak. Catat apakah penempatan
   hanya dapat dilakukan di jendela itu, dan apakah jendela lawan
   menerima posisi bola putih yang sama setelahnya.
4. **Putus lalu reconnect prototype:** tutup jendela klien kedua di
   tengah pertandingan, lalu amati jendela yang tersisa dan terminal
   server. Pada semantik prototype, sesi server di-reset saat lawan
   putus — catat perilaku jujurnya apa adanya (pesan di jendela
   tersisa, keadaan meja yang terlihat sesudahnya, pesan server).
   Lalu buka lagi instance klien kedua dan bergabunglah ke server
   loopback yang sama melalui menu **Multiplayer Loopback**. Token
   reconnect per slot tersimpan lokal di `user://`, jadi klien yang
   sama seharusnya menyajikan token itu untuk mengklaim ulang
   slotnya. Catat pesan sinkronisasi yang benar-benar muncul
   (redaksi persisnya bila terlihat, slot yang diterima, dan apakah
   state yang diterima adalah susunan reset awal) — dan ingat: yang
   diterima adalah state terkini dari sesi yang sudah di-reset,
   **bukan** kelanjutan posisi bola sebelum jendela ditutup. Bila
   token tidak ditemukan, slot berbeda, atau pesan sinkronisasi tidak
   muncul, catat itu sebagai temuan.
5. **Uji negatif manual:**
   - **Klien ketiga ditolak:** bukalah instance game ketiga dan coba
     bergabung ke server yang sama selagi lobby sudah terisi dua
     pemain. Catat penolakan apa adanya (pesan lobby penuh/slot
     ditolak di jendela ketiga dan terminal server) dan pastikan
     pertandingan dua pemain yang sedang berjalan tidak berubah
     karenanya.
   - **Tembak di luar giliran ditolak server:** dari jendela pemain
     yang bukan gilirannya, cobalah melakukan tembakan. Catat
     penolakan server apa adanya (pesan error di jendela tersebut
     dan/atau terminal server) dan bahwa keadaan di kedua jendela
     tidak berubah karenanya. Bila UI sama sekali tidak memungkinkan
     percobaan itu dari jendela yang bukan gilirannya, catat hal itu
     apa adanya — jalur wire untuk kasus ini dicakup probe otomatis
     (lihat `docs/14-TESTING.md`).

### Checklist lapor multiplayer loopback

Salin blok ini ke laporan sesi Anda:

```markdown
Multiplayer loopback (2 proses) — [tanggal], penguji: [nama],
Godot: [versi], OS: [os/perangkat], port server (OPENCUE_PORT): [7000/format lain]
- [ ] Server dijalankan dengan godot --headless --path game res://server/server_main.tscn dan terminal server dibiarkan terbuka
- [ ] Klien pertama bergabung lewat menu Multiplayer Loopback
- [ ] Instance game kedua dibuka (jendela kedua) dan bergabung ke server yang sama
- [ ] Kedua klien terlihat berada di lobby 2 pemain yang sama
- [ ] Host break dilakukan dan susunan/gerak bola teramati di kedua jendela
- [ ] Giliran berganti teramati dan indikator giliran kedua jendela sepakat
- [ ] Ball-in-hand dicoba bila muncul: penempatan hanya dari jendela yang berhak, posisi sama di jendela lawan (atau dicatat bila tidak muncul)
- [ ] Jendela klien kedua ditutup di tengah pertandingan; perilaku jendela tersisa dan terminal server dicatat apa adanya, termasuk sesi yang di-reset pada semantik prototype (bukan resume)
- [ ] Instance klien kedua dibuka lagi dan bergabung kembali: token reconnect tersimpan lokal (user://) dipakai untuk mengklaim ulang slot yang sama, dan pesan sinkronisasi/state terkini dari server dicatat (redaksi pesan aktual, slot diterima, susunan bola terlihat)
- [ ] Instance game ketiga mencoba bergabung saat lobby penuh dan penolakannya dicatat; pertandingan dua pemain tidak berubah karenanya
- [ ] Tembakan dicoba dari jendela yang bukan gilirannya dan penolakan server dicatat (atau dicatat bila UI tidak memungkinkan percobaan itu)
- [ ] Pesan/error terminal server dan kedua klien dicatat (atau tidak ada)
- [ ] Perbedaan tampilan antarjendela dicatat sebagai temuan (atau tidak teramati)
```

### Uji manual binding assignment (loopback)

Bagian ini menguji **binding assignment sprint ini** (lihat
subseksi binding di `docs/06-MULTIPLAYER.md` dan ADR 0003): match
backend memiliki satu assignment record per match, dedicated server
mengambilnya lewat endpoint internal, dan klien bergabung dengan
join token masing-masing sehingga slot ditentukan token — bukan
urutan connect. Ini tetap satu server loopback, bukan multiplayer
internet dan bukan peluncuran satu server khusus per match.
Panduan ini tidak menyatakan hasil uji lulus — catat apa yang
benar-benar teramati, dan jangan pernah menulis token gabung penuh
di laporan Anda.

Prasyarat tambahan untuk uji ini:

- Backend berjalan dan dapat diakses server, dengan
  `GODOT_SERVER_TOKEN` yang sama antara backend dan server Godot.
- Dua akun pemain peserta yang akan dibuat match-nya lewat API.

Langkahnya:

1. **Buat match lewat API.** Siapkan dua pemain dan satu match
   antara keduanya memakai pengaturan backend yang sama seperti
   harness bukti (pendaftaran/matchmaking atau pembuatan match
   lewat API sesuai `docs/07-BACKEND.md`). Catat `match_id`-nya
   (bukan token apa pun).
2. **Ambil join token masing-masing peserta.** Setiap peserta,
   dengan token Bearer akunnya sendiri, mengambil assignment-nya
   sendiri lewat endpoint assignment peserta
   (`POST /api/v1/matches/{id}/assignment` membuat assignment-nya
   bila belum ada dan mengembalikan token milik pemanggil; `GET`
   pada endpoint yang sama hanya membaca assignment yang sudah
   dibuat). Isi token gabung itu ke config klien lokal
   `user://opencue_mp.cfg` prosesnya sendiri — bagian
   `multiplayer`, kunci `join_token` (diisi manual pada berkas
   config itu; belum ada UI untuk mengisinya, dan HUD permainan
   menampilkan penanda bahwa token gabung assignment dipakai bila
   kunci itu terisi). Token pemain pertama hanya di klien pertama,
   token pemain kedua hanya di klien kedua; jangan tertukar dan
   jangan tertukar dengan token reconnect lobby (kunci `token`
   pada config yang sama, yang diisi otomatis klien sesudah
   bergabung).
3. **Jalankan server pada mode assignment.** Jalankan server
   headless seperti pada bagian loopback di atas, dengan env yang
   menunjuk backend dan match assignment ini:
   `OPENCUE_BACKEND_URL`, `GODOT_SERVER_TOKEN` (sama dengan
   backend), `OPENCUE_BACKEND_MATCH_ID` (match dari langkah 1),
   dan `OPENCUE_REPLAY_DIR` (direktori berkas replay persisten
   server; bila env itu kosong server memakai default
   `user://replays/server`). Catat juga: bila server gagal
   mengambil assignment dari backend, ia mencatat kegagalan itu
   dan tetap listen pada mode loopback lama — untuk uji binding
   ini, anggap itu temuan bila Anda bermaksud menguji mode
   assignment. Biarkan terminal server tetap terbuka.
4. **Dua klien bergabung dengan token masing-masing.** Jalankan
   dua instance permainan dan bergabunglah ke server yang sama
   lewat menu **Multiplayer Loopback** seperti pada bagian
   loopback di atas. Bila memungkinkan, hubungkan klien pemain
   slot kedua **lebih dulu** — pada mode assignment slot yang
   diterima tetap mengikuti token gabungnya, bukan urutan
   connect. Catat slot yang diterima dan pesan terminal server
   pada kedua klien apa adanya.
5. **Satu klien dengan token salah harus ditolak.** Jalankan
   instance permainan ketiga, isi kunci `join_token` pada config
   `user://opencue_mp.cfg` klien itu dengan join token yang salah
   (bukan token peserta match ini),
   lalu coba bergabung ke server yang sama. Catat penolakan apa
   adanya (pesan di jendela ketiga dan terminal server) dan
   pastikan pertandingan dua pemain yang sah tidak berubah
   karenanya. Bila klien ketiga justru masuk atau menerima slot,
   itu temuan — catat sebagai kegagalan binding, bukan ditutup-tutupi.
6. **Selesaikan pertandingan bila memungkinkan (opsional).**
   Bila pertandingan dapat dimainkan sampai selesai, catat apakah
   satu berkas replay muncul pada direktori `OPENCUE_REPLAY_DIR`
   server dan apakah terminal server mencatat laporan hasil
   internal. Jangan menulis nilai hash/tanda tangan penuh di
   laporan bila terminal hanya mencetak prefiks — catat apa adanya.

Salin blok ini ke laporan sesi Anda:

```markdown
Binding assignment loopback — [tanggal], penguji: [nama],
Godot: [versi], OS: [os/perangkat]
- [ ] Match dibuat lewat API dan match_id dicatat (token tidak dicatat)
- [ ] Masing-masing peserta mengambil join token miliknya sendiri lewat endpoint assignment peserta (POST membuat/mengembalikan, GET membaca yang sudah dibuat) dan mengisinya ke kunci join_token pada user://opencue_mp.cfg prosesnya sendiri
- [ ] Server dijalankan pada mode assignment dengan env backend/match/token server/OPENCUE_REPLAY_DIR (default user://replays/server bila kosong), assignment termuat teramati di terminal server, terminal server dibiarkan terbuka
- [ ] Klien pemain slot kedua dihubungkan lebih dulu bila memungkinkan; slot yang diterima tetap mengikuti token gabungnya (dicatat apa adanya)
- [ ] Kedua klien sah berada di pertandingan yang sama dengan slot masing-masing
- [ ] Instance ketiga dengan join token salah mencoba bergabung dan ditolak (pesan jendela ketiga dan terminal server dicatat); pertandingan dua pemain tidak berubah
- [ ] Bila sampai selesai: berkas replay persisten teramati pada OPENCUE_REPLAY_DIR dan laporan hasil internal tercatat di terminal server (atau dicatat bila tidak teramati)
- [ ] Perbedaan perilaku antarjendela/terminal dicatat sebagai temuan (atau tidak teramati)
```

## Sesi yang disarankan (±15–20 menit)

Tidak wajib urut, tetapi urutan ini memudahkan perbandingan antar
penguji.

1. **Pembuka:** lakukan break dengan power sedang, lalu satu break
   dengan power penuh. Catat rasa power dan sebaran bola.
2. **Tembakan lurus pelan dan keras:** tanpa spin. Catat jarak
   berhenti bola putih dan apakah terasa wajar.
3. **Tembakan miring (cut):** bidikkan bola objek ke kantong dari
   sudut ±45°. Catat keterbacaan bola hantu dan hasil akhirnya.
4. **Spin atas/bawah:** tembakan lurus dengan `R` (atas) lalu `F`
   (bawah). Catat gerak bola putih setelah tabrakan.
5. **Spin samping:** tembakan ke cushion dengan dan tanpa spin
   samping (`Q`/`E`). Catat perbedaan pantulannya.
6. **Kamera:** ulangi satu bidikan yang sama pada kedua mode kamera
   (`C`). Catat mode mana yang lebih membantu.
7. **Ball-in-hand:** bila sempat mengalami foul/scratch, tempatkan
   bola putih di beberapa posisi. Catat kemudahan penempatannya.
8. **Penutup:** mainkan beberapa giliran normal sampai ada bola yang
   masuk / grup terbentuk (bila sempat), lalu catat kesan HUD dan
   pesan aturan (foul, ganti giliran, bola 8).
9. **Lawan AI (prototype Phase 4, bila sempat):** dari menu utama,
   pilih **Lawan AI**, lalu pilih satu kesulitan (mis. mulai dari
   Normal). Amati minimal beberapa giliran AI secara berurutan dan
   catat untuk tiap giliran: level, legalitas kontak pertama, ada
   tidaknya scratch, dan kewajaran posisi akhir. Bila waktu cukup,
   ulangi pada satu level rendah (Pemula/Mudah) dan satu level tinggi
   (Pakar/Master) untuk membandingkan perilaku antarlevel.

## Checklist per sesi

Salin checklist ini ke catatan sesi Anda dan centang sesuai yang
benar-benar dilakukan.

```markdown
Sesi playtest — [tanggal], penguji: [nama], Godot: [versi], OS: [os/perangkat]

Prasyarat & pembuka
- [ ] Proyek game/ berhasil diimpor dan permainan berjalan
- [ ] HUD awal terbaca (giliran pemain, pesan break)
- [ ] Break dicoba minimal dua tingkat power berbeda

Bidikan & power
- [ ] Gerakan mouse untuk membidik dicoba pada bidikan lurus dan miring
- [ ] Tahan LMB (power) dan lepas untuk menembak dicoba
- [ ] Power rendah, sedang, dan penuh masing-masing dicoba
- [ ] Catatan rasa tercantum untuk bidikan dan power

Spin
- [ ] Q/E dicoba dan nilai HUD berubah
- [ ] R/F dicoba dan nilai HUD berubah
- [ ] Efek spin pada bola putih/cushion dicatat (atau tidak teramati)

Kamera & ball-in-hand
- [ ] C ditekan untuk kedua mode kamera
- [ ] Ball-in-hand dicoba bila muncul (mouse gerak + klik LMB)
- [ ] Enter dicoba setelah pertandingan selesai (bila sampai selesai)

Lawan AI (prototype Phase 4)
- [ ] Mode Lawan AI dibuka dari tombol menu dan permainan dimulai
- [ ] Level kesulitan dicatat: [Pemula / Mudah / Normal / Sulit / Pakar / Master]
- [ ] Minimal beberapa giliran AI diamati berurutan pada level di atas
- [ ] Untuk tiap giliran AI yang dicatat: kontak pertama legal atau foul (tanpa rail / salah bola / tanpa kontak)
- [ ] Untuk tiap giliran AI yang dicatat: terjadi scratch atau tidak
- [ ] Posisi akhir bola putih/bola objek setelah giliran AI dicatat (seberapa alami / menyulitkan / memudahkan tembakan berikutnya)
- [ ] Kesan apakah AI menargetkan pot atau bermain safety dicatat (atau tidak teramati)
- [ ] Perbandingan antarlevel dicatat bila lebih dari satu level dicoba (level: [...] perilaku berbeda: [...])

Penutup
- [ ] Tidak ada crash / error yang menghentikan permainan (atau dicatat)
- [ ] Setiap anomali ditulis sebagai laporan dengan formulir di bawah
- [ ] Skenario fisika yang berkesan dicatat pada tabel kalibrasi di bawah
```

## Formulir laporan bug rasa (siap salin)

Satu laporan untuk satu masalah. Salin blok berikut untuk setiap
temuan, termasuk temuan “hanya terasa aneh” — bila bisa diulang,
tuliskan sebagai skenario pada tabel kalibrasi di bawah.

```markdown
### Laporan playtest: [judul singkat]

- Tanggal & penguji:
- Perangkat / OS / versi Godot:
- Jenis: bug fungsi / bug rasa / keterbacaan HUD / kamera / spin / power / ball-in-hand / lawan AI (sebutkan levelnya)
- Langkah reproduksi:
  1. [...]
  2. [...]
- Diharapkan:
- Aktual (yang terlihat/terasa):
- Skenario tembakan (bila relevan): posisi bola putih [...], bola
  objek [...], power [...%] , spin samping [...] atas/bawah [...],
  perkiraan sudut [...]
- Tangkapan layar / rekaman (bila ada):
- Catatan tambahan:
```

## Masukan playtest sebagai data kalibrasi fisika Phase 1

Pengembang OpenCue mengerjakan fisika dengan prinsip *physics first*
(lihat `AGENTS.md`): konstanta fisika tidak diubah berdasarkan
“feeling”, melainkan lewat pengujian regresi dan pencatatan alasan
di `docs/04-PHYSICS-ENGINE.md`.

Karena itu, laporan playtest Anda berharga terutama bila berisi
**skenario yang dapat diulang**, bukan hanya kesan umum. Setiap
pengamatan rasa yang berkesan sebaiknya dicatat sebagai satu baris
skenario:

| No | Posisi bola putih & bola objek | Power / speed | Offset spin (samping, atas/bawah) | Diharapkan | Aktual | Catatan rasa |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | [isi] | [isi] | [isi] | [isi] | [isi] | [isi] |
| 2 | [isi] | [isi] | [isi] | [isi] | [isi] | [isi] |

Contoh isian (format saja, bukan hasil pengukuran): “bola putih di
titik break, bola objek lurus 1 m di depan, power 30%, spin bawah
penuh; diharapkan bola putih tertarik mundur setelah tabrakan;
aktual: [...]”.

Apa yang terjadi pada masukan Anda setelah terkumpul:

1. Tim mencoba **mengulang skenario** tersebut pada physics
   laboratory / suite pengujian fisika (`tests/physics/`).
2. Bila skenario terbukti berbeda dari model, perubahan konstanta
   atau model dicatat alasannya dan diuji regresinya sebelum
   dianggap perbaikan — kesan satu sesi playtest tidak langsung
   mengubah konstanta.
3. Nilai awal fisika saat ini berasal dari literatur (lihat
   `docs/RESEARCH.md`) dan **belum dikalibrasi lab**; data skenario
   playtest adalah salah satu bahan untuk kalibrasi itu. Karena itu
   tuliskan posisi, power, dan spin yang Anda pakai selengkap
   mungkin.

## Hal yang belum ada (bukan bug playtest)

- Multiplayer internet, matchmaking, dan akun/backend: **belum
  diimplementasikan** (Phase 5–6). Prototype multiplayer loopback
  sprint ini (server headless + dua klien, loopback/LAN saja) sudah
  ada dan diuji lewat bagian "Multiplayer loopback (2 proses)" di
  atas, tetapi lobby publik/matchmaking/ranking backend,
  spectator/late-join penuh, enkripsi, dan autentikasi **belum ada**
  (lihat `docs/06-MULTIPLAYER.md`). Reconnect kini ada sebagai
  prototype loopback token per slot: sesi di-reset saat lawan putus,
  token mengklaim ulang slot dan menerima state terkini — bukan
  resume pertandingan yang sama (langkah ujinya ada pada bagian
  loopback di atas). Lawan AI bukan multiplayer: ia adalah
  prototype Phase 4 lokal sprint ini (lihat `docs/08-AI-SYSTEM.md`
  untuk keterbatasannya, termasuk belum ada kurva masse lanjutan dan
  evaluasi satu tembakan greedy).
- Menu pause / `Esc`: menu utama sudah ada, tetapi simulasi tidak berhenti (belum ada pause sungguhan) di prototipe ini.
- Tampilan final Phase 3: meja, bola, dan HUD masih prototipe kasar
  yang disengaja. Nilai keterbacaannya, tetapi jangan mengharapkan
  aset final.
- Dukungan sentuh / layar sentuh dan gamepad: **tidak diklaim**
  dalam panduan ini; playtest ini untuk mouse dan keyboard.

Terima kasih sudah menguji. Laporan yang jujur — termasuk “tidak
teramati masalah” pada suatu aspek — lebih berguna daripada laporan
yang mengarang hasil.

Anomalyid By Ibra Ramdan
