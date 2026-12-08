// Tes penyimpanan dan pembacaan replay_json hasil internal:
// POST /internal/matches/{id}/result dengan replay_json tersimpan
// lalu GET /internal/matches/{id}/replay mengembalikan string yang
// identik beserta replay_hash/replay_signature/config_version yang
// cocok; replay_json melebihi 1.000.000 karakter ditolak 400;
// replay_json kosong dan replay_hash yang tidak cocok dengan isi
// replay_json ditolak 400 (match tetap pending); GET replay tanpa
// token server ditolak 401; match yang selesai lewat jalur
// peserta (replay_json NULL) membalas 404.
package main

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
)

type internalReplayJSON struct {
	MatchID         int64   `json:"match_id"`
	WinnerID        *int64  `json:"winner_id"`
	ReplayHash      *string `json:"replay_hash"`
	ReplaySignature *string `json:"replay_signature"`
	ConfigVersion   int     `json:"config_version"`
	ReplayJSON      string  `json:"replay_json"`
}

func TestInternalReplayTersimpan(t *testing.T) {
	const tokenServer = "token-server-rahasia-uji"
	const configVersion = 3

	h := serverUjiTokenServer(tokenServer)
	a := registerPemain(t, h, "replay_a@contoh.id", "replay_a")
	b := registerPemain(t, h, "replay_b@contoh.id", "replay_b")
	match := buatMatchRankedMatchmaking(t, h, a, b)

	pathResult := fmt.Sprintf("/internal/matches/%d/result", match.ID)
	pathReplay := fmt.Sprintf("/internal/matches/%d/replay", match.ID)

	// replay_hash dihitung dari replay_json yang sama (SHA-256 hex)
	// agar hash pada hasil internal memang hash isinya.
	replayJSON := `{"config_version":3,"actions":[{"type":"shot","power":0.5},{"type":"shot","power":0.75}],"final_state":"selesai"}`
	replayHash := hashSHA256Hex(replayJSON)
	sigBenar := tandaTanganHasil(tokenServer, match.ID, b.Player.ID, replayHash, configVersion)

	// GET replay tanpa header token -> 401; token salah -> 401.
	for _, token := range []string{"", "token-salah"} {
		code, raw := doReqServerToken(t, h, http.MethodGet, pathReplay, nil, token)
		if code != http.StatusUnauthorized {
			t.Fatalf("GET replay token %q: status %d body %s, ingin 401", token, code, raw)
		}
	}

	// Server tanpa token env -> 503 disabled (pola cekTokenServer yang sama).
	hMati := serverUjiTokenServer("")
	code, raw := doReqServerToken(t, hMati, http.MethodGet, pathReplay, nil, "token-apa-pun")
	if code != http.StatusServiceUnavailable {
		t.Fatalf("GET replay tanpa token env: status %d body %s, ingin 503", code, raw)
	}

	// Match tak ada -> 404.
	code, raw = doReqServerToken(t, h, http.MethodGet, "/internal/matches/9999/replay", nil, tokenServer)
	if code != http.StatusNotFound {
		t.Fatalf("GET replay match tak ada: status %d body %s, ingin 404", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Pertandingan tidak ditemukan." {
		t.Fatalf("GET replay match tak ada: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// replay_json melebihi 1.000.000 karakter -> 400 pesan ukuran,
	// dan match TIDAK selesai oleh percobaan itu.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id":        b.Player.ID,
		"replay_hash":      replayHash,
		"config_version":   configVersion,
		"replay_signature": sigBenar,
		"replay_json":      strings.Repeat("x", 1_000_001),
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal replay_json terlalu panjang: status %d body %s, ingin 400", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "replay_json melebihi batas ukuran." {
		t.Fatalf("internal replay_json terlalu panjang: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// Match masih pending sesudah penolakan di atas: GET replay
	// membalas 404 replay belum tersimpan.
	code, raw = doReqServerToken(t, h, http.MethodGet, pathReplay, nil, tokenServer)
	if code != http.StatusNotFound {
		t.Fatalf("GET replay sebelum selesai: status %d body %s, ingin 404", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Replay belum tersimpan untuk pertandingan ini." {
		t.Fatalf("GET replay sebelum selesai: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// replay_json kosong -> 400 pesan wajib, sesudah HMAC yang valid
	// (sigBenar ditandatangani atas replayHash/configVersion yang sama).
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id":        b.Player.ID,
		"replay_hash":      replayHash,
		"config_version":   configVersion,
		"replay_signature": sigBenar,
		"replay_json":      "",
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal replay_json kosong: status %d body %s, ingin 400", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "replay_json wajib disertakan untuk hasil dedicated_server." {
		t.Fatalf("internal replay_json kosong: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// replay_json terisi tetapi SHA-256 isinya != replay_hash yang
	// ditandatangani -> 400 pesan tidak cocok; HMAC atas replayHash
	// tetap valid (sigBenar) agar penolakan benar-benar dari ikatan
	// hash-isi, dan match TIDAK selesai oleh percobaan itu.
	replayJSONLain := `{"config_version":3,"actions":[{"type":"shot","power":0.25}],"final_state":"selesai"}`
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id":        b.Player.ID,
		"replay_hash":      replayHash,
		"config_version":   configVersion,
		"replay_signature": sigBenar,
		"replay_json":      replayJSONLain,
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal replay_json hash beda: status %d body %s, ingin 400", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "replay_hash tidak cocok dengan isi replay_json." {
		t.Fatalf("internal replay_json hash beda: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// Match masih pending sesudah kedua penolakan di atas: GET replay
	// membalas 404 replay belum tersimpan.
	code, raw = doReqServerToken(t, h, http.MethodGet, pathReplay, nil, tokenServer)
	if code != http.StatusNotFound {
		t.Fatalf("GET replay sesudah hash beda: status %d body %s, ingin 404", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Replay belum tersimpan untuk pertandingan ini." {
		t.Fatalf("GET replay sesudah hash beda: pesan = %q body %s", errRes.Error.Message, raw)
	}

	// Hasil internal dengan replay_json -> 200 DIREKAM sebagai
	// pending_verification (fase pertama; Elo belum diterapkan),
	// dan replay_json TIDAK ikut pada respons match hasil itu
	// (json:"-").
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id":        b.Player.ID,
		"replay_hash":      replayHash,
		"config_version":   configVersion,
		"replay_signature": sigBenar,
		"replay_json":      replayJSON,
	}, tokenServer)
	if code != http.StatusOK {
		t.Fatalf("internal dengan replay_json: status %d body %s, ingin 200", code, raw)
	}
	if strings.Contains(string(raw), `"replay_json"`) {
		t.Fatalf("respons match hasil internal tidak boleh memuat replay_json: %s", raw)
	}
	hasil := decodeJSON[matchJSON](t, raw)
	if hasil.Status != "pending_verification" || hasil.VerificationStatus != "pending_verification" ||
		hasil.WinnerID == nil || *hasil.WinnerID != b.Player.ID || hasil.EloChanges != nil ||
		hasil.ReplayHash == nil || *hasil.ReplayHash != replayHash ||
		hasil.ReplaySignature == nil || *hasil.ReplaySignature != sigBenar {
		t.Fatalf("rekaman internal harus pending_verification tanpa Elo: %+v body %s", hasil, raw)
	}

	// Daftar match peserta juga tidak memuat replay_json.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match setelah internal replay: status %d body %s, ingin 200", code, raw)
	}
	if strings.Contains(string(raw), `"replay_json"`) {
		t.Fatalf("daftar match tidak boleh memuat replay_json: %s", raw)
	}

	// GET replay internal: string identik, hash/signature cocok, dan
	// config_version tersimpan terbaca persis (3).
	code, raw = doReqServerToken(t, h, http.MethodGet, pathReplay, nil, tokenServer)
	if code != http.StatusOK {
		t.Fatalf("GET replay internal: status %d body %s, ingin 200", code, raw)
	}
	replay := decodeJSON[internalReplayJSON](t, raw)
	if replay.MatchID != match.ID || replay.WinnerID == nil || *replay.WinnerID != b.Player.ID {
		t.Fatalf("GET replay: match/winner tidak sesuai: %+v body %s", replay, raw)
	}
	if replay.ReplayHash == nil || *replay.ReplayHash != replayHash ||
		replay.ReplaySignature == nil || *replay.ReplaySignature != sigBenar {
		t.Fatalf("GET replay: hash/signature tidak cocok: %+v body %s", replay, raw)
	}
	if replay.ConfigVersion != configVersion {
		t.Fatalf("GET replay: config_version = %d, ingin %d tersimpan", replay.ConfigVersion, configVersion)
	}
	if replay.ReplayJSON != replayJSON {
		t.Fatalf("GET replay: replay_json tidak identik:\ngot  %q\nwant %q", replay.ReplayJSON, replayJSON)
	}
	if hashSHA256Hex(replay.ReplayJSON) != replayHash {
		t.Fatalf("GET replay: sha256(replay_json) != replay_hash tersimpan")
	}

	// Fase kedua: verifikasi verified menerapkan Elo (A kalah
	// 1000->984, B menang 1000->1016) dan menandai finished/verified.
	// Replay tersimpan tetap terbaca identik sesudahnya.
	terverifikasi := verifikasiVerified(t, h, match.ID, tokenServer)
	keyA := fmt.Sprintf("%d", a.Player.ID)
	keyB := fmt.Sprintf("%d", b.Player.ID)
	if terverifikasi.Status != "finished" || terverifikasi.VerificationStatus != "verified" ||
		terverifikasi.EloChanges[keyA] != -16 || terverifikasi.EloChanges[keyB] != 16 {
		t.Fatalf("hasil sesudah verifikasi replay tidak sesuai: %+v", terverifikasi)
	}
	code, raw = doReqServerToken(t, h, http.MethodGet, pathReplay, nil, tokenServer)
	if code != http.StatusOK {
		t.Fatalf("GET replay sesudah verifikasi: status %d body %s, ingin 200", code, raw)
	}
	if replaySesudah := decodeJSON[internalReplayJSON](t, raw); replaySesudah.ReplayJSON != replayJSON ||
		replaySesudah.WinnerID == nil || *replaySesudah.WinnerID != b.Player.ID {
		t.Fatalf("GET replay sesudah verifikasi berubah: %+v body %s", replaySesudah, raw)
	}

	// Match kedua yang selesai lewat jalur peserta (kedua peserta
	// melaporkan hasil yang sama): replay_json NULL -> GET replay
	// internal 404 dengan pesan replay belum tersimpan.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": b.Player.ID, "mode": "casual",
	}, a.Token)
	if code != http.StatusCreated {
		t.Fatalf("buat match casual peserta: status %d body %s, ingin 201", code, raw)
	}
	casual := decodeJSON[matchJSON](t, raw)
	for _, token := range []string{a.Token, b.Token} {
		code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", casual.ID), map[string]any{
			"winner_id": b.Player.ID,
		}, token)
		if code != http.StatusOK {
			t.Fatalf("result peserta casual: status %d body %s, ingin 200", code, raw)
		}
	}
	if selesai := decodeJSON[matchJSON](t, raw); selesai.Status != "finished" ||
		selesai.VerificationStatus != "participant_confirmed" {
		t.Fatalf("match casual peserta harus finished/participant_confirmed: %+v body %s", selesai, raw)
	}
	code, raw = doReqServerToken(t, h, http.MethodGet, fmt.Sprintf("/internal/matches/%d/replay", casual.ID), nil, tokenServer)
	if code != http.StatusNotFound {
		t.Fatalf("GET replay match peserta: status %d body %s, ingin 404", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Replay belum tersimpan untuk pertandingan ini." {
		t.Fatalf("GET replay match peserta: pesan = %q body %s", errRes.Error.Message, raw)
	}
}
