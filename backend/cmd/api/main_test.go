// Tes handler HTTP end-to-end dengan MemoryStore (httptest):
// register -> login -> me -> patch, duplikat, tanpa token, match ranked
// + replay 409, urutan rankings, dan pairing matchmaking.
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

type playerJSON struct {
	ID          int64  `json:"id"`
	Username    string `json:"username"`
	Email       string `json:"email"`
	DisplayName string `json:"display_name"`
	Rating      int    `json:"rating"`
	Wins        int    `json:"wins"`
	Losses      int    `json:"losses"`
	Draws       int    `json:"draws"`
}

type authJSON struct {
	Token  string     `json:"token"`
	Player playerJSON `json:"player"`
}

type matchJSON struct {
	ID                 int64          `json:"id"`
	Mode               string         `json:"mode"`
	Player1ID          int64          `json:"player1_id"`
	Player2ID          int64          `json:"player2_id"`
	Status             string         `json:"status"`
	VerificationStatus string         `json:"verification_status"`
	WinnerID           *int64         `json:"winner_id"`
	ResultSource       string         `json:"result_source"`
	ReplayHash         *string        `json:"replay_hash"`
	ReplaySignature    *string        `json:"replay_signature"`
	EloChanges         map[string]int `json:"elo_changes"`
}

type errorJSON struct {
	Error struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

type rankingsJSON struct {
	Players []playerJSON `json:"players"`
}

type matchesJSON struct {
	Matches []matchJSON `json:"matches"`
}

type queueJSON struct {
	Status   string `json:"status"`
	MatchID  *int64 `json:"match_id"`
	Position int    `json:"position"`
}

func serverUji() http.Handler {
	return buildHandler(store.NewMemoryStore(), "secret-tes-handler")
}

// doReq menjalankan satu request. body dapat berupa struct/map (di-marshal
// JSON), string (dikirim apa adanya), atau nil.
func doReq(t *testing.T, h http.Handler, method, path string, body any, token string) (int, []byte) {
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
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code, rec.Body.Bytes()
}

func decodeJSON[T any](t *testing.T, raw []byte) T {
	t.Helper()
	var v T
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatalf("decode JSON %s gagal: %v", string(raw), err)
	}
	return v
}

func registerPemain(t *testing.T, h http.Handler, email, username string) authJSON {
	t.Helper()
	code, raw := doReq(t, h, http.MethodPost, "/api/v1/auth/register", map[string]any{
		"email": email, "password": "rahasia123", "username": username,
	}, "")
	if code != http.StatusCreated {
		t.Fatalf("register %s: status %d body %s, ingin 201", username, code, raw)
	}
	res := decodeJSON[authJSON](t, raw)
	if res.Token == "" || res.Player.ID == 0 {
		t.Fatalf("register %s: token/player kosong: %s", username, raw)
	}
	return res
}

