// Tes assignment match (pengikatan sesi Godot) dan tanda tangan
// hasil internal: POST/GET assignment peserta (token milik pemanggil
// saja, idempoten, non-peserta 403), GET assignment internal (hash
// SHA-256 token), dan verifikasi HMAC-SHA256 pada hasil internal
// (benar tersimpan, salah/format/winner lain ditolak).
package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"
)

type assignmentPesertaJSON struct {
	MatchID   int64  `json:"match_id"`
	Player1ID int64  `json:"player1_id"`
	Player2ID int64  `json:"player2_id"`
	Mode      string `json:"mode"`
	JoinToken string `json:"join_token"`
	ExpiresAt string `json:"expires_at"`
}

type assignmentInternalJSON struct {
	MatchID          int64  `json:"match_id"`
	Player1ID        int64  `json:"player1_id"`
	Player2ID        int64  `json:"player2_id"`
	Mode             string `json:"mode"`
	TokenHashPlayer1 string `json:"token_hash_player1"`
	TokenHashPlayer2 string `json:"token_hash_player2"`
	ExpiresAt        string `json:"expires_at"`
}

// tandaTanganHasil menghitung replay_signature yang benar untuk satu
// hasil internal: HMAC-SHA256 dengan kunci byte token server atas
// pesan "<matchID>|<winnerID>|<replayHash>|<configVersion>", dihex
// lowercase — persis kontrak yang diverifikasi handler.
func tandaTanganHasil(tokenServer string, matchID, winnerID int64, replayHash string, configVersion int) string {
	mac := hmac.New(sha256.New, []byte(tokenServer))
	mac.Write([]byte(fmt.Sprintf("%d|%d|%s|%d", matchID, winnerID, replayHash, configVersion)))
	return hex.EncodeToString(mac.Sum(nil))
}

