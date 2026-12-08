// Package matches adalah domain pertandingan Phase 6 OpenCue: pembuatan
// match pending dan pelaporan hasil match (termasuk penerapan Elo ranked
// melalui store.FinishMatch yang transaksional).
//
// Catatan kejujuran cakupan: endpoint result mencatat hasil yang
// dilaporkan peserta (winner_id). Backend domain ini TIDAK mensimulasikan
// bola/tembakan — simulasi server-authoritative adalah domain dedicated
// server Godot (lihat docs/06-MULTIPLAYER.md), terpisah dari backend Go
// sesuai pemisahan tanggung jawab AGENTS.md. Integrasi replay/simulasi
// sebagai bukti hasil adalah pekerjaan lanjutan, bukan sprint ini.
package matches

import (
	"errors"
	"log"
	"net/http"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// Handler adalah handler domain pertandingan.
type Handler struct {
	Store store.Store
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

func modeValid(mode string) bool {
	return mode == store.ModeRanked || mode == store.ModeCasual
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
