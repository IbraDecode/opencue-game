// Tes domain friends dan endpoint internal hasil server
// (httptest dengan MemoryStore): alur request -> list incoming ->
// accept oleh addressee -> list friends tanpa email -> delete,
// penolakan self/duplikat/decline yang memblokir, serta token
// X-Server-Token (nonaktif 503, salah 401, benar merekam hasil lalu
// verifikasi dua fase).
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"opencue/backend/internal/store"
)

type friendshipJSON struct {
	ID          int64  `json:"id"`
	RequesterID int64  `json:"requester_id"`
	AddresseeID int64  `json:"addressee_id"`
	Status      string `json:"status"`
}

type friendRequestsJSON struct {
	Requests []friendshipJSON `json:"requests"`
}

type friendsJSON struct {
	Friends []playerJSON `json:"friends"`
}

// doReqServerToken menjalankan satu request internal server (header
// X-Server-Token, tanpa Bearer pemain).
func doReqServerToken(t *testing.T, h http.Handler, method, path string, body any, serverToken string) (int, []byte) {
	t.Helper()
	var reader *bytes.Reader
	switch b := body.(type) {
	case nil:
		reader = bytes.NewReader(nil)
	case string:
		reader = bytes.NewReader([]byte(b))
	default:
		raw, err := json.Marshal(b)
		if err != nil {
			t.Fatalf("marshal body: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	if serverToken != "" {
		req.Header.Set("X-Server-Token", serverToken)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code, rec.Body.Bytes()
}

// serverUjiTokenServer membuat server uji dengan token server internal
// yang diberikan secara eksplisit (termasuk kosong = endpoint nonaktif).
func serverUjiTokenServer(serverToken string) http.Handler {
	return buildHandlerWithServerToken(store.NewMemoryStore(), "secret-tes-handler", serverToken)
}

// buatMatchRankedMatchmaking membuat satu match ranked pending lewat
// antrean matchmaking dua pemain dan mengembalikan match-nya dari
// daftar match pemain kedua.
func buatMatchRankedMatchmaking(t *testing.T, h http.Handler, a, b authJSON) matchJSON {
	t.Helper()
	for _, token := range []string{a.Token, b.Token} {
		code, raw := doReq(t, h, http.MethodPost, "/api/v1/matchmaking/queue", map[string]any{"mode": "ranked"}, token)
		if code != http.StatusOK {
			t.Fatalf("queue ranked: status %d body %s, ingin 200", code, raw)
		}
	}
	code, raw := doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match matchmaking: status %d body %s, ingin 200", code, raw)
	}
	lm := decodeJSON[matchesJSON](t, raw)
	if len(lm.Matches) != 1 {
		t.Fatalf("matchmaking harus membuat tepat satu match: %+v", lm.Matches)
	}
	return lm.Matches[0]
}

// panggilVerifyInternal menjalankan POST
// /internal/matches/{id}/verify dengan token server yang diberikan
// (body apa adanya agar kasus validasi 400 dapat diuji).
func panggilVerifyInternal(t *testing.T, h http.Handler, matchID int64, body any, serverToken string) (int, []byte) {
	t.Helper()
	return doReqServerToken(t, h, http.MethodPost, fmt.Sprintf("/internal/matches/%d/verify", matchID), body, serverToken)
}

// verifikasiVerified memanggil verify dengan verdict verified dan
// instance contoh, menuntut 200, lalu mengembalikan match hasilnya.
func verifikasiVerified(t *testing.T, h http.Handler, matchID int64, serverToken string) matchJSON {
	t.Helper()
	code, raw := panggilVerifyInternal(t, h, matchID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, serverToken)
	if code != http.StatusOK {
		t.Fatalf("verify verified match %d: status %d body %s, ingin 200", matchID, code, raw)
	}
	return decodeJSON[matchJSON](t, raw)
}

func TestFriendsFlow(t *testing.T) {
	h := serverUji()
	a := registerPemain(t, h, "teman_a@contoh.id", "teman_a")
	b := registerPemain(t, h, "teman_b@contoh.id", "teman_b")

	// Tanpa token -> 401 (middleware RequireAuth).
	code, _ := doReq(t, h, http.MethodGet, "/api/v1/friends", nil, "")
	if code != http.StatusUnauthorized {
		t.Fatalf("GET friends tanpa token: status %d, ingin 401", code)
	}

	// Request ke diri sendiri -> 400; addressee tak ada -> 404.
	code, raw := doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": a.Player.ID,
	}, a.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("request ke diri sendiri: status %d body %s, ingin 400", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": 9999,
	}, a.Token)
	if code != http.StatusNotFound {
		t.Fatalf("request ke addressee tak ada: status %d body %s, ingin 404", code, raw)
	}

	// A mengirim request ke B -> 201 pending.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusCreated {
		t.Fatalf("buat request pertemanan: status %d body %s, ingin 201", code, raw)
	}
	req1 := decodeJSON[friendshipJSON](t, raw)
	if req1.ID == 0 || req1.RequesterID != a.Player.ID || req1.AddresseeID != b.Player.ID || req1.Status != "pending" {
		t.Fatalf("request baru tidak sesuai: %+v body %s", req1, raw)
	}

	// Duplikat arah sama maupun arah berlawanan -> 409 (pair_key unik).
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusConflict {
		t.Fatalf("request duplikat: status %d body %s, ingin 409", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": a.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("request duplikat arah berlawanan: status %d body %s, ingin 409", code, raw)
	}

	// Daftar incoming: B melihat satu pending; A melihat nol.
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends/requests", nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("list incoming B: status %d body %s, ingin 200", code, raw)
	}
	incomingB := decodeJSON[friendRequestsJSON](t, raw)
	if len(incomingB.Requests) != 1 || incomingB.Requests[0].ID != req1.ID ||
		incomingB.Requests[0].RequesterID != a.Player.ID || incomingB.Requests[0].Status != "pending" {
		t.Fatalf("incoming B salah: %+v", incomingB.Requests)
	}
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends/requests", nil, a.Token)
	if code != http.StatusOK {
		t.Fatalf("list incoming A: status %d body %s, ingin 200", code, raw)
	}
	if incomingA := decodeJSON[friendRequestsJSON](t, raw); len(incomingA.Requests) != 0 {
		t.Fatalf("incoming A harus kosong: %+v", incomingA.Requests)
	}

	// Accept oleh requester (bukan addressee) -> 403.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/accept", req1.ID), nil, a.Token)
	if code != http.StatusForbidden {
		t.Fatalf("accept oleh requester: status %d body %s, ingin 403", code, raw)
	}

	// Accept oleh addressee B -> 200 accepted; accept ulang -> 409.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/accept", req1.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("accept oleh addressee: status %d body %s, ingin 200", code, raw)
	}
	if acc := decodeJSON[friendshipJSON](t, raw); acc.Status != "accepted" || acc.ID != req1.ID {
		t.Fatalf("hasil accept salah: %+v body %s", acc, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/accept", req1.ID), nil, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("accept ulang: status %d body %s, ingin 409", code, raw)
	}

	// Daftar friends A berisi B sebagai profil publik TANPA email.
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends", nil, a.Token)
	if code != http.StatusOK {
		t.Fatalf("list friends A: status %d body %s, ingin 200", code, raw)
	}
	if strings.Contains(string(raw), `"email"`) || strings.Contains(string(raw), "teman_b@contoh.id") {
		t.Fatalf("daftar friends tidak boleh memuat email: %s", raw)
	}
	temanA := decodeJSON[friendsJSON](t, raw)
	if len(temanA.Friends) != 1 || temanA.Friends[0].ID != b.Player.ID || temanA.Friends[0].Username != "teman_b" {
		t.Fatalf("daftar friends A salah: %+v body %s", temanA.Friends, raw)
	}
	// Dari sisi B juga tertulis satu teman: A.
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends", nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("list friends B: status %d body %s, ingin 200", code, raw)
	}
	if temanB := decodeJSON[friendsJSON](t, raw); len(temanB.Friends) != 1 || temanB.Friends[0].ID != a.Player.ID {
		t.Fatalf("daftar friends B salah: %+v", temanB.Friends)
	}

	// Hapus teman accepted -> 200 {"status":"removed"}; daftar kosong;
	// hapus ulang -> 404.
	code, raw = doReq(t, h, http.MethodDelete, fmt.Sprintf("/api/v1/friends/%d", b.Player.ID), nil, a.Token)
	if code != http.StatusOK || !strings.Contains(string(raw), `"removed"`) {
		t.Fatalf("hapus teman: status %d body %s, ingin 200 removed", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends", nil, a.Token)
	if code != http.StatusOK {
		t.Fatalf("list friends A setelah hapus: status %d body %s, ingin 200", code, raw)
	}
	if setelah := decodeJSON[friendsJSON](t, raw); len(setelah.Friends) != 0 {
		t.Fatalf("daftar friends A setelah hapus harus kosong: %+v", setelah.Friends)
	}
	code, _ = doReq(t, h, http.MethodDelete, fmt.Sprintf("/api/v1/friends/%d", b.Player.ID), nil, a.Token)
	if code != http.StatusNotFound {
		t.Fatalf("hapus teman ulang: status %d, ingin 404", code)
	}
}

func TestFriendsDeclineMemblokirRequestUlang(t *testing.T) {
	h := serverUji()
	a := registerPemain(t, h, "tolak_a@contoh.id", "tolak_a")
	b := registerPemain(t, h, "tolak_b@contoh.id", "tolak_b")

	code, raw := doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusCreated {
		t.Fatalf("buat request: status %d body %s, ingin 201", code, raw)
	}
	req1 := decodeJSON[friendshipJSON](t, raw)

	// Decline oleh requester (bukan addressee) -> 403.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/decline", req1.ID), nil, a.Token)
	if code != http.StatusForbidden {
		t.Fatalf("decline oleh requester: status %d body %s, ingin 403", code, raw)
	}

	// Decline oleh addressee B -> 200 declined; baris dipertahankan.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/decline", req1.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("decline oleh addressee: status %d body %s, ingin 200", code, raw)
	}
	if dec := decodeJSON[friendshipJSON](t, raw); dec.Status != "declined" || dec.ID != req1.ID {
		t.Fatalf("hasil decline salah: %+v body %s", dec, raw)
	}

	// Keputusan terdokumentasi: declined tetap memblokir request baru
	// pasangan yang sama (dua arah) dengan 409.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusConflict {
		t.Fatalf("request ulang setelah decline: status %d body %s, ingin 409", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/friends/requests", map[string]any{
		"addressee_id": a.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("request ulang berlawanan setelah decline: status %d body %s, ingin 409", code, raw)
	}

	// Declined bukan lagi incoming pending, bukan teman, dan tidak
	// dapat ditanggapi ulang (409).
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends/requests", nil, b.Token)
	if incoming := decodeJSON[friendRequestsJSON](t, raw); code != http.StatusOK || len(incoming.Requests) != 0 {
		t.Fatalf("incoming B setelah decline harus kosong: status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/friends", nil, a.Token)
	if teman := decodeJSON[friendsJSON](t, raw); code != http.StatusOK || len(teman.Friends) != 0 {
		t.Fatalf("daftar friends A setelah decline harus kosong: status %d body %s", code, raw)
	}
	code, _ = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/friends/requests/%d/decline", req1.ID), nil, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("decline ulang: status %d, ingin 409", code)
	}
	// Relasi declined tidak dapat dihapus sebagai teman accepted -> 404.
	code, _ = doReq(t, h, http.MethodDelete, fmt.Sprintf("/api/v1/friends/%d", b.Player.ID), nil, a.Token)
	if code != http.StatusNotFound {
		t.Fatalf("hapus teman declined: status %d, ingin 404", code)
	}
}