func TestAlurRegisterLoginProfil(t *testing.T) {
	h := serverUji()

	// Validasi register gagal -> 400.
	kasusInvalid := []map[string]any{
		{"email": "tanpa-at", "password": "rahasia123", "username": "bagus_1"},
		{"email": "a@b.id", "password": "pendek", "username": "bagus_1"},
		{"email": "a@b.id", "password": "rahasia123", "username": "ab"},
		{"email": "a@b.id", "password": "rahasia123", "username": "ada spasi"},
	}
	for i, body := range kasusInvalid {
		code, raw := doReq(t, h, http.MethodPost, "/api/v1/auth/register", body, "")
		if code != http.StatusBadRequest {
			t.Fatalf("kasus invalid %d: status %d body %s, ingin 400", i, code, raw)
		}
	}

	// Register valid -> 201 dengan player rating awal 1000.
	andi := registerPemain(t, h, "andi@contoh.id", "andi_1")
	if andi.Player.Rating != 1000 || andi.Player.Wins != 0 || andi.Player.DisplayName != "" {
		t.Fatalf("player baru tidak sesuai: %+v", andi.Player)
	}
	if strings.Contains(andi.Player.Username, "rahasia") {
		t.Fatal("response register tidak boleh membocorkan kata sandi")
	}

	// Duplikat email (username beda) -> 409; duplikat username -> 409.
	code, raw := doReq(t, h, http.MethodPost, "/api/v1/auth/register", map[string]any{
		"email": "andi@contoh.id", "password": "rahasia123", "username": "orang_lain",
	}, "")
	if code != http.StatusConflict {
		t.Fatalf("register duplikat email: status %d body %s, ingin 409", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/auth/register", map[string]any{
		"email": "lain@contoh.id", "password": "rahasia123", "username": "andi_1",
	}, "")
	if code != http.StatusConflict {
		t.Fatalf("register duplikat username: status %d body %s, ingin 409", code, raw)
	}

	// Login kata sandi salah -> 401 pesan generik persis.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/auth/login", map[string]any{
		"email": "andi@contoh.id", "password": "salah12345",
	}, "")
	if code != http.StatusUnauthorized {
		t.Fatalf("login salah: status %d body %s, ingin 401", code, raw)
	}
	errRes := decodeJSON[errorJSON](t, raw)
	if errRes.Error.Message != "Email atau kata sandi salah." {
		t.Fatalf("pesan login gagal = %q, ingin generik persis", errRes.Error.Message)
	}

	// Login benar -> 200; email tidak peka huruf besar/kecil.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/auth/login", map[string]any{
		"email": "ANDI@contoh.id", "password": "rahasia123",
	}, "")
	if code != http.StatusOK {
		t.Fatalf("login benar: status %d body %s, ingin 200", code, raw)
	}
	login := decodeJSON[authJSON](t, raw)
	token := login.Token

	// Tanpa token -> 401. Token rusak -> 401.
	code, _ = doReq(t, h, http.MethodGet, "/api/v1/players/me", nil, "")
	if code != http.StatusUnauthorized {
		t.Fatalf("GET me tanpa token: status %d, ingin 401", code)
	}
	code, _ = doReq(t, h, http.MethodGet, "/api/v1/players/me", nil, "token-rusak.total.palsu")
	if code != http.StatusUnauthorized {
		t.Fatalf("GET me token rusak: status %d, ingin 401", code)
	}

	// GET me -> profil diri.
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/players/me", nil, token)
	if code != http.StatusOK {
		t.Fatalf("GET me: status %d body %s, ingin 200", code, raw)
	}
	me := decodeJSON[playerJSON](t, raw)
	if me.ID != andi.Player.ID || me.Username != "andi_1" {
		t.Fatalf("GET me tidak sesuai: %+v", me)
	}

	// PATCH display_name > 40 -> 400; valid -> 200 dan terlihat di GET me.
	code, raw = doReq(t, h, http.MethodPatch, "/api/v1/players/me", map[string]any{
		"display_name": strings.Repeat("x", 41),
	}, token)
	if code != http.StatusBadRequest {
		t.Fatalf("PATCH display_name 41 char: status %d body %s, ingin 400", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPatch, "/api/v1/players/me", map[string]any{
		"display_name": "Andi Sang Juara",
	}, token)
	if code != http.StatusOK {
		t.Fatalf("PATCH me: status %d body %s, ingin 200", code, raw)
	}
	if patched := decodeJSON[playerJSON](t, raw); patched.DisplayName != "Andi Sang Juara" {
		t.Fatalf("display_name setelah PATCH = %q", patched.DisplayName)
	}

	// GET pemain publik lain (dengan token sendiri) -> statistik ikut.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", andi.Player.ID), nil, token)
	if code != http.StatusOK {
		t.Fatalf("GET player by id: status %d body %s, ingin 200", code, raw)
	}
	if pub := decodeJSON[playerJSON](t, raw); pub.DisplayName != "Andi Sang Juara" || pub.Rating != 1000 {
		t.Fatalf("profil publik tidak sesuai: %+v", pub)
	}
	code, _ = doReq(t, h, http.MethodGet, "/api/v1/players/9999", nil, token)
	if code != http.StatusNotFound {
		t.Fatalf("GET player tak ada: status %d, ingin 404", code)
	}
}

