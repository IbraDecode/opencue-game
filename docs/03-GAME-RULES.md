# 03 — Aturan Permainan

**Status: TERIMPLEMENTASI sebagai modul logika murni Phase 2**
(`game/rules/eight_ball_rules.gd`, 12 pengujian di
`tests/rules/run_tests.gd`). Varian yang dipakai adalah
penyederhanaan deterministik yang didokumentasikan di bawah;
penyesuaian varian WPA penuh (mis. aturan break dan spot) adalah
pekerjaan lanjutan yang harus diputuskan maintainer, bukan diasumsikan.

## Varian Phase 2

- Meja terbuka sampai bola grup masuk secara legal tanpa foul.
  Grup pemain ditentukan bola grup pertama yang masuk mengikuti
  urutan waktu pocket.
- Foul: scratch (bola putih masuk), tidak menyentuh bola objek,
  kontak pertama bukan target legal (termasuk bola 8 di meja
  terbuka), atau kontak legal tanpa rel sesudahnya dan tanpa bola
  masuk.
- Bola yang masuk pada tembakan foul tetap masuk (tidak di-spot),
  tetapi grup tidak terbentuk pada tembakan foul.
- Bola 8 pada break tanpa foul ditempatkan ulang (respot).
- Bola 8 terlalu awal = kalah. Bola 8 legal setelah grup habis
  tanpa foul = menang.
- Tembakan sah yang memasukkan bola sendiri = lanjut giliran.
  Foul = giliran berpindah + bola di tangan.

## Antarmuka dengan simulasi

Gameplay (scene) membangun ringkasan tembakan dari event simulasi:
`pocketed_ids` (urut waktu), `cue_pocketed`, `first_hit_id`,
`rail_after_contact`, `is_break` — lalu `EightBallRules` memutuskan
hasilnya. Modul fisika tidak tahu soal aturan; modul aturan tidak
menggerakkan bola. Pemisahan ini sesuai `docs/05-GAME-ARCHITECTURE.md`.

## Belum termasuk

Penempatan bola bebas sesudah foul yang presisi (prototype Phase 2
menempatkan dari posisi mouse dengan validasi tumpang tindih
sederhana), aturan 9-ball/snooker/carom (Phase 7), dan arbitrasi
multiplayer server (Phase 5).