func TestInternalResultServer(t *testing.T) {
	// Hash valid untuk jalur sukses: SHA-256 hex lowercase 64 karakter
	// dari replay_json contoh (hash harus sama dengan isi replay).
	replayJSON := `{"config_version":2,"actions":[{"type":"shot","power":0.5}],"final_state":"selesai"}`
	hashValid := hashSHA256Hex(replayJSON)

	// Server terpisah dengan token server KOSONG secara eksplisit:
	// endpoint internal harus nonaktif 503 disabled.
	hMati := serverUjiTokenServer("")
	aMati := registerPemain(t, hMati, "mati_a@contoh.id", "mati_a")
	bMati := registerPemain(t, hMati, "mati_b@contoh.id", "mati_b")
	matchMati := buatMatchRankedMatchmaking(t, hMati, aMati, bMati)
	code, raw := doReqServerToken(t, hMati, http.MethodPost,
		fmt.Sprintf("/internal/matches/%d/result", matchMati.ID),
		map[string]any{"winner_id": bMati.Player.ID, "replay_hash": hashValid}, "token-apa-pun")
	if code != http.StatusServiceUnavailable {
		t.Fatalf("endpoint internal tanpa token env: status %d body %s, ingin 503", code, raw)
	}
	errRes := decodeJSON[errorJSON](t, raw)
	if errRes.Error.Code != "disabled" || errRes.Error.Message != "Endpoint internal server tidak aktif." {
		t.Fatalf("bentuk error disabled salah: %+v body %s", errRes.Error, raw)
	}

	// Server dengan token terisi eksplisit.
	h := serverUjiTokenServer("token-server-rahasia-uji")
	a := registerPemain(t, h, "srv_a@contoh.id", "srv_a")
	b := registerPemain(t, h, "srv_b@contoh.id", "srv_b")
	c := registerPemain(t, h, "srv_c@contoh.id", "srv_c")
	match := buatMatchRankedMatchmaking(t, h, a, b)

	// Jalur peserta biasa: match pending dari matchmaking berumber
	// "participants" dan replay_hash null.
	if match.ResultSource != "participants" || match.ReplayHash != nil || match.ReplaySignature != nil || match.Status != "pending" ||
		match.VerificationStatus != "unverified" {
		t.Fatalf("match matchmaking harus participants/null/pending/unverified: %+v", match)
	}

	pathInternal := fmt.Sprintf("/internal/matches/%d/result", match.ID)

	// Tanpa header token -> 401; token salah -> 401.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{"winner_id": b.Player.ID, "replay_hash": hashValid}, "")
	if code != http.StatusUnauthorized {
		t.Fatalf("internal tanpa token: status %d body %s, ingin 401", code, raw)
	}
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{"winner_id": b.Player.ID, "replay_hash": hashValid}, "token-salah")
	if code != http.StatusUnauthorized {
		t.Fatalf("internal token salah: status %d body %s, ingin 401", code, raw)
	}

	// Winner bukan peserta -> 400 (signature valid untuk winner itu
	// agar validasi HMAC lolos dan penolakan terjadi di store);
	// replay_hash >128 -> 400.
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{
			"winner_id": c.Player.ID, "replay_hash": hashValid,
			"config_version":   2,
			"replay_signature": tandaTanganHasil("token-server-rahasia-uji", match.ID, c.Player.ID, hashValid, 2),
			"replay_json":      replayJSON,
		}, "token-server-rahasia-uji")
	if code != http.StatusBadRequest {
		t.Fatalf("internal winner bukan peserta: status %d body %s, ingin 400", code, raw)
	}
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{"winner_id": b.Player.ID, "replay_hash": strings.Repeat("x", 129)}, "token-server-rahasia-uji")
	if code != http.StatusBadRequest {
		t.Fatalf("internal replay_hash terlalu panjang: status %d body %s, ingin 400", code, raw)
	}

	// Format replay_hash wajib persis SHA-256 hex lowercase 64 karakter
	// ([0-9a-f]{64}); semua kasus di bawah memakai token yang benar agar
	// yang diuji formatnya: kosong, 63 karakter, uppercase 64, non-hex 64.
	kasusHashInvalid := []struct {
		nama string
		hash string
	}{
		{"kosong", ""},
		{"63 karakter", strings.Repeat("a", 63)},
		{"uppercase 64 karakter", strings.Repeat("A", 64)},
		{"non-hex 64 karakter", strings.Repeat("g", 64)},
	}
	for _, kasus := range kasusHashInvalid {
		code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
			map[string]any{"winner_id": b.Player.ID, "replay_hash": kasus.hash}, "token-server-rahasia-uji")
		if code != http.StatusBadRequest {
			t.Fatalf("internal replay_hash %s: status %d body %s, ingin 400", kasus.nama, code, raw)
		}
		if !strings.Contains(string(raw), "replay_hash harus berupa hash SHA-256 hex 64 karakter.") {
			t.Fatalf("internal replay_hash %s: pesan salah body %s", kasus.nama, raw)
		}
	}

	// Token header dan tanda tangan benar: hasil DIREKAM sebagai
	// pending_verification (fase pertama dua fase, tanpa konfirmasi
	// peserta), result_source dedicated_server,
	// replay_hash/replay_signature tersimpan, dan Elo BELUM
	// diterapkan (elo_changes null, rating kedua pemain tetap 1000).
	sigBenar := tandaTanganHasil("token-server-rahasia-uji", match.ID, b.Player.ID, hashValid, 2)
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{
			"winner_id": b.Player.ID, "replay_hash": hashValid,
			"config_version": 2, "replay_signature": sigBenar,
			"replay_json": replayJSON,
		}, "token-server-rahasia-uji")
	if code != http.StatusOK {
		t.Fatalf("internal token benar: status %d body %s, ingin 200", code, raw)
	}
	hasil := decodeJSON[matchJSON](t, raw)
	if hasil.Status != "pending_verification" || hasil.VerificationStatus != "pending_verification" ||
		hasil.WinnerID == nil || *hasil.WinnerID != b.Player.ID ||
		hasil.ResultSource != "dedicated_server" || hasil.ReplayHash == nil || *hasil.ReplayHash != hashValid ||
		hasil.ReplaySignature == nil || *hasil.ReplaySignature != sigBenar || hasil.EloChanges != nil {
		t.Fatalf("rekaman internal harus pending_verification tanpa Elo: %+v body %s", hasil, raw)
	}
	for _, pemainUji := range []authJSON{a, b} {
		code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", pemainUji.Player.ID), nil, pemainUji.Token)
		if code != http.StatusOK {
			t.Fatalf("profil sebelum verifikasi: status %d body %s, ingin 200", code, raw)
		}
		if p := decodeJSON[playerJSON](t, raw); p.Rating != 1000 || p.Wins != 0 || p.Losses != 0 || p.Draws != 0 {
			t.Fatalf("rating/statistik tidak boleh berubah sebelum verifikasi: %+v body %s", p, raw)
		}
	}

	// Replay internal kedua saat masih pending_verification -> 409
	// (signature valid untuk winner a agar penolakan benar-benar
	// dari store, bukan HMAC).
	code, raw = doReqServerToken(t, h, http.MethodPost, pathInternal,
		map[string]any{
			"winner_id": a.Player.ID, "replay_hash": hashValid,
			"config_version":   2,
			"replay_signature": tandaTanganHasil("token-server-rahasia-uji", match.ID, a.Player.ID, hashValid, 2),
			"replay_json":      replayJSON,
		}, "token-server-rahasia-uji")
	if code != http.StatusConflict {
		t.Fatalf("internal replay kedua: status %d body %s, ingin 409", code, raw)
	}

	// Laporan peserta saat pending_verification -> 409
	// ErrVerificationPending, tidak dapat menimpa hasil server.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusConflict {
		t.Fatalf("result peserta saat pending_verification: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Hasil server menunggu verifikasi replay." {
		t.Fatalf("pesan result peserta pending_verification = %q body %s", errRes.Error.Message, raw)
	}

	// Verifikasi verified (fase kedua): finished + verified dan Elo
	// ranked K=32 kini diterapkan (+16/-16).
	terverifikasi := verifikasiVerified(t, h, match.ID, "token-server-rahasia-uji")
	keyA := fmt.Sprintf("%d", a.Player.ID)
	keyB := fmt.Sprintf("%d", b.Player.ID)
	if terverifikasi.Status != "finished" || terverifikasi.VerificationStatus != "verified" ||
		terverifikasi.WinnerID == nil || *terverifikasi.WinnerID != b.Player.ID ||
		terverifikasi.EloChanges[keyA] != -16 || terverifikasi.EloChanges[keyB] != 16 {
		t.Fatalf("hasil sesudah verifikasi tidak sesuai: %+v", terverifikasi)
	}

	// Verifikasi kedua -> 409 bukan pending_verification lagi.
	code, raw = panggilVerifyInternal(t, h, match.ID, map[string]any{
		"verdict": "verified", "verifier_instance_id": "verifikator-uji-1",
	}, "token-server-rahasia-uji")
	if code != http.StatusConflict {
		t.Fatalf("verify kedua: status %d body %s, ingin 409", code, raw)
	}
	if errRes := decodeJSON[errorJSON](t, raw); errRes.Error.Message != "Pertandingan tidak sedang menunggu verifikasi." {
		t.Fatalf("pesan verify kedua = %q body %s", errRes.Error.Message, raw)
	}

	// Sumber dan hash terbaca dari daftar match peserta.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match setelah internal: status %d body %s, ingin 200", code, raw)
	}
	lm := decodeJSON[matchesJSON](t, raw)
	if len(lm.Matches) != 1 || lm.Matches[0].ResultSource != "dedicated_server" ||
		lm.Matches[0].ReplayHash == nil || *lm.Matches[0].ReplayHash != hashValid ||
		lm.Matches[0].ReplaySignature == nil || *lm.Matches[0].ReplaySignature != sigBenar {
		t.Fatalf("daftar match tidak memuat sumber/hash/signature server: %+v", lm.Matches)
	}
}