func TestMatchRankedSeriCasualDanReplay(t *testing.T) {
	h := serverUji()
	a := registerPemain(t, h, "a@contoh.id", "pemain_a")
	b := registerPemain(t, h, "b@contoh.id", "pemain_b")
	c := registerPemain(t, h, "c@contoh.id", "pemain_c")

	// Ranked langsung kini ditolak: hanya lewat matchmaking.
	code, raw := doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": b.Player.ID, "mode": "ranked",
	}, a.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("buat match ranked langsung harus 400, dapat status %d body %s", code, raw)
	}

	// Buat match ranked lewat matchmaking: A antre, lalu B antre -> matched.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/matchmaking/queue", map[string]any{
		"mode": "ranked",
	}, a.Token)
	if code != http.StatusOK {
		t.Fatalf("queue A: status %d body %s, ingin 200", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/matchmaking/queue", map[string]any{
		"mode": "ranked",
	}, b.Token)
	if code != http.StatusOK {
		t.Fatalf("queue B: status %d body %s, ingin 200", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("daftar match dari matchmaking: status %d body %s, ingin 200", code, raw)
	}
	lm := decodeJSON[matchesJSON](t, raw)
	if len(lm.Matches) != 1 {
		t.Fatalf("matchmaking harus membuat tepat satu match: %+v", lm.Matches)
	}
	match := lm.Matches[0]
	if match.Player1ID != a.Player.ID || match.Player2ID != b.Player.ID ||
		match.Status != "pending" || match.WinnerID != nil || match.EloChanges != nil ||
		match.VerificationStatus != "unverified" {
		t.Fatalf("match baru tidak sesuai kontrak: %+v body %s", match, raw)
	}

	// Lawan diri sendiri -> 400; lawan tak ada -> 404; mode salah -> 400.
	code, _ = doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": a.Player.ID, "mode": "casual",
	}, a.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("match lawan diri: status %d, ingin 400", code)
	}
	code, _ = doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": 9999, "mode": "casual",
	}, a.Token)
	if code != http.StatusNotFound {
		t.Fatalf("match lawan tak ada: status %d, ingin 404", code)
	}
	code, _ = doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": b.Player.ID, "mode": "turnamen",
	}, a.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("match mode salah: status %d, ingin 400", code)
	}

	// Result oleh non-peserta C -> 403.
	code, _ = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, c.Token)
	if code != http.StatusForbidden {
		t.Fatalf("result non-peserta: status %d, ingin 403", code)
	}
	// Result winner bukan peserta -> 400.
	code, _ = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": c.Player.ID,
	}, a.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("result winner bukan peserta: status %d, ingin 400", code)
	}

	// Result dua pihak: laporan pertama A (B menang) belum menerapkan
	// Elo (masih pending); laporan berbeda dari B ditolak konflik;
	// laporan kedua yang sama oleh B menerapkan hasil.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, a.Token)
	if code != http.StatusOK {
		t.Fatalf("result ranked (laporan pertama): status %d body %s, ingin 200", code, raw)
	}
	pending := decodeJSON[matchJSON](t, raw)
	if pending.Status != "pending" || pending.EloChanges != nil || pending.VerificationStatus != "unverified" {
		t.Fatalf("laporan pertama harus tetap pending tanpa Elo: %+v body %s", pending, raw)
	}
	code, _ = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": a.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("result konflik dari peserta kedua: status %d, ingin 409", code)
	}
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": b.Player.ID,
	}, b.Token)
	if code != http.StatusOK {
		t.Fatalf("result ranked (konfirmasi): status %d body %s, ingin 200", code, raw)
	}
	hasil := decodeJSON[matchJSON](t, raw)
	if hasil.Status != "finished" || hasil.WinnerID == nil || *hasil.WinnerID != b.Player.ID ||
		hasil.VerificationStatus != "participant_confirmed" {
		t.Fatalf("hasil match tidak sesuai: %+v", hasil)
	}
	keyA := fmt.Sprintf("%d", a.Player.ID)
	keyB := fmt.Sprintf("%d", b.Player.ID)
	if hasil.EloChanges[keyA] != -16 || hasil.EloChanges[keyB] != 16 {
		t.Fatalf("elo_changes = %v, ingin A:-16 B:+16", hasil.EloChanges)
	}

	// Rating & statistik tersimpan berubah sesuai Elo.
	_, rawA := doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", a.Player.ID), nil, a.Token)
	_, rawB := doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", b.Player.ID), nil, b.Token)
	pa := decodeJSON[playerJSON](t, rawA)
	pb := decodeJSON[playerJSON](t, rawB)
	if pa.Rating != 984 || pa.Losses != 1 || pa.Wins != 0 {
		t.Fatalf("pemain A setelah kalah: %+v, ingin rating 984 losses 1", pa)
	}
	if pb.Rating != 1016 || pb.Wins != 1 || pb.Losses != 0 {
		t.Fatalf("pemain B setelah menang: %+v, ingin rating 1016 wins 1", pb)
	}

	// Replay result kedua -> 409.
	code, _ = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", match.ID), map[string]any{
		"winner_id": a.Player.ID,
	}, b.Token)
	if code != http.StatusConflict {
		t.Fatalf("replay result: status %d, ingin 409", code)
	}

	// Rankings: B (1016) di atas A (984) di atas C (1000)? Tidak: urutan
	// rating desc -> B, C, A. Periksa tiga teratas persis.
	code, raw = doReq(t, h, http.MethodGet, "/api/v1/rankings?limit=10", nil, a.Token)
	if code != http.StatusOK {
		t.Fatalf("rankings: status %d body %s, ingin 200", code, raw)
	}
	rank := decodeJSON[rankingsJSON](t, raw)
	if len(rank.Players) != 3 || rank.Players[0].ID != b.Player.ID ||
		rank.Players[1].ID != c.Player.ID || rank.Players[2].ID != a.Player.ID {
		t.Fatalf("urutan rankings salah: %+v", rank.Players)
	}
	// Limit clamp: limit=1 hanya satu; limit=999 dibatasi 50 (tetap 3 pemain).
	_, raw = doReq(t, h, http.MethodGet, "/api/v1/rankings?limit=1", nil, a.Token)
	if r1 := decodeJSON[rankingsJSON](t, raw); len(r1.Players) != 1 || r1.Players[0].ID != b.Player.ID {
		t.Fatalf("rankings limit=1 salah: %+v", r1.Players)
	}
	_, raw = doReq(t, h, http.MethodGet, "/api/v1/rankings?limit=999", nil, a.Token)
	if r9 := decodeJSON[rankingsJSON](t, raw); len(r9.Players) != 3 {
		t.Fatalf("rankings limit=999 harus clamp, dapat %d pemain", len(r9.Players))
	}

	// Daftar match pemain B: satu match finished.
	code, raw = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", b.Player.ID), nil, b.Token)
	if code != http.StatusOK {
		t.Fatalf("list matches B: status %d body %s, ingin 200", code, raw)
	}
	if lm := decodeJSON[matchesJSON](t, raw); len(lm.Matches) != 1 || lm.Matches[0].ID != match.ID {
		t.Fatalf("daftar match B salah: %+v", lm.Matches)
	}

	// Casual seri: draws bertambah, rating tidak berubah, elo_changes null.
	code, raw = doReq(t, h, http.MethodPost, "/api/v1/matches", map[string]any{
		"opponent_id": b.Player.ID, "mode": "casual",
	}, a.Token)
	casual := decodeJSON[matchJSON](t, raw)
	if code != http.StatusCreated || casual.Mode != "casual" {
		t.Fatalf("buat match casual: status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", casual.ID), map[string]any{
		"winner_id": 0,
	}, b.Token)
	if code != http.StatusOK {
		t.Fatalf("result casual seri (laporan pertama): status %d body %s, ingin 200", code, raw)
	}
	// Konfirmasi seri oleh peserta lain menerapkan hasil casual.
	code, raw = doReq(t, h, http.MethodPost, fmt.Sprintf("/api/v1/matches/%d/result", casual.ID), map[string]any{
		"winner_id": 0,
	}, a.Token)
	if code != http.StatusOK {
		t.Fatalf("result casual seri (konfirmasi): status %d body %s, ingin 200", code, raw)
	}
	hasilCasual := decodeJSON[matchJSON](t, raw)
	if hasilCasual.WinnerID != nil || hasilCasual.EloChanges != nil || hasilCasual.Status != "finished" ||
		hasilCasual.VerificationStatus != "participant_confirmed" {
		t.Fatalf("hasil casual seri tidak sesuai: %+v body %s", hasilCasual, raw)
	}
	_, rawA = doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d", a.Player.ID), nil, a.Token)
	pa = decodeJSON[playerJSON](t, rawA)
	if pa.Draws != 1 || pa.Rating != 984 {
		t.Fatalf("pemain A setelah casual seri: %+v, ingin draws 1 rating tetap 984", pa)
	}
}

