// Package matches adalah domain pertandingan Phase 6 OpenCue: pembuatan
// match pending dan pelaporan hasil match (termasuk penerapan Elo ranked
// melalui store.FinishMatch yang transaksional).
//
// Catatan kejujuran cakupan: endpoint result mencatat hasil yang
// dilaporkan peserta (winner_id). Endpoint internal
// POST /internal/matches/{id}/result menerima hasil dari dedicated
// server Godot (diverifikasi header X-Server-Token, lihat
// InternalResult) beserta replay_hash yang disimpan apa adanya.
// Backend domain ini tetap TIDAK mensimulasikan bola/tembakan dan
// TIDAK memverifikasi isi replay — simulasi server-authoritative
// adalah domain dedicated server Godot (lihat
// docs/06-MULTIPLAYER.md), terpisah dari backend Go sesuai pemisahan
// tanggung jawab AGENTS.md.
package matches

import (
	"crypto/subtle"
	"errors"
	"log"
	"net/http"
	"strings"
	"unicode/utf8"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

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
type internalResultRequest struct {
	WinnerID   *int64 `json:"winner_id"`
	ReplayHash string `json:"replay_hash"`
}

func modeValid(mode string) bool {
	return mode == store.ModeRanked || mode == store.ModeCasual
}

// replayHashSHA256Valid melaporkan apakah s persis hash SHA-256 hex
// lowercase 64 karakter ([0-9a-f]{64}), format hash yang dihasilkan
// dedicated server Godot. Pemeriksaan manual sederhana per byte
// tanpa dependensi baru; string kosong atau format lain tidak valid.
func replayHashSHA256Valid(s string) bool {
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

// InternalResult menangani POST /internal/matches/{id}/result: hasil
// resmi dari dedicated server Godot, di luar /api/v1 dan TANPA Bearer
// pemain. Akses memakai header X-Server-Token yang dibandingkan
// secara constant-time dengan ServerToken (env GODOT_SERVER_TOKEN).
// Bila token lingkungan kosong endpoint nonaktif (503 disabled);
// token salah membalas 401. Hasil diterapkan langsung lewat
// store.FinishMatchFromServer (melewati konfirmasi dua pihak, karena
// sumbernya server pertandingan) dengan result_source
// "dedicated_server" dan replay_hash tersimpan dalam transaksi yang
// sama. Backend tidak mensimulasikan atau memverifikasi isi replay.
func (h *Handler) InternalResult(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	tokenHarapan := strings.TrimSpace(h.ServerToken)
	if tokenHarapan == "" {
		httputil.WriteError(w, http.StatusServiceUnavailable, "disabled", "Endpoint internal server tidak aktif.")
		return
	}
	diberikan := r.Header.Get("X-Server-Token")
	if subtle.ConstantTimeCompare([]byte(diberikan), []byte(tokenHarapan)) != 1 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token server tidak valid.")
		return
	}
	matchID, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertandingan tidak ditemukan.")
		return
	}
	var req internalResultRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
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
	if !replayHashSHA256Valid(req.ReplayHash) {
		// Label dedicated_server tanpa bukti replay SHA-256 yang
		// valid adalah semantik yang encer (audit arsitek): hash
		// wajib persis 64 karakter hex lowercase.
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "replay_hash harus berupa hash SHA-256 hex 64 karakter.")
		return
	}
	hasil, err := h.Store.FinishMatchFromServer(r.Context(), matchID, *req.WinnerID, req.ReplayHash)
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
		log.Printf("gagal menyelesaikan match %d dari server internal: %v", matchID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, hasil)
}