// hashSHA256Hex menghitung SHA-256 hex lowercase satu string (dipakai
// membandingkan token_hash_* internal dengan token mentah peserta).
func hashSHA256Hex(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

// joinTokenValid64 memeriksa token join: tepat 64 karakter hex
// lowercase yang ter-decode menjadi 32 byte.
func joinTokenValid64(t *testing.T, token string) {
	t.Helper()
	if len(token) != 64 {
		t.Fatalf("join_token harus 64 karakter, dapat %d (%q)", len(token), token)
	}
	raw, err := hex.DecodeString(token)
	if err != nil || len(raw) != 32 {
		t.Fatalf("join_token harus hex 32 byte: %q err=%v", token, err)
	}
	if token != strings.ToLower(token) {
		t.Fatalf("join_token harus lowercase: %q", token)
	}
}

func TestAssignmentDanTandaTanganInternal(t *testing.T) {
	const tokenServer = "token-server-rahasia-uji"
	h := serverUjiTokenServer(tokenServer)
	a := registerPemain(t, h, "assign_a@contoh.id", "assign_a")
	b := registerPemain(t, h, "assign_b@contoh.id", "assign_b")
	c := registerPemain(t, h, "assign_c@contoh.id", "assign_c")
	match := buatMatchRankedMatchmaking(t, h, a, b)

	pathPeserta := fmt.Sprintf("/api/v1/matches/%d/assignment", match.ID)
	pathInternalAssignment := fmt.Sprintf("/internal/matches/%d/assignment", match.ID)

	// GET sebelum POST: peserta 404 (assignment belum dibuat);
	// internal 404 dengan token server yang benar.
	code, raw := doReq(t, h, http.MethodGet, pathPeserta, nil, a.Token)
	if code != http.StatusNotFound {
		t.Fatalf("GET assignment sebelum dibuat: status %d body %s, ingin 404", code, raw)
	}
	code, raw = doReqServerToken(t, h, http.MethodGet, pathInternalAssignment, nil, tokenServer)
	if code != http.StatusNotFound {
		t.Fatalf("GET assignment internal sebelum dibuat: status %d body %s, ingin 404", code, raw)
	}

	// Internal assignment tanpa token env -> 503 (pola cekTokenServer).
	hMati := serverUjiTokenServer("")
	code, raw = doReqServerToken(t, hMati, http.MethodGet, pathInternalAssignment, nil, "token-apa-pun")
	if code != http.StatusServiceUnavailable {
		t.Fatalf("GET assignment internal tanpa token env: status %d body %s, ingin 503", code, raw)
	}

	// Non-peserta POST maupun GET assignment -> 403.
	code, raw = doReq(t, h, http.MethodPost, pathPeserta, nil, c.Token)
	if code != http.StatusForbidden {
		t.Fatalf("POST assignment non-peserta: status %d body %s, ingin 403", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, pathPeserta, nil, c.Token)
	if code != http.StatusForbidden {
		t.Fatalf("GET assignment non-peserta: status %d body %s, ingin 403", code, raw)
	}

	// POST oleh A -> 200 dengan token A saja (64-hex, expires RFC3339).
	code, rawA := doReq(t, h, http.MethodPost, pathPeserta, nil, a.Token)
	if code != http.StatusOK {
		t.Fatalf("POST assignment A: status %d body %s, ingin 200", code, rawA)
	}
	assignA := decodeJSON[assignmentPesertaJSON](t, rawA)
	joinTokenValid64(t, assignA.JoinToken)
	if assignA.MatchID != match.ID || assignA.Player1ID != a.Player.ID ||
		assignA.Player2ID != b.Player.ID || assignA.Mode != "ranked" {
		t.Fatalf("assignment A tidak sesuai: %+v body %s", assignA, rawA)
	}
	if kadaluarsa, err := time.Parse(time.RFC3339, assignA.ExpiresAt); err != nil || !kadaluarsa.After(time.Now()) {
		t.Fatalf("expires_at A tidak valid RFC3339 masa depan: %q err=%v", assignA.ExpiresAt, err)
	}

	// GET oleh B -> token B yang berbeda; balasan A tidak memuat token B.
	code, rawB := doReq(t, h, http.MethodGet, pathPeserta, nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("GET assignment B: status %d body %s, ingin 200", code, rawB)
	}
	assignB := decodeJSON[assignmentPesertaJSON](t, rawB)
	joinTokenValid64(t, assignB.JoinToken)
	if assignB.JoinToken == assignA.JoinToken {
		t.Fatalf("token kedua pemain harus berbeda, keduanya %q", assignB.JoinToken)
	}
	if strings.Contains(string(rawA), assignB.JoinToken) {
		t.Fatalf("balasan peserta tidak boleh memuat token lawan: %s", rawA)
	}
	if strings.Contains(string(rawB), assignA.JoinToken) {
		t.Fatalf("balasan peserta tidak boleh memuat token lawan: %s", rawB)
	}

	// GET A dan POST ulang A/B bersifat idempoten: token yang sama.
	code, raw = doReq(t, h, http.MethodGet, pathPeserta, nil, a.Token)
	if code != http.StatusOK || decodeJSON[assignmentPesertaJSON](t, raw).JoinToken != assignA.JoinToken {
		t.Fatalf("GET ulang A harus token sama: status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, pathPeserta, nil, a.Token)
	if code != http.StatusOK || decodeJSON[assignmentPesertaJSON](t, raw).JoinToken != assignA.JoinToken {
		t.Fatalf("POST kedua A harus token sama (idempoten): status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, pathPeserta, nil, b.Token)
	if code != http.StatusOK || decodeJSON[assignmentPesertaJSON](t, raw).JoinToken != assignB.JoinToken {
		t.Fatalf("POST kedua B harus token sama (idempoten): status %d body %s", code, raw)
	}

	// Internal GET assignment: hash cocok SHA-256(token), tanpa token
	// mentah; token header salah -> 401.
	code, raw = doReqServerToken(t, h, http.MethodGet, pathInternalAssignment, nil, "token-salah")
	if code != http.StatusUnauthorized {
		t.Fatalf("GET assignment internal token salah: status %d body %s, ingin 401", code, raw)
	}
	code, rawInternal := doReqServerToken(t, h, http.MethodGet, pathInternalAssignment, nil, tokenServer)
	if code != http.StatusOK {
		t.Fatalf("GET assignment internal: status %d body %s, ingin 200", code, rawInternal)
	}
	internal := decodeJSON[assignmentInternalJSON](t, rawInternal)
	if internal.MatchID != match.ID || internal.Player1ID != a.Player.ID ||
		internal.Player2ID != b.Player.ID || internal.Mode != "ranked" {
		t.Fatalf("assignment internal tidak sesuai: %+v", internal)
	}
	if internal.TokenHashPlayer1 != hashSHA256Hex(assignA.JoinToken) ||
		internal.TokenHashPlayer2 != hashSHA256Hex(assignB.JoinToken) {
		t.Fatalf("token_hash internal tidak cocok sha256(token): %+v", internal)
	}
	if strings.Contains(string(rawInternal), assignA.JoinToken) ||
		strings.Contains(string(rawInternal), assignB.JoinToken) {
		t.Fatalf("balasan internal tidak boleh memuat token mentah: %s", rawInternal)
	}
	if _, err := time.Parse(time.RFC3339, internal.ExpiresAt); err != nil {
		t.Fatalf("expires_at internal bukan RFC3339: %q err=%v", internal.ExpiresAt, err)
	}

	// --- Tanda tangan hasil internal ---
	// replay_hash adalah SHA-256 dari replay_json contoh, agar jalur
	// sukses lolos pemeriksaan ikatan hash-isi sesudah HMAC.
	replayJSON := `{"config_version":2,"actions":[{"type":"shot","power":0.5}],"final_state":"selesai"}`
	replayHash := hashSHA256Hex(replayJSON)
	configVersion := 2
	pathResult := fmt.Sprintf("/internal/matches/%d/result", match.ID)
	sigBenarB := tandaTanganHasil(tokenServer, match.ID, b.Player.ID, replayHash, configVersion)

	// Signature format salah (non-hex 64) -> 400.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"config_version": configVersion, "replay_signature": strings.Repeat("g", 64),
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal signature format salah: status %d body %s, ingin 400", code, raw)
	}

	// config_version hilang -> 400; config_version 0 -> 400.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"replay_signature": sigBenarB,
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal tanpa config_version: status %d body %s, ingin 400", code, raw)
	}
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"config_version":   0,
		"replay_signature": tandaTanganHasil(tokenServer, match.ID, b.Player.ID, replayHash, 0),
	}, tokenServer)
	if code != http.StatusBadRequest {
		t.Fatalf("internal config_version 0: status %d body %s, ingin 400", code, raw)
	}

	// Signature format valid tetapi salah nilai -> 401 generik persis.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"config_version": configVersion, "replay_signature": strings.Repeat("b", 64),
	}, tokenServer)
	if code != http.StatusUnauthorized {
		t.Fatalf("internal signature salah: status %d body %s, ingin 401", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Tanda tangan hasil tidak valid." {
		t.Fatalf("pesan signature salah = %q, ingin generik persis", errRes.Error.Message)
	}

	// Signature untuk winner lain (A) dikirim dengan winner B -> 401.
	sigUntukA := tandaTanganHasil(tokenServer, match.ID, a.Player.ID, replayHash, configVersion)
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"config_version": configVersion, "replay_signature": sigUntukA,
	}, tokenServer)
	if code != http.StatusUnauthorized {
		t.Fatalf("internal signature winner lain: status %d body %s, ingin 401", code, raw)
	}

	// Semua kegagalan di atas tidak menyelesaikan match.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match setelah kegagalan signature: status %d body %s, ingin 200", code, raw)
	}
	if lm := decodeJSON[matchesJSON](t, raw); len(lm.Matches) != 1 || lm.Matches[0].Status != "pending" {
		t.Fatalf("match harus tetap pending setelah signature gagal: %+v", lm.Matches)
	}

	// Signature benar -> 200 DIREKAM pending_verification (fase
	// pertama dua fase; Elo belum diterapkan), signature tersimpan
	// dan terbaca.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathResult, map[string]any{
		"winner_id": b.Player.ID, "replay_hash": replayHash,
		"config_version": configVersion, "replay_signature": sigBenarB,
		"replay_json": replayJSON,
	}, tokenServer)
	if code != http.StatusOK {
		t.Fatalf("internal signature benar: status %d body %s, ingin 200", code, raw)
	}
	hasil := decodeJSON[matchJSON](t, raw)
	if hasil.Status != "pending_verification" || hasil.VerificationStatus != "pending_verification" ||
		hasil.WinnerID == nil || *hasil.WinnerID != b.Player.ID || hasil.EloChanges != nil ||
		hasil.ResultSource != "dedicated_server" ||
		hasil.ReplayHash == nil || *hasil.ReplayHash != replayHash ||
		hasil.ReplaySignature == nil || *hasil.ReplaySignature != sigBenarB {
		t.Fatalf("rekaman internal bertanda tangan harus pending_verification: %+v body %s", hasil, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match setelah internal: status %d body %s, ingin 200", code, raw)
	}
	if lm := decodeJSON[matchesJSON](t, raw); len(lm.Matches) != 1 ||
		lm.Matches[0].ReplaySignature == nil || *lm.Matches[0].ReplaySignature != sigBenarB {
		t.Fatalf("signature tidak terbaca dari daftar match: %+v", lm.Matches)
	}

	// Fase kedua verifikasi verified menyelesaikan match
	// (finished/verified); sesudah itu POST assignment -> 409
	// (store ErrMatchFinished).
	terverifikasi := verifikasiVerified(t, h, match.ID, tokenServer)
	if terverifikasi.Status != "finished" || terverifikasi.VerificationStatus != "verified" {
		t.Fatalf("match sesudah verifikasi harus finished/verified: %+v", terverifikasi)
	}
	code, raw = doReq(t, h, http.MethodPost, pathPeserta, nil, a.Token)
	if code != http.StatusConflict {
		t.Fatalf("POST assignment setelah finished: status %d body %s, ingin 409", code, raw)
	}
}
