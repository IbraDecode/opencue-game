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
> - Ini **bukan** multiplayer (Phase 5), **bukan** tampilan final
>   Phase 3, dan fisika masih **prototype yang belum dikalibrasi lab**
>   (lihat catatan kejujuran di `CHANGELOG.md`). AI dan backend
>   **belum diimplementasikan** — jangan diuji seolah sudah ada.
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
| `Esc` | Buka menu utama | Menampilkan menu (Mulai/Laboratory/Tentang) dan membatalkan charge. Catatan: simulasi **tidak** berhenti di belakang menu (belum ada pause) — laporkan sebagai masukan playtest bila membingungkan. |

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
- Jenis: bug fungsi / bug rasa / keterbacaan HUD / kamera / spin / power / ball-in-hand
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

- Multiplayer, matchmaking, akun/backend, dan lawan AI: **belum
  diimplementasikan** (Phase 4–6).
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
