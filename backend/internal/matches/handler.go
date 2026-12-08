// Package matches adalah domain pertandingan Phase 6 OpenCue: pembuatan
// match pending dan pelaporan hasil match (termasuk penerapan Elo ranked
// melalui store.FinishMatch yang transaksional).
//
// Catatan kejujuran cakupan: endpoint result mencatat hasil yang
// dilaporkan peserta (winner_id). Endpoint internal
// POST /internal/matches/{id}/result menerima hasil dari dedicated
// server Godot (diverifikasi header X-Server-Token dan tanda tangan
// HMAC-SHA256 replay, lihat InternalResult) beserta replay_hash,
// config_version, dan replay_json wajib (maks. 1.000.000 karakter)
// yang DIREKAM apa adanya sebagai pending_verification (fase pertama
// dua fase, Elo belum diterapkan); GET /internal/matches/{id}/replay
// mengembalikan replay_json yang tersimpan itu khusus kepada
// pemegang token server, dan POST /internal/matches/{id}/verify
// menerapkan keputusan verifikator (verified/rejected). Handler assignment mengelola token join
// pengikatan sesi Godot per peserta (POST/GET assignment) dan bacaan
// hash-nya untuk server internal. Backend domain ini tetap TIDAK
// mensimulasikan bola/tembakan dan TIDAK memutar ulang replay — ia
// hanya mengikat replay_hash ke isi replay_json dengan memeriksa
// SHA-256 atas string replay_json persis sama dengan replay_hash
// yang ditandatangani. Simulasi server-authoritative adalah domain
// dedicated server Godot (lihat docs/06-MULTIPLAYER.md), terpisah
// dari backend Go sesuai pemisahan tanggung jawab AGENTS.md.
package matches

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// maksReplayJSONKarakter adalah batas panjang replay_json pada body
// hasil internal: lebih dari ini ditolak 400 sebelum store dipanggil.
const maksReplayJSONKarakter = 1_000_000

// batasBodyInternalResult adalah batas ukuran body JSON endpoint hasil
// internal (8 MiB) khusus agar replay_json yang sah sampai
// maksReplayJSONKarakter karakter tetap terbaca sebagai JSON
// (bentuk ter-escape-nya dapat melewati batas umum DecodeJSON 1 MiB).
// Body lebih besar dari ini ditolak 400 dengan pesan ukuran replay.
const batasBodyInternalResult = 8 << 20

// Handler adalah handler domain pertandingan.
type Handler struct {
	Store store.Store
	// ServerToken adalah shared secret endpoint internal hasil server
	// (env GODOT_SERVER_TOKEN). Kosong berarti endpoint internal
	// nonaktif dan membalas 503.
	ServerToken string
}

type createRequest struct {
	OpponentID int64  `json:"opponent_id"`
	Mode       string `json:"mode"`
}

type resultRequest struct {
	// Pointer agar field yang hilang (nil -> 400) dapat dibedakan dari
	// winner_id 0 yang berarti seri.
	WinnerID *int64 `json:"winner_id"`
}

// internalResultRequest adalah body endpoint internal hasil server.
// replay_hash adalah hash SHA-256 hex lowercase 64 karakter
// ([0-9a-f]{64}) bukti replay dari dedicated server Godot; format
// itu wajib agar label dedicated_server tidak encer (audit arsitek).
// Hash yang lolos validasi disimpan apa adanya oleh backend.
// config_version (wajib, >= 1) adalah versi format konfigurasi fisika
// recorder server; replay_signature (wajib, 64-hex lowercase) adalah
// HMAC-SHA256 dengan kunci byte GODOT_SERVER_TOKEN atas pesan
// "<matchID>|<winnerID>|<replayHash>|<configVersion>" yang diverifikasi
// handler sebelum hasil diterapkan. replay_json wajib disertakan
// non-kosong untuk hasil dedicated_server: sesudah HMAC lolos,
// handler menghitung SHA-256 atas string replay_json persis apa
// adanya dan wajib sama dengan replay_hash yang ditandatangani
// (kosong atau tidak cocok -> 400, match tidak diselesaikan).
// Isinya tidak ikut dalam pesan HMAC; handler hanya mengikat hash
// ke isi itu, lalu menyimpannya apa adanya — bukan memutar ulang
// replay.
type internalResultRequest struct {
	WinnerID        *int64 `json:"winner_id"`
	ReplayHash      string `json:"replay_hash"`
	ConfigVersion   *int   `json:"config_version"`
	ReplaySignature string `json:"replay_signature"`
	ReplayJSON      string `json:"replay_json"`
}

