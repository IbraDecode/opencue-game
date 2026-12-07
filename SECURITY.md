# Kebijakan Keamanan — OpenCue

## Melaporkan kerentanan

Jangan membuka issue publik untuk kerentanan keamanan. Laporkan secara
privat kepada maintainer proyek (Ibra Ramdan / ANOMALYID) melalui GitHub,
dengan rincian secukupnya agar dapat direproduksi:

- komponen yang terdampak (client, server, backend, atau dependensi),
- langkah reproduksi,
- dampak yang mungkin terjadi.

Jangan sertakan kredensial, token, atau data pribadi siapa pun dalam
laporan. Kepala laporan yang bertanggung jawab akan dikonfirmasi,
diperbaiki, lalu diumumkan dalam `CHANGELOG.md` setelah tersedia
perbaikannya (tanpa detail yang membahayakan pengguna lain).

## Cakupan desain saat ini

Keputusan arsitektur keamanan utama OpenCue (rencana Phase 5–6, lihat
`docs/06-MULTIPLAYER.md` dan `docs/07-BACKEND.md`):

- Multiplayer kompetitif bersifat **server-authoritative**: client tidak
  menentukan hasil pertandingan, sehingga hasil tidak dapat dipalsukan
  dari sisi client.
- Backend mewajibkan autentikasi, otorisasi, validasi input, rate
  limiting, dan logging pada setiap endpoint.

Pada Phase 0–1 belum ada server/backend yang berjalan, jadi permukaan
serangan saat ini terbatas pada repositori dan dependensi pengembangan.
