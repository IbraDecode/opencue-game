// Package players adalah domain profil pemain Phase 6 OpenCue: profil
// diri (GET/PATCH /players/me), profil publik pemain lain, dan daftar
// match milik satu pemain.
package players

import (
	"errors"
	"log"
	"net/http"
	"strings"

	"opencue/backend/internal/auth"
	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// Handler adalah handler domain profil pemain.
type Handler struct {
	Store store.Store
}

type patchMeRequest struct {
	DisplayName *string `json:"display_name"`
}

type matchesResponse struct {
	Matches []*store.Match `json:"matches"`
}

// Me menangani /api/v1/players/me: GET mengambil profil pemanggil,
// PATCH mengubah display_name pemanggil. Metode lain membalas 404
// sesuai perilaku fondasi untuk metode yang tidak dikenal.
func (h *Handler) Me(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		player, ok := httputil.PlayerFromContext(r.Context())
		if !ok {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
			return
		}
		httputil.WriteJSON(w, http.StatusOK, player)
	case http.MethodPatch:
		h.patchMe(w, r)
	default:
		httputil.WriteNotFound(w)
	}
}

func (h *Handler) patchMe(w http.ResponseWriter, r *http.Request) {
	playerID := httputil.MustPlayerID(r.Context())
	if playerID == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return
	}
	var req patchMeRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if req.DisplayName == nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "display_name wajib diisi.")
		return
	}
	displayName := strings.TrimSpace(*req.DisplayName)
	if !auth.DisplayNameValid(displayName) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Nama tampilan maksimal 40 karakter.")
		return
	}
	player, err := h.Store.UpdateDisplayName(r.Context(), playerID, displayName)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal memperbarui display_name pemain %d: %v", playerID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, player)
}

// GetByID menangani GET /api/v1/players/{id}: profil publik satu pemain
// termasuk statistik rating/wins/losses/draws (tidak termasuk hash kata sandi).
func (h *Handler) GetByID(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	id, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	}
	player, err := h.Store.GetPlayerByID(r.Context(), id)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca pemain %d: %v", id, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, store.PublicPlayerFrom(player))
}

// ListMatches menangani GET /api/v1/players/{id}/matches: maks. 50 match
// terbaru milik pemain tersebut (sebagai player1 atau player2).
func (h *Handler) ListMatches(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	id, ok := httputil.ParseIDParam(r, "id")
	if !ok {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	}
	if _, err := h.Store.GetPlayerByID(r.Context(), id); errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	} else if err != nil {
		log.Printf("gagal memeriksa pemain %d untuk daftar match: %v", id, err)
		httputil.WriteInternalError(w)
		return
	}
	matches, err := h.Store.ListMatchesByPlayer(r.Context(), id)
	if err != nil {
		log.Printf("gagal membaca match pemain %d: %v", id, err)
		httputil.WriteInternalError(w)
		return
	}
	if matches == nil {
		matches = []*store.Match{}
	}
	httputil.WriteJSON(w, http.StatusOK, matchesResponse{Matches: matches})
}