// internalVerifyRequest adalah body endpoint verifikasi internal:
// verdict persis "verified" atau "rejected", dan
// verifier_instance_id identitas instance verifikator (1..64
// karakter; hanya divalidasi bentuknya di handler ini, tidak
// disimpan store pada sprint ini).
type internalVerifyRequest struct {
	Verdict            string `json:"verdict"`
	VerifierInstanceID string `json:"verifier_instance_id"`
}

// internalReplayResponse adalah DTO balasan GET replay internal:
// satu-satunya tempat replay_json tersimpan diekspos. WinnerID nil
// berarti seri (atau belum ada pemenang); ConfigVersion int karena
// jalur internal selalu menyimpan config_version >= 1 (fallback 1
// hanya untuk baris lama tanpa nilai).
type internalReplayResponse struct {
	MatchID         int64   `json:"match_id"`
	WinnerID        *int64  `json:"winner_id"`
	ReplayHash      *string `json:"replay_hash"`
	ReplaySignature *string `json:"replay_signature"`
	ConfigVersion   int     `json:"config_version"`
	ReplayJSON      string  `json:"replay_json"`
}

// assignmentPesertaResponse adalah DTO balasan assignment untuk satu
// peserta: join_token hanya token milik pemanggil, tidak pernah token
// lawan. ExpiresAt diformat RFC3339 secara eksplisit oleh handler.
type assignmentPesertaResponse struct {
	MatchID   int64  `json:"match_id"`
	Player1ID int64  `json:"player1_id"`
	Player2ID int64  `json:"player2_id"`
	Mode      string `json:"mode"`
	JoinToken string `json:"join_token"`
	ExpiresAt string `json:"expires_at"`
}

// assignmentInternalResponse adalah DTO balasan assignment untuk
// dedicated server: hanya hash SHA-256 hex dari token mentah, tidak
// pernah token mentah itu sendiri.
type assignmentInternalResponse struct {
	MatchID          int64  `json:"match_id"`
	Player1ID        int64  `json:"player1_id"`
	Player2ID        int64  `json:"player2_id"`
	Mode             string `json:"mode"`
	TokenHashPlayer1 string `json:"token_hash_player1"`
	TokenHashPlayer2 string `json:"token_hash_player2"`
	ExpiresAt        string `json:"expires_at"`
}

func modeValid(mode string) bool {
	return mode == store.ModeRanked || mode == store.ModeCasual
}

// hex64KecilValid melaporkan apakah s persis 64 karakter hex
// lowercase ([0-9a-f]{64}) — format replay_hash (SHA-256) maupun
// replay_signature (HMAC-SHA256) dari dedicated server Godot.
// Pemeriksaan manual sederhana per byte tanpa dependensi baru;
// string kosong atau format lain tidak valid.
func hex64KecilValid(s string) bool {
	if len(s) != 64 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return false
		}
	}
	return true
}

