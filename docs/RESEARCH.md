# Riset Terverifikasi

Dokumen ini adalah bukti dasar klaim-klaim proyek. Tiap fakta di bawah
diperoleh dari **sumber primer** pada **7 Desember 2026** melalui:

- GitHub API (`gh api repos/<owner>/<repo>`, termasuk field
  `license.spdx_id`),
- pembacaan berkas `LICENSE` upstream secara langsung,
- GitHub API rilis (`repos/godotengine/godot/releases/latest`),
- dokumentasi resmi OpenCode (`https://opencode.ai/docs/`),
- eksekusi lokal biner Godot resmi (`--version` dan import headless).

Aturan: lisensi dapat berubah sewaktu-waktu. **Sebelum menyalin atau
memakai apa pun dari proyek lain, verifikasi ulang pada tanggal itu.**

## Hasil verifikasi

| Proyek | Lisensi terverifikasi | Fakta terverifikasi | Kesimpulan penggunaan di OpenCue |
| --- | --- | --- | --- |
| `tailuge/billiards` | **GPL-3.0** (SPDX GitHub API; dikonfirmasi ulang via endpoint `/license`) | Deskripsi upstream: "billiards physics in the browser". Tidak terarsip. | **Hanya dipelajari model matematikanya. DILARANG menyalin kode** ke proyek MIT ini (akan mengkontaminasi lisensi). Implementasi harus independen. |
| `sourcequench/pool_physics` | MIT (SPDX GitHub API) | Deskripsi upstream: engine fisika billiard Dart murni yang dibatasi hasil eksperimen Dr. Dave Alciatore. | Boleh menjadi referensi model/implementasi dengan atribusi sesuai MIT. Perlu porting konsep, bukan dependensi langsung (bahasa Dart). |
| `rockymount114/cueforge` | **Dual MIT / Apache-2.0** menurut berkas `LICENSE` upstream ("either of … at your option"). GitHub API menandainya `NOASSERTION` karena bentuk dual-license. | Root repo berisi proyek Rust (`Cargo.toml`), `PHYSICS.md`, `ARCHITECTURE.md`, `AGENTS.md`. | Boleh dipelajari/dipakai dengan mengikuti syarat salah satu lisensi + atribusi. Jangan berkas pada label GitHub saja; baca berkas LICENSE-nya. |
| `godotengine/godot` | MIT (SPDX GitHub API) | Rilis stabil terbaru saat verifikasi: **4.7.2-stable** (tag rilis; asset `Godot_v4.7.2-stable_linux.x86_64.zip` tersedia). Biner resmi yang diunduh melaporkan `4.7.2.stable.official.ed1daf0bf` dan berhasil membuka `game/` headless (exit 0). | Engine utama OpenCue. Wajib mencantumkan pemberitahuan lisensi Godot sesuai syarat MIT-nya. |
| OpenCode (dokumentasi resmi) | — | Halaman `docs/agents` dan `docs/skills` versi V2: agent proyek = Markdown di `.opencode/agents/<nama>.md` (frontmatter `description`, `mode`, `permissions` berupa daftar aturan); skill proyek = `.opencode/skills/<id>/SKILL.md` (frontmatter `name`, `description`). | Format `.opencode/` di repositori ini mengikuti format V2 tersebut persis. Model AI tidak ditebak/di-hardcode di berkas agent. |

## Yang SENGAJA belum diklaim

- **Mathavan, Jackson & Parkin — model pantulan cushion** disebut di
  masterplan awal sebagai referensi. Pada Phase 0 makalahnya **belum
  diakses dan diverifikasi langsung** oleh tim. Status:
  **BELUM TERVERIFIKASI** — tugas riset Phase 1 sebelum modelnya dipakai.
- Jumlah bintang/fork dan metrik popularitas **tidak** dipakai dalam
  dokumen ini sebagai bukti kualitas, karena angka tersebut berubah dan
  bukan bukti kebenaran teknis.
- Klaim performa apa pun (FPS, latensi, kapasitas server) adalah
  **target**, bukan hasil terukur, sampai ada pengujian nyata.
- Fitur yang tertulis sebagai "direncanakan" di dokumen lain memang
  **belum diimplementasikan**.

## Cara memverifikasi ulang (untuk kontributor/agent)

```bash
gh api repos/tailuge/billiards --jq .license.spdx_id
gh api repos/sourcequench/pool_physics --jq .license.spdx_id
gh api repos/rockymount114/cueforge/contents/LICENSE --jq .content | base64 -d | head
gh api repos/godotengine/godot/releases/latest --jq .tag_name
```

Hasil verifikasi ulang yang mengubah kesimpulan wajib dicatat di dokumen
ini dengan tanggal baru.
