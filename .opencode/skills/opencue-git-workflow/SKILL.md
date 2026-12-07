---
name: OpenCue Git Workflow
description: Prosedur Git/GitHub OpenCue — branch main/develop/feat/fix/docs, format commit Bahasa Indonesia, verifikasi lokal (validasi fondasi dan import Godot headless), Pull Request ke develop, dan larangan push langsung ke main. Gunakan untuk setiap tugas yang berakhir dengan commit atau PR.
---

# Skill: opencue-git-workflow

1. Baca `AGENTS.md` bagian branch & commit.
2. Branch: `main` stabil, `develop` untuk integrasi, `feat/<singkat>`, `fix/<singkat>`, `docs/<singkat>`, `physics/<singkat>`. Perubahan masuk lewat Pull Request ke `develop`.
3. Kerjakan di branch fitur dari `develop` terbaru. Jangan push langsung ke `main`/`develop` kecuali atas perintah eksplisit Ibra Ramdan.
4. Sebelum commit, jalankan verifikasi yang relevan dan laporkan hasilnya apa adanya:
   - `./tools/check-foundation.sh`
   - bila menyentuh `game/`: `godot --headless --path game --import --quit`
5. Format commit: `<jenis>: <ringkasan Bahasa Indonesia>`, mis. `physics: kalibrasi gesekan menggelinding`.
6. PR wajib mengisi checklist template `.github/pull_request_template.md` dengan jujur, termasuk bagian "yang belum terverifikasi".
7. Agent tidak melakukan `git push` sendiri kecuali diinstruksikan; push dilakukan maintainer/orchestrator setelah review.