// Create menangani POST /api/v1/matches. Player1 selalu pemanggil;
// opponent_id harus pemain yang ada dan bukan diri sendiri.
func (h *Handler) Create(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	callerID := httputil.MustPlayerID(r.Context())
	if callerID == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return
	}
	var req createRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if !modeValid(req.Mode) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Mode harus 'ranked' atau 'casual'.")
		return
	}
	if req.Mode == store.ModeRanked {
		// Integritas: match ranked tidak boleh dibuat sepihak; hanya
		// matchmaking (kedua pemain antre = persetujuan) yang boleh.
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Mode ranked hanya dapat dibuat melalui matchmaking.")
		return
	}
	if req.OpponentID <= 0 {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "opponent_id harus ID pemain yang valid.")
		return
	}
	if req.OpponentID == callerID {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Pemain tidak dapat melawan diri sendiri.")
		return
	}
	if _, err := h.Store.GetPlayerByID(r.Context(), req.OpponentID); errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Lawan tidak ditemukan.")
		return
	} else if err != nil {
		log.Printf("gagal memeriksa lawan %d: %v", req.OpponentID, err)
		httputil.WriteInternalError(w)
		return
	}
	match, err := h.Store.CreateMatch(r.Context(), &store.Match{
		Mode:      req.Mode,
		Player1ID: callerID,
		Player2ID: req.OpponentID,
		Status:    store.StatusPending,
	})
	if err != nil {
		log.Printf("gagal membuat match: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusCreated, match)
}

// Result menangani POST /api/v1/matches/{id}/result. Hanya peserta yang
// boleh melaporkan; winner_id 0 berarti seri pada kedua mode. Match yang
// sudah selesai ditolak 409 agar hasil tidak dapat dilaporkan dua kali.
func (h *Handler) Result(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	callerID := httputil.MustPlayerID(r.Context())
	if callerID == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return
	}
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	var req resultRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if req.WinnerID == nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "winner_id wajib diisi (0 berarti seri).")
		return
	}
	match, err := h.Store.GetMatch(r.Context(), matchID)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	if callerID != match.Player1ID && callerID != match.Player2ID {
		httputil.WriteError(w, http.StatusForbidden, "forbidden", "Hanya peserta pertandingan yang dapat melaporkan hasil.")
		return
	}
	winnerID := *req.WinnerID
	if winnerID != 0 && winnerID != match.Player1ID && winnerID != match.Player2ID {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Winner harus salah satu peserta, atau 0 untuk hasil seri.")
		return
	}
	hasil, _, err := h.Store.ReportResult(r.Context(), matchID, callerID, winnerID)
	if errors.Is(err, store.ErrReportConflict) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Laporan hasil berbeda antara kedua peserta; pertandingan belum selesai.")
		return
	}
	if errors.Is(err, store.ErrNotParticipant) {
		httputil.WriteError(w, http.StatusForbidden, "forbidden", "Hanya peserta pertandingan yang dapat melaporkan hasil.")
		return
	}
	if errors.Is(err, store.ErrVerificationPending) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Hasil server menunggu verifikasi replay.")
		return
	}
	if errors.Is(err, store.ErrMatchFinished) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Pertandingan sudah selesai.")
		return
	}
	if errors.Is(err, store.ErrInvalidWinner) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Winner harus salah satu peserta, atau 0 untuk hasil seri.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal menyelesaikan match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, hasil)
}

// cekTokenServer memeriksa header X-Server-Token terhadap token
// server (env GODOT_SERVER_TOKEN): env kosong membalas 503 disabled
// (endpoint internal nonaktif), token salah membalas 401. Mengembali
// true hanya bila token cocok secara constant-time.
func (h *Handler) cekTokenServer(w http.ResponseWriter, r *http.Request) bool {
	tokenHarapan := strings.TrimSpace(h.ServerToken)
	if tokenHarapan == "" {
		httputil.WriteError(w, http.StatusServiceUnavailable, "disabled", "Endpoint internal server tidak aktif.")
		return false
	}
	diberikan := r.Header.Get("X-Server-Token")
	if subtle.ConstantTimeCompare([]byte(diberikan), []byte(tokenHarapan)) != 1 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token server tidak valid.")
		return false
	}
	return true
}

// pesertaAssignment menyelesaikan prasyarat handler assignment
// peserta: autentikasi pemanggil (middleware RequireAuth sudah
// berjalan, pemeriksaan 0 adalah pertahanan berlapis seperti handler
// lain), parsing ID match, keberadaan match, dan kepesertaan
// pemanggil. Pada kegagalan ia sudah menulis respons error dan
// mengembalikan ok=false.
func (h *Handler) pesertaAssignment(w http.ResponseWriter, r *http.Request) (callerID, matchID int64, ok bool) {
	callerID = httputil.MustPlayerID(r.Context())
	if callerID == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return 0, 0, false
	}
	matchID, parsed := httputil.ParseIDParam(r, "id")
	if !parsed {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return 0, 0, false
	}
	match, err := h.Store.GetMatch(r.Context(), matchID)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return 0, 0, false
	}
	if err != nil {
		log.Printf("gagal membaca match %d untuk assignment: %v", matchID, err)
		httputil.WriteInternalError(w)
		return 0, 0, false
	}
	if callerID != match.Player1ID && callerID != match.Player2ID {
		httputil.WriteError(w, http.StatusForbidden, "forbidden", "Hanya peserta pertandingan yang dapat mengakses assignment ini.")
		return 0, 0, false
	}
	return callerID, matchID, true
}

