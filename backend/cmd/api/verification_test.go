// Tes verifikasi dua fase hasil dedicated server: perekaman internal
// hanya menyetel pending_verification tanpa Elo, peserta dan laporan
// internal kedua ditolak 409 selama menunggu, lalu verify verified
// menerapkan hasil (termasuk seri lewat server_winner_id) sedangkan
// verify rejected menandai rejected_verification tanpa Elo. Juga
// validasi endpoint verify (auth token server, verdict, instance).
package main

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
)

const tokenServerVerifikasiUji = "token-server-rahasia-uji"

// siapkanSkenarioVerifikasi membuat server uji bertoken server dengan
// dua pemain dan satu match ranked pending dari matchmaking. Setiap
// skenario memakai server/store baru agar match-nya tepat satu.
func siapkanSkenarioVerifikasi(t *testing.T) (http.Handler, authJSON, authJSON, matchJSON) {
	t.Helper()
	h := serverUjiTokenServer(tokenServerVerifikasiUji)
	a := registerPemain(t, h, "verif_a@contoh.id", "verif_a")
	b := registerPemain(t, h, "verif_b@contoh.id", "verif_b")
	match := buatMatchRankedMatchmaking(t, h, a, b)
	return h, a, b, match
}

// laporHasilInternalUji mengirim satu hasil internal yang
// tanda tangannya valid (hash dihitung dari replay_json yang sama,
// config_version 2) dan mengembalikan respons mentah beserta
// replay_json yang dikirim.
func laporHasilInternalUji(t *testing.T, h http.Handler, matchID, winnerID int64) (int, []byte, string) {
	t.Helper()
	replayJSON := fmt.Sprintf(`{"config_version":2,"actions":[{"type":"shot","power":0.5}],"final_state":"selesai","match_mock":%d}`, matchID)
	replayHash := hashSHA256Hex(replayJSON)
	sig := tandaTanganHasil(tokenServerVerifikasiUji, matchID, winnerID, replayHash, 2)
	code, raw := doReqServerToken(t, h, http.MethodPost,
		fmt.Sprintf("/internal/matches/%d/result", matchID),
		map[string]any{
			"winner_id":        winnerID,
			"replay_hash":      replayHash,
			"config_version":   2,
			"replay_signature": sig,
			"replay_json":      replayJSON,
		}, tokenServerVerifikasiUji)
	return code, raw, replayJSON
}

// profilPemainUji membaca profil publik satu pemain dengan tokennya
// sendiri dan menuntut 200.
func profilPemainUji(t *testing.T, h http.Handler, pemain authJSON) playerJSON {
	t.Helper()
	code, raw := doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", pemain.Player.ID), nil, pemain.Token)
	if code != http.StatusOK {
		t.Fatalf("profil %s: status %d body %s, ingin 200", pemain.Player.Username, code, raw)
	}
	return decodeJSON[playerJSON](t, raw)
}

