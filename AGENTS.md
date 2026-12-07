# AGENTS.md — Instruksi Induk untuk Semua Coding Agent

Dokumen ini adalah sumber instruksi utama untuk semua coding agent yang
bekerja di repositori OpenCue (OpenCode, Claude Code, Codex, Gemini CLI,
dan agent lain). Berkas `CLAUDE.md` dan `GEMINI.md` hanya menunjuk ke
dokumen ini agar tidak terjadi instruksi ganda yang bertentangan.

## Identitas proyek

- Nama produk: **OpenCue** — game billiard open-source.
- Developer: **ANOMALYID** — Ibra Ramdan.
- Tanda tangan resmi proyek: **Anomalyid By Ibra Ramdan**
- Repositori utama: `opencue-game` (game client Godot di folder `game/`).

## Aturan keras (hard rules)

1. **Bahasa Indonesia.** Semua dokumentasi, penjelasan, komentar untuk
   manusia, dan komunikasi proyek ditulis dalam Bahasa Indonesia.
   Nama teknis (mis. `fixed timestep`, `server-authoritative`) tetap boleh
   dipakai sebagai istilah.
2. **Tanpa palsu (no-fake rule).** Jangan mengarang: lisensi, versi,
   URL, angka performa, hasil pengujian, atau status implementasi.
   - Setiap klaim lisensi/versi wajib diverifikasi ke sumber primer
     (berkas `LICENSE` upstream, GitHub API, atau dokumentasi resmi)
     dan tanggal verifikasinya dicatat di `docs/RESEARCH.md`.
   - Bila tidak terverifikasi, tulis eksplisit `BELUM TERVERIFIKASI`.
3. **Physics first.** Perubahan fisika tidak boleh dilakukan berdasarkan
   "feeling". Setiap perubahan konstanta atau model fisika wajib:
   - menjalankan pengujian regresi pada `tests/physics/`, dan
   - mencatat alasan perubahannya di dokumen terkait (`docs/04-PHYSICS-ENGINE.md`).
4. **Lisensi upstream adalah batas keras.**
   - `tailuge/billiards` berlisensi **GPL-3.0**: pelajari model matematikanya,
     **dilarang menyalin kode** ke proyek MIT ini.
   - `sourcequench/pool_physics` (MIT) dan `rockymount114/cueforge`
     (MIT/Apache-2.0) boleh menjadi referensi implementasi dengan
     atribusi yang benar.
   - Aset (model, tekstur, font, audio) apa pun wajib dicatat lisensinya
     di `assets/ASSET-REGISTRY.md` sebelum dipakai.
5. **Pemisahan tanggung jawab.** Jangan mencampur empat hal ini dalam satu
   modul: simulasi fisika, aturan permainan (rules), networking
   multiplayer, dan layanan backend/akun.
6. **Server-authoritative untuk kompetitif.** Client tidak pernah
   menentukan hasil akhir pertandingan. Client hanya mengirim parameter
   tembakan (arah, power, spin); server memvalidasi dan mensimulasikan.
7. **Branch & commit.**
   - `main` adalah branch stabil; perubahan masuk lewat Pull Request.
   - Branch pengembangan: `develop`; branch fitur: `feat/<nama-singkat>`,
     perbaikan: `fix/<nama-singkat>`, dokumentasi: `docs/<nama-singkat>`.
   - Format pesan commit: `jenis: ringkasan singkat` (Bahasa Indonesia),
     mis. `feat: tambah simulasi gesekan bola`.
   - Jangan push langsung ke `main` kecuali atas perintah eksplisit
     pemilik proyek (Ibra Ramdan).
8. **Klaim selesai harus bukti.** Agent tidak boleh menyatakan sesuatu
   "selesai/berhasil" tanpa menjalankan verifikasi yang relevan
   (menjalankan test, membuka proyek headless, membaca output `gh`).

## Urutan prioritas pengembangan

Ikuti `docs/17-ROADMAP.md`. Ringkasannya: Phase 0 Fondasi → Phase 1
Physics Prototype + Physics Laboratory → Phase 2 Core Gameplay (8-ball) →
Phase 3 Visual & UX → Phase 4 AI → Phase 5 Multiplayer → Phase 6 Backend
→ Phase 7 Ekspansi mode → Phase 8 Public Release.

Jangan membangun backend, matchmaking, tournament, atau mode lain sebelum
fisika dan core gameplay terbukti baik. Arsitekturnya disiapkan sejak awal;
implementasinya mengikuti prioritas.

## Di mana membaca sebelum bekerja

| Tugas | Baca dulu |
| --- | --- |
| Fisika / simulasi | `docs/04-PHYSICS-ENGINE.md` |
| Arsitektur game | `docs/05-GAME-ARCHITECTURE.md` |
| Multiplayer | `docs/06-MULTIPLAYER.md` |
| Backend | `docs/07-BACKEND.md` |
| AI lawan | `docs/08-AI-SYSTEM.md` |
| Teknologi & lisensi | `docs/11-TECH-STACK.md`, `docs/RESEARCH.md` |
| Pengujian | `docs/14-TESTING.md` |
| Struktur tim & peran agent | `docs/TEAM.md` |

Agent khusus per peran ada di `.opencode/agents/`; skill prosedural ada di
`.opencode/skills/` (mis. `opencue-physics`, `opencue-architecture`).

## Definisi selesai yang jujur

Sebuah tugas dinyatakan selesai hanya bila: (1) kode/dokumen ditulis,
(2) verifikasi dijalankan dan hasilnya dilaporkan apa adanya,
(3) perubahan yang belum terverifikasi dinyatakan eksplisit.

---

**Anomalyid By Ibra Ramdan**