// assignmentPesertaDTO memetakan assignment menjadi balasan peserta:
// join_token adalah token milik pemanggil saja.
func assignmentPesertaDTO(a *store.Assignment, callerID int64) assignmentPesertaResponse {
	token := a.JoinTokenPlayer1
	if callerID == a.Player2ID {
		token = a.JoinTokenPlayer2
	}
	return assignmentPesertaResponse{
		MatchID:   a.MatchID,
		Player1ID: a.Player1ID,
		Player2ID: a.Player2ID,
		Mode:      a.Mode,
		JoinToken: token,
		ExpiresAt: a.ExpiresAt.UTC().Format(time.RFC3339),
	}
}

// hashTokenSHA256 menghitung hash SHA-256 hex lowercase dari token
// join mentah untuk balasan internal assignment.
func hashTokenSHA256(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// Assignment adalah dispatcher satu pola routing
// /api/v1/matches/{id}/assignment berdasarkan metode: POST membuat
// atau mengembalikan assignment, GET hanya mengembalikan assignment
// yang sudah ada; metode lain membalas 404 JSON seperti handler lain.
func (h *Handler) Assignment(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodPost:
		h.PostAssignment(w, r)
	case http.MethodGet:
		h.GetAssignment(w, r)
	default:
		httputil.WriteNotFound(w)
	}
}

// PostAssignment menangani POST /api/v1/matches/{id}/assignment:
// hanya peserta; membuat assignment bila belum ada dan selalu
// membalas 200 (pembuatan pertama maupun panggilan ulang idempoten
// sama-sama 200) dengan token milik pemanggil saja. Match yang sudah
// selesai ditolak 409 lewat ErrMatchFinished dari store.
func (h *Handler) PostAssignment(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	callerID, matchID, ok := h.pesertaAssignment(w, r)
	if !ok {
		return
	}
	a, err := h.Store.CreateOrGetAssignment(r.Context(), matchID)
	if errors.Is(err, store.ErrMatchFinished) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Pertandingan sudah selesai.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membuat assignment match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, assignmentPesertaDTO(a, callerID))
}

// GetAssignment menangani GET /api/v1/matches/{id}/assignment: hanya
// peserta; hanya mengembalikan assignment yang sudah dibuat lewat
// POST (404 bila belum dibuat) dengan token milik pemanggil saja.
func (h *Handler) GetAssignment(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	callerID, matchID, ok := h.pesertaAssignment(w, r)
	if !ok {
		return
	}
	a, err := h.Store.GetAssignment(r.Context(), matchID)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Assignment pertandingan belum dibuat.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca assignment match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, assignmentPesertaDTO(a, callerID))
}

// InternalAssignment menangani GET /internal/matches/{id}/assignment:
// khusus dedicated server (header X-Server-Token, pola yang sama
// dengan InternalResult). Balasan memuat hash SHA-256 token kedua
// pemain, tidak pernah token mentah. Assignment yang belum dibuat
// membalas 404.
func (h *Handler) InternalAssignment(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	if !h.cekTokenServer(w, r) {
		return
	}
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	a, err := h.Store.GetAssignment(r.Context(), matchID)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Assignment pertandingan belum dibuat.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca assignment internal match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, assignmentInternalResponse{
		MatchID:          a.MatchID,
		Player1ID:        a.Player1ID,
		Player2ID:        a.Player2ID,
		Mode:             a.Mode,
		TokenHashPlayer1: hashTokenSHA256(a.JoinTokenPlayer1),
		TokenHashPlayer2: hashTokenSHA256(a.JoinTokenPlayer2),
		ExpiresAt:        a.ExpiresAt.UTC().Format(time.RFC3339),
	})
}

