// Package rankings adalah domain papan peringkat Phase 6 OpenCue.
// Perhitungan Elo-nya ada di internal/ranking (paket matematis murni);
// paket ini hanya mengekspos daftar pemain terurut untuk GET /rankings.
package rankings

import (
	"log"
	"net/http"
	"strconv"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// Handler adalah handler domain ranking.
type Handler struct {
	Store store.Store
}

type rankingsResponse struct {
	Players []*store.PublicPlayer `json:"players"`
}

// List menangani GET /api/v1/rankings?limit=10. Urutan: rating desc,
// wins desc, id asc. Limit di-clamp 1..50 dengan default 10; nilai limit
// yang tidak dapat diurai diperlakukan sebagai default.
func (h *Handler) List(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	limit := 10
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil {
			limit = n
		}
	}
	if limit < 1 {
		limit = 1
	}
	if limit > 50 {
		limit = 50
	}
	players, err := h.Store.TopPlayers(r.Context(), limit)
	if err != nil {
		log.Printf("gagal membaca ranking pemain: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	publik := make([]*store.PublicPlayer, 0, len(players))
	for _, p := range players {
		publik = append(publik, store.PublicPlayerFrom(p))
	}
	httputil.WriteJSON(w, http.StatusOK, rankingsResponse{Players: publik})
}