func TestVerifikasiDuaFaseVerified(t *testing.T) {
	h, a, b, match := siapkanSkenarioVerifikasi(t)

	// Verify sebelum ada laporan server (masih pending biasa) -> 409.
	code, raw := panggilVerifyInternal(t, h, match.ID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, tokenServerVerifikasiUji)
	if code != http.StatusConflict {
		t.Fatalf("verify pada match pending biasa: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Pertandingan tidak sedang menunggu verifikasi." {
		t.Fatalf("pesan verify pending biasa = %q body %s", errRes.Error.Message, raw)
	}

	// Fase pertama: lapor internal B menang -> 200 pending_verification,
	// elo_changes null, rating/statistik belum berubah sama sekali.
	code, raw, replayJSON := laporHasilInternalUji(t, h, match.ID, b.Player.ID)
	if code != http.StatusOK {
		t.Fatalf("lapor internal: status %d body %s, ingin 200", code, raw)
	}
	rekaman := decodeJSON[matchJSON](t, raw)
	if rekaman.Status != "pending_verification" || rekaman.VerificationStatus != "pending_verification" ||
		rekaman.WinnerID == nil || *rekaman.WinnerID != b.Player.ID || rekaman.EloChanges != nil ||
		rekaman.ResultSource != "dedicated_server" {
		t.Fatalf("rekaman harus pending_verification tanpa Elo: %+v body %s", rekaman, raw)
	}
	for _, pemainUji := range []authJSON{a, b} {
		if p := profilPemainUji(t, h, pemainUji); p.Rating != 1000 || p.Wins != 0 || p.Losses != 0 || p.Draws != 0 {
			t.Fatalf("profil %s berubah sebelum verifikasi: %+v", pemainUji.Player.Username, p)
		}
	}

	// Peserta tidak dapat menimpa hasil server yang menunggu verifikasi.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusConflict {
		t.Fatalf("result peserta saat pending_verification: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Hasil server menunggu verifikasi replay." {
		t.Fatalf("pesan result peserta = %q body %s", errRes.Error.Message, raw)
	}

	// Laporan internal kedua saat pending_verification -> 409.
	code, raw, _ = laporHasilInternalUji(t, h, match.ID, a.Player.ID)
	if code != http.StatusConflict {
		t.Fatalf("internal kedua saat pending_verification: status %d body %s, ingin 409", code, raw)
	}

	// replay_json yang direkam terbaca identik lewat GET replay
	// internal sebelum keputusan verifikasi diambil.
	code, raw = doReqServerToken(t, h, http.MethodGet, fmt.Sprintf("/internal/matches/%d/replay", match.ID), nil, tokenServerVerifikasiUji)
	if code != http.StatusOK {
		t.Fatalf("GET replay saat pending_verification: status %d body %s, ingin 200", code, raw)
	}
	if replay := decodeJSON[internalReplayJSON](t, raw); replay.ReplayJSON != replayJSON ||
		replay.WinnerID == nil || *replay.WinnerID != b.Player.ID {
		t.Fatalf("replay saat pending_verification tidak identik: %+v body %s", replay, raw)
	}

	// Validasi endpoint verify: auth token server yang sama persis.
	for _, token := range []string{"", "token-salah"} {
		code, raw = panggilVerifyInternal(t, h, match.ID, map[string]any{
			"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
		}, token)
		if code != http.StatusUnauthorized {
			t.Fatalf("verify token %q: status %d body %s, ingin 401", token, code, raw)
		}
	}
	hMati := serverUjiTokenServer("")
	code, raw = panggilVerifyInternal(t, hMati, match.ID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, "token-apa-pun")
	if code != http.StatusServiceUnavailable {
		t.Fatalf("verify tanpa token env: status %d body %s, ingin 503", code, raw)
	}

	// Validasi verify: verdict selain verified/rejected -> 400;
	// verifier_instance_id kosong atau >64 karakter -> 400.
	kasusVerifyInvalid := []map[string]any{
		{"verdict": "diterima", "verifier_instance_id": "verifikator-uji-1"},
		{"verifier_instance_id": "verifikator-uji-1"},
		{"verdict": "verified", "verifier_instance_id": ""},
		{"verdict": "verified", "verifier_instance_id": strings.Repeat("v", 65)},
	}
	for i, body := range kasusVerifyInvalid {
		code, raw = panggilVerifyInternal(t, h, match.ID, body, tokenServerVerifikasiUji)
		if code != http.StatusBadRequest {
			t.Fatalf("verify invalid kasus %d: status %d body %s, ingin 400", i, code, raw)
		}
	}

	// Verify match tak ada dengan body valid -> 404.
	code, raw = panggilVerifyInternal(t, h, 9999, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, tokenServerVerifikasiUji)
	if code != http.StatusNotFound {
		t.Fatalf("verify match tak ada: status %d body %s, ingin 404", code, raw)
	}

	// Semua kegagalan di atas tidak mengubah keadaan: masih
	// pending_verification dan rating tetap 1000.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match sesudah verify gagal: status %d body %s, ingin 200", code, raw)
	}
	if lm := decodeJSON[matchesJSON](t, raw); len(lm.Matches) != 1 ||
		lm.Matches[0].Status != "pending_verification" || lm.Matches[0].VerificationStatus != "pending_verification" {
		t.Fatalf("match berubah oleh verify yang gagal: %+v", lm.Matches)
	}
	if p := profilPemainUji(t, h, b); p.Rating != 1000 || p.Wins != 0 {
		t.Fatalf("rating B berubah oleh verify yang gagal: %+v", p)
	}

	// Fase kedua verified: finished/verified dan Elo K=32 diterapkan.
	terverifikasi := verifikasiVerified(t, h, match.ID, tokenServerVerifikasiUji)
	keyA := fmt.Sprintf("%d", a.Player.ID)
	keyB := fmt.Sprintf("%d", b.Player.ID)
	if terverifikasi.Status != "finished" || terverifikasi.VerificationStatus != "verified" ||
		terverifikasi.WinnerID == nil || *terverifikasi.WinnerID != b.Player.ID ||
		terverifikasi.EloChanges[keyA] != -16 || terverifikasi.EloChanges[keyB] != 16 {
		t.Fatalf("hasil sesudah verified tidak sesuai: %+v", terverifikasi)
	}
	if p := profilPemainUji(t, h, a); p.Rating != 984 || p.Losses != 1 || p.Wins != 0 {
		t.Fatalf("A sesudah verified harus 984/losses 1: %+v", p)
	}
	if p := profilPemainUji(t, h, b); p.Rating != 1016 || p.Wins != 1 || p.Losses != 0 {
		t.Fatalf("B sesudah verified harus 1016/wins 1: %+v", p)
	}

	// Verify kedua kali (sudah finished) -> 409.
	code, raw = panggilVerifyInternal(t, h, match.ID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, tokenServerVerifikasiUji)
	if code != http.StatusConflict {
		t.Fatalf("verify kedua sesudah finished: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Pertandingan tidak sedang menunggu verifikasi." {
		t.Fatalf("pesan verify kedua = %q body %s", errRes.Error.Message, raw)
	}
}

func TestVerifikasiDitolakMenolakHasilServer(t *testing.T) {
	h, a, b, match := siapkanSkenarioVerifikasi(t)

	code, raw, _ := laporHasilInternalUji(t, h, match.ID, b.Player.ID)
	if code != http.StatusOK {
		t.Fatalf("lapor internal: status %d body %s, ingin 200", code, raw)
	}
	if rekaman := decodeJSON[matchJSON](t, raw); rekaman.Status != "pending_verification" {
		t.Fatalf("rekaman harus pending_verification: %+v body %s", rekaman, raw)
	}

	// Selama menunggu, peserta dan laporan internal kedua ditolak 409.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": a.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("result peserta saat menunggu: status %d body %s, ingin 409", code, raw)
	}
	code, raw, _ = laporHasilInternalUji(t, h, match.ID, a.Player.ID)
	if code != http.StatusConflict {
		t.Fatalf("internal kedua saat menunggu: status %d body %s, ingin 409", code, raw)
	}

	// Verify rejected: 200 rejected_verification/rejected, winner
	// laporan server dipertahankan sebagai catatan, Elo tidak pernah
	// diterapkan.
	code, raw = panggilVerifyInternal(t, h, match.ID, map[string]any{
		"verdict": "rejected", "verifier_instance_id": "verifikator-uji-9",
	}, tokenServerVerifikasiUji)
	if code != http.StatusOK {
		t.Fatalf("verify rejected: status %d body %s, ingin 200", code, raw)
	}
	ditolak := decodeJSON[matchJSON](t, raw)
	if ditolak.Status != "rejected_verification" || ditolak.VerificationStatus != "rejected" ||
		ditolak.WinnerID == nil || *ditolak.WinnerID != b.Player.ID || ditolak.EloChanges != nil {
		t.Fatalf("hasil rejected tidak sesuai: %+v body %s", ditolak, raw)
	}
	for _, pemainUji := range []authJSON{a, b} {
		if p := profilPemainUji(t, h, pemainUji); p.Rating != 1000 || p.Wins != 0 || p.Losses != 0 || p.Draws != 0 {
			t.Fatalf("profil %s berubah padahal hasil ditolak: %+v", pemainUji.Player.Username, p)
		}
	}

	// Verify lagi -> 409; peserta tetap ditolak; internal tetap ditolak.
	code, raw = panggilVerifyInternal(t, h, match.ID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-9",
	}, tokenServerVerifikasiUji)
	if code != http.StatusConflict {
		t.Fatalf("verify sesudah rejected: status %d body %s, ingin 409", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("result peserta sesudah rejected: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Hasil server menunggu verifikasi replay." {
		t.Fatalf("pesan result peserta sesudah rejected = %q body %s", errRes.Error.Message, raw)
	}
	code, raw, _ = laporHasilInternalUji(t, h, match.ID, b.Player.ID)
	if code != http.StatusConflict {
		t.Fatalf("internal sesudah rejected: status %d body %s, ingin 409", code, raw)
	}
}

func TestVerifikasiSeriServerMemakaiServerWinner(t *testing.T) {
	h, a, b, match := siapkanSkenarioVerifikasi(t)

	// Laporan seri: winner_id publik nil, tetapi server_winner_id
	// internal menyimpan 0 agar verifikasi dapat menerapkan seri.
	code, raw, _ := laporHasilInternalUji(t, h, match.ID, 0)
	if code != http.StatusOK {
		t.Fatalf("lapor internal seri: status %d body %s, ingin 200", code, raw)
	}
	rekaman := decodeJSON[matchJSON](t, raw)
	if rekaman.Status != "pending_verification" || rekaman.WinnerID != nil || rekaman.EloChanges != nil {
		t.Fatalf("rekaman seri harus pending_verification tanpa pemenang publik: %+v body %s", rekaman, raw)
	}
	for _, pemainUji := range []authJSON{a, b} {
		if p := profilPemainUji(t, h, pemainUji); p.Rating != 1000 || p.Draws != 0 {
			t.Fatalf("seri belum terverifikasi tidak boleh mengubah profil %s: %+v", pemainUji.Player.Username, p)
		}
	}

	terverifikasi := verifikasiVerified(t, h, match.ID, tokenServerVerifikasiUji)
	if terverifikasi.Status != "finished" || terverifikasi.VerificationStatus != "verified" || terverifikasi.WinnerID != nil {
		t.Fatalf("seri sesudah verified harus finished/verified tanpa pemenang: %+v", terverifikasi)
	}
	if len(terverifikasi.EloChanges) != 2 ||
		terverifikasi.EloChanges[fmt.Sprintf("%d", a.Player.ID)] != 0 ||
		terverifikasi.EloChanges[fmt.Sprintf("%d", b.Player.ID)] != 0 {
		t.Fatalf("elo_changes seri rating sama harus dua kunci nol: %+v", terverifikasi)
	}
	for _, pemainUji := range []authJSON{a, b} {
		if p := profilPemainUji(t, h, pemainUji); p.Draws != 1 || p.Wins != 0 || p.Losses != 0 || p.Rating != 1000 {
			t.Fatalf("profil %s sesudah seri verified harus draws 1 rating tetap: %+v", pemainUji.Player.Username, p)
		}
	}
}