// InternalResult menangani POST /internal/matches/{id}/result: hasil
// resmi dari dedicated server Godot, di luar /api/v1 dan TANPA Bearer
// pemain. Akses memakai header X-Server-Token yang dibandingkan
// secara constant-time dengan ServerToken (env GODOT_SERVER_TOKEN).
// Bila token lingkungan kosong endpoint nonaktif (503 disabled);
// token salah membalas 401. Hasil hanya DIREKAM lewat
// store.FinishMatchFromServer (melewati konfirmasi dua pihak karena
// sumbernya server pertandingan) sebagai fase pertama dua fase:
// dalam satu transaksi store menyetel status dan verification_status
// "pending_verification" dengan result_source "dedicated_server"
// dan replay_hash/replay_signature/config_version/replay_json;
// respons sukses 200 adalah match pending_verification itu dengan
// elo_changes null — Elo/statistik/riwayat BELUM diterapkan dan baru
// diterapkan lewat POST /internal/matches/{id}/verify. Backend tidak
// mensimulasikan atau memutar ulang isi replay; sesudah HMAC lolos
// ia mengikat isi ke hash yang ditandatangani dengan memeriksa
// bahwa SHA-256 atas string replay_json persis sama dengan
// replay_hash (replay_json wajib non-kosong), lalu menyimpannya
// agar dapat dibaca/verifikasi kemudian lewat
// GET /internal/matches/{id}/replay.
//
// Urutan validasi: token header -> parse body (batas baca khusus
// endpoint ini) -> winner nil (400) -> replay_hash format 64-hex
// (400) -> config_version/signature format (400) -> panjang
// replay_json (400) -> verifikasi HMAC-SHA256 (401 generik) ->
// cocok isi replay_json terhadap replay_hash (400 bila kosong
// atau hash tidak sama) -> store rekam pending_verification.
// Verifikasi HMAC TIDAK
// berubah: pesannya tetap persis
// "<matchID>|<winnerID>|<replayHash>|<configVersion>" dan
// replay_json tidak ikut di dalamnya.
// Kunci HMAC adalah byte token server lingkungan dan pesannya
// "<matchID>|<winnerID>|<replayHash>|<configVersion>"; perbandingan
// memakai hmac.Equal atas byte mentah hasil hex-decode tanda tangan.
func (h *Handler) InternalResult(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	if !h.cekTokenServer(w, r) {
		return
	}
	tokenHarapan := strings.TrimSpace(h.ServerToken)
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	var req internalResultRequest
	if err := httputil.DecodeJSONWithLimit(r, &req, batasBodyInternalResult); err != nil {
		if errors.Is(err, httputil.ErrBodyTooLarge) {
			httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_json melebihi batas ukuran.")
			return
		}
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if req.WinnerID == nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "winner_id wajib diisi (0 berarti seri).")
		return
	}
	if utf8.RuneCountInString(req.ReplayHash) > 128 {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_hash maksimal 128 karakter.")
		return
	}
	if !hex64KecilValid(req.ReplayHash) {
		// Label dedicated_server tanpa bukti replay SHA-256 yang
		// valid adalah semantik yang encer (audit arsitek): hash
		// wajib persis 64 karakter hex lowercase.
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_hash harus berupa hash SHA-256 hex 64 karakter.")
		return
	}
	if req.ConfigVersion == nil || *req.ConfigVersion < 1 {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "config_version wajib diisi dan bernilai minimal 1.")
		return
	}
	if !hex64KecilValid(req.ReplaySignature) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_signature harus berupa tanda tangan HMAC-SHA256 hex 64 karakter.")
		return
	}
	if utf8.RuneCountInString(req.ReplayJSON) > maksReplayJSONKarakter {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_json melebihi batas ukuran.")
		return
	}
	mac := hmac.New(sha256.New, []byte(tokenHarapan))
	mac.Write([]byte(fmt.Sprintf("%d|%d|%s|%d", matchID, *req.WinnerID, req.ReplayHash, *req.ConfigVersion)))
	tandaDiberikan, err := hex.DecodeString(req.ReplaySignature)
	if err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_signature harus berupa tanda tangan HMAC-SHA256 hex 64 karakter.")
		return
	}
	if !hmac.Equal(tandaDiberikan, mac.Sum(nil)) {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Tanda tangan hasil tidak valid.")
		return
	}
	// Ikat isi replay ke hash yang ditandatangani: replay_json wajib
	// disertakan non-kosong, dan SHA-256 atas string persis apa adanya
	// harus sama dengan replay_hash. Backend tetap tidak memutar
	// ulang replay — hanya mengikat hash ke isi.
	if req.ReplayJSON == "" {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_json wajib disertakan untuk hasil dedicated_server.")
		return
	}
	sum := sha256.Sum256([]byte(req.ReplayJSON))
	if hex.EncodeToString(sum[:]) != req.ReplayHash {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_hash tidak cocok dengan isi replay_json.")
		return
	}
	hasil, err := h.Store.FinishMatchFromServer(r.Context(), matchID, *req.WinnerID, req.ReplayHash, req.ReplaySignature, req.ReplayJSON, *req.ConfigVersion)
	if errors.Is(err, store.ErrMatchFinished) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Pertandingan sudah selesai.")
		return
	}
	if errors.Is(err, store.ErrInvalidWinner) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Winner harus salah satu peserta, atau 0 untuk hasil seri.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal merekam hasil match %d dari server internal: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, hasil)
}

