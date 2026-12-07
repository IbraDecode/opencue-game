---
name: OpenCue Physics
description: Prosedur kerja fisika OpenCue — membaca spesifikasi fisika, batas lisensi referensi, dan kewajiban pengujian regresi sebelum/sesudah setiap perubahan model atau konstanta fisika. Gunakan untuk semua tugas simulasi bola, tabrakan, gesekan, spin, cushion, dan pocket.
---

# Skill: opencue-physics

1. Baca `AGENTS.md`, `docs/04-PHYSICS-ENGINE.md`, dan `docs/RESEARCH.md`.
2. Patuhi batas lisensi: `tailuge/billiards` (GPL-3.0) hanya dipelajari modelnya — dilarang menyalin kode. `sourcequench/pool_physics` (MIT) dan `rockymount114/cueforge` (MIT/Apache-2.0) boleh menjadi referensi dengan atribusi.
3. Fisika adalah modul kustom fixed timestep, terpisah dari rendering/UI/rules/networking.
4. Sebelum mengubah model/konstanta: jalankan pengujian regresi yang ada dan catat hasilnya.
5. Lakukan perubahan sekecil mungkin. Tambahkan atau perbarui skenario di `tests/physics/` (kolisi, gesekan, spin, cushion, pocket, settling).
6. Jalankan ulang pengujian; bandingkan sebelum–sesudah secara numerik, lalu catat alasan dan hasil perbandingan di `docs/04-PHYSICS-ENGINE.md`.
7. Jalankan suite regresi dengan `./tools/run-physics-tests.sh` (suite ada di `tests/physics/run_tests.gd`) dan physics laboratory visual di `game/physics_lab/lab.tscn`. Bila suite gagal, laporkan apa adanya — jangan mengklaim fisika benar hanya dari tampilan visual.