func TestMatchmakingPairing(t *testing.T) {
	h := serverUji()
	p1 := registerPemain(t, h, "satu@contoh.id", "antre_satu")
	p2 := registerPemain(t, h, "dua@contoh.id", "antre_dua")
	p3 := registerPemain(t, h, "tiga@contoh.id", "antre_tiga")

	abdul := func(token string) queueJSON {
		code, raw := doReq(t, h, http.MethodPost, "/api/v1/matchmaking/queue", map[string]any{"mode": "ranked"}, token)
		if code != http.StatusOK {
			t.Fatalf("queue: status %d body %s, ingin 200", code, raw)
		}
		return decodeJSON[queueJSON](t, raw)
	}
	status := func(token string) queueJSON {
		code, raw := doReq(t, h, http.MethodGet, "/api/v1/matchmaking/status", nil, token)
		if code != http.StatusOK {
			t.Fatalf("status matchmaking: status %d body %s, ingin 200", code, raw)
		}
		return decodeJSON[queueJSON](t, raw)
	}

	// P1 antre -> queued posisi 1 tanpa match.
	q1 := abdul(p1.Token)
	if q1.Status != "queued" || q1.MatchID != nil || q1.Position != 1 {
		t.Fatalf("queue p1 = %+v, ingin queued pos1", q1)
	}
	// P1 queue lagi -> idempoten, tetap queued posisi 1.
	q1lagi := abdul(p1.Token)
	if q1lagi.Status != "queued" || q1lagi.Position != 1 || q1lagi.MatchID != nil {
		t.Fatalf("queue ulang p1 = %+v, ingin tetap queued pos1", q1lagi)
	}
	if st := status(p1.Token); st.Status != "queued" || st.Position != 1 {
		t.Fatalf("status p1 = %+v, ingin queued pos1", st)
	}

	// P2 antre -> matched dengan match yang sama untuk keduanya.
	q2 := abdul(p2.Token)
	if q2.Status != "matched" || q2.MatchID == nil || *q2.MatchID == 0 {
		t.Fatalf("queue p2 = %+v, ingin matched dengan match_id", q2)
	}
	st1 := status(p1.Token)
	st2 := status(p2.Token)
	if st1.Status != "matched" || st2.Status != "matched" ||
		st1.MatchID == nil || st2.MatchID == nil || *st1.MatchID != *st2.MatchID || *st1.MatchID != *q2.MatchID {
		t.Fatalf("status pasangan tidak konsisten: p1=%+v p2=%+v", st1, st2)
	}
	// P1 queue lagi saat matched -> tetap matched match yang sama (tidak dibuatkan match baru).
	q1matched := abdul(p1.Token)
	if q1matched.Status != "matched" || q1matched.MatchID == nil || *q1matched.MatchID != *q2.MatchID {
		t.Fatalf("queue p1 saat matched = %+v, ingin matched match sama", q1matched)
	}

	// P3 antre ranked -> queued (pasangan sebelumnya sudah keluar antrean).
	q3 := abdul(p3.Token)
	if q3.Status != "queued" || q3.MatchID != nil || q3.Position != 1 {
		t.Fatalf("queue p3 = %+v, ingin queued pos1", q3)
	}

	// Match hasil pairing tercatat sebagai match pending p1/p2.
	code, raw := doReq(t, h, http.MethodGet, fmt.Sprintf("/api/v1/players/%d/matches", p1.Player.ID), nil, p1.Token)
	if code != http.StatusOK {
		t.Fatalf("list match p1: status %d body %s", code, raw)
	}
	lm := decodeJSON[matchesJSON](t, raw)
	if len(lm.Matches) != 1 || lm.Matches[0].ID != *q2.MatchID || lm.Matches[0].Status != "pending" ||
		lm.Matches[0].VerificationStatus != "unverified" {
		t.Fatalf("match pairing p1 salah: %+v", lm.Matches)
	}

	// Mode salah -> 400. Tanpa token -> 401.
	code, _ = doReq(t, h, http.MethodPost, "/api/v1/matchmaking/queue", map[string]any{"mode": "cepat"}, p3.Token)
	if code != http.StatusBadRequest {
		t.Fatalf("queue mode salah: status %d, ingin 400", code)
	}
	code, _ = doReq(t, h, http.MethodGet, "/api/v1/matchmaking/status", nil, "")
	if code != http.StatusUnauthorized {
		t.Fatalf("status tanpa token: status %d, ingin 401", code)
	}

	// P3 keluar -> left; status sesudahnya queued position 0 (tidak antre).
	code, raw = doReq(t, h, http.MethodDelete, "/api/v1/matchmaking/queue", nil, p3.Token)
	if code != http.StatusOK {
		t.Fatalf("leave: status %d body %s, ingin 200", code, raw)
	}
	var left struct {
		Status string `json:"status"`
	}
	if got := decodeJSON[struct {
		Status string `json:"status"`
	}](t, raw); got.Status != "left" {
		t.Fatalf("leave body = %s, ingin status left", raw)
	}
	_ = left
	st3 := status(p3.Token)
	if st3.Status != "queued" || st3.MatchID != nil || st3.Position != 0 {
		t.Fatalf("status p3 setelah leave = %+v, ingin queued pos0", st3)
	}
}

func TestHealthzReadyzDan404(t *testing.T) {
	h := serverUji()
	code, raw := doReq(t, h, http.MethodGet, "/healthz", nil, "")
	if code != http.StatusOK || !strings.Contains(string(raw), `"ok"`) {
		t.Fatalf("healthz: status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, "/readyz", nil, "")
	if code != http.StatusOK || !strings.Contains(string(raw), `"ok"`) {
		t.Fatalf("readyz (store memori): status %d body %s", code, raw)
	}
	code, raw = doReq(t, h, http.MethodGet, "/tidak-ada", nil, "")
	if code != http.StatusNotFound {
		t.Fatalf("jalur tak dikenal: status %d, ingin 404", code)
	}
	errRes := decodeJSON[errorJSON](t, raw)
	if errRes.Error.Code != "not_found" || errRes.Error.Message != "jalur atau metode tidak ditemukan" {
		t.Fatalf("bentuk error 404 berubah: %+v", errRes.Error)
	}
	// Metode salah pada /healthz -> 404 bentuk lama.
	code, _ = doReq(t, h, http.MethodPost, "/healthz", map[string]any{}, "")
	if code != http.StatusNotFound {
		t.Fatalf("POST /healthz: status %d, ingin 404", code)
	}
}
