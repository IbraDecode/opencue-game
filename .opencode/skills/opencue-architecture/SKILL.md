---
name: OpenCue Architecture
description: Prosedur menjaga arsitektur OpenCue — pemisahan simulasi fisika, rules, networking, dan backend; jalur membaca dokumen per tugas; dan pencatatan keputusan sebagai ADR. Gunakan sebelum perubahan lintas-modul atau keputusan arsitektur baru.
---

# Skill: opencue-architecture

1. Baca `AGENTS.md`, `docs/05-GAME-ARCHITECTURE.md`, dan ADR terakhir di `docs/ADR/`.
2. Pastikan pemisahan empat tanggung jawab tetap dijaga: simulasi fisika, aturan permainan, networking multiplayer, layanan backend/akun.
3. Ingat rantai authoritative: client mengirim parameter tembakan → server memvalidasi → server mensimulasikan → client menampilkan hasil. Jangan buat jalan pintas yang membiarkan client menentukan hasil.
4. Untuk tugas spesifik, baca dokumen pasangannya: multiplayer `docs/06-MULTIPLAYER.md`, backend `docs/07-BACKEND.md`, AI `docs/08-AI-SYSTEM.md` (AI memakai simulasi fisika yang sama, bukan simulasi kedua).
5. Keputusan besar (engine, pola multiplayer, struktur data) wajib menjadi ADR baru di `docs/ADR/` dengan konteks, keputusan, fakta terverifikasi, dan konsekuensi.
6. Ikuti urutan roadmap (`docs/17-ROADMAP.md`): jangan mengimplementasikan phase akhir sebelum phase fondasinya terbukti.