// InternalVerify menangani POST /internal/matches/{id}/verify:
// keputusan verifikator atas hasil dedicated server yang sudah
// DIREKAM InternalResult sebagai pending_verification (fase kedua
// dua fase). Auth memakai header X-Server-Token dengan pola yang
// sama persis dengan InternalResult (cekTokenServer: env kosong
// 503, token salah 401) dan TANPA Bearer pemain. Body wajib
// {"verdict":"verified"|"rejected","verifier_instance_id":string
// 1..64}; verdict lain atau instance kosong/lebih dari 64 karakter
// ditolak 400. Store.ApplyServerVerification membedakan hasil:
// verified menerapkan Elo/statistik/riwayatnya (respons 200 match
// finished dengan elo_changes ranked), rejected menandai
// rejected_verification tanpa Elo (respons 200). Match yang tidak
// sedang pending_verification membalas 409 conflict "Pertandingan
// tidak sedang menunggu verifikasi."; match tak ada 404. Handler ini
// dan backend tetap tidak mensimulasikan/memutar ulang replay —
// keputusan verified adalah keputusan verifikator eksternal yang
// membaca replay_json lewat GET replay internal lebih dulu.
func (h *Handler) InternalVerify(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	if !h.cekTokenServer(w, r) {
		return
	}
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	var req internalVerifyRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if req.Verdict != "verified" && req.Verdict != "rejected" {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "verdict harus 'verified' atau 'rejected'.")
		return
	}
	if strings.TrimSpace(req.VerifierInstanceID) == "" || utf8.RuneCountInString(req.VerifierInstanceID) > 64 {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "verifier_instance_id wajib diisi dan maksimal 64 karakter.")
		return
	}
	hasil, err := h.Store.ApplyServerVerification(r.Context(), matchID, req.Verdict == "verified")
	if errors.Is(err, store.ErrVerificationNotPending) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Pertandingan tidak sedang menunggu verifikasi.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal menerapkan verifikasi match %d: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, hasil)
}

// InternalReplay menangani GET /internal/matches/{id}/replay: khusus
// dedicated server/verifikator internal (header X-Server-Token, pola
// auth yang sama persis dengan InternalResult: env kosong 503, token
// salah 401). Balasan memuat hasil ringkas pertandingan beserta
// replay_json tersimpan apa adanya — satu-satunya respons yang
// memuat replay_json; respons match biasa tidak pernah memuatnya
// (field Match.ReplayJSON bertag json:"-"). Match tidak ada -> 404
// "Pertandingan tidak ditemukan."; replay_json NULL (termasuk match
// yang selesai lewat jalur peserta, hasil internal tanpa replay_json,
// dan match yang masih pending) -> 404 "Replay belum tersimpan untuk
// pertandingan ini."
func (h *Handler) InternalReplay(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	if !h.cekTokenServer(w, r) {
		return
	}
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	match, err := h.Store.GetMatch(r.Context(), matchID)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca match %d untuk replay internal: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	if match.ReplayJSON == nil || *match.ReplayJSON == "" {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Replay belum tersimpan untuk pertandingan ini.")
		return
	}
	configVersion := 1
	if match.ConfigVersion != nil {
		configVersion = *match.ConfigVersion
	}
	var winnerID *int64
	if match.WinnerID != nil {
		w := *match.WinnerID
		winnerID = &w
	}
	httputil.WriteJSON(w, http.StatusOK, internalReplayResponse{
		MatchID:         match.ID,
		WinnerID:        winnerID,
		ReplayHash:      match.ReplayHash,
		ReplaySignature: match.ReplaySignature,
		ConfigVersion:   configVersion,
		ReplayJSON:      *match.ReplayJSON,
	})
}
