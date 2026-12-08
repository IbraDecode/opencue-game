// Package friends adalah domain pertemanan Phase 6 OpenCue: permintaan
// pertemanan (requester -> addressee), tanggapan addressee
// (accept/decline), daftar teman, dan penghapusan teman.
//
// Keputusan anti-spam yang disengaja: baris friendships yang berstatus
// declined DIPERTAHANKAN (tidak dihapus). pair_key unik
// ("<minID>:<maxID>") baris itu tetap ada, sehingga permintaan baru
// untuk pasangan yang sama — dari arah mana pun — ditolak 409. Dengan
// kata lain, pasangan yang pernah menolak tidak dapat di-spam ulang
// lewat endpoint ini pada sprint ini; tidak ada jalur "buka kembali"
// untuk request declined. Penghapusan teman accepted, sebaliknya,
// menghapus barisnya, sehingga pasangan itu dapat saling mengirim
// permintaan baru sesudahnya.
package friends

import (
	"errors"
	"log"
	"net/http"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// Handler adalah handler domain pertemanan.
type Handler struct {
	Store store.Store
}

type createRequest struct {
	AddresseeID int64 `json:"addressee_id"`
}

// friendshipResponse adalah DTO respons pertemanan sesuai kontrak:
// hanya id, requester_id, addressee_id, status (pair_key internal
// dan timestamp tidak diekspos).
type friendshipResponse struct {
	ID          int64  `json:"id"`
	RequesterID int64  `json:"requester_id"`
	AddresseeID int64  `json:"addressee_id"`
	Status      string `json:"status"`
}

func toResponse(f *store.Friendship) friendshipResponse {
	return friendshipResponse{
		ID: f.ID, RequesterID: f.RequesterID,
		AddresseeID: f.AddresseeID, Status: f.Status,
	}
}

type requestsResponse struct {
	Requests []friendshipResponse `json:"requests"`
}

type friendsResponse struct {
	Friends []*store.PublicPlayer `json:"friends"`
}

type removedResponse struct {
	Status string `json:"status"`
}

func callerID(w http.ResponseWriter, r *http.Request) (int64, bool) {
	id := httputil.MustPlayerID(r.Context())
	if id == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return 0, false
	}
	return id, true
}

// Requests menangani /api/v1/friends/requests: POST membuat permintaan
// baru dari pemanggil, GET mendaftar permintaan masuk yang masih
// pending untuk pemanggil (addressee = pemanggil).
func (h *Handler) Requests(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodPost:
		h.createRequest(w, r)
	case http.MethodGet:
		h.listRequests(w, r)
	default:
		httputil.WriteNotFound(w)
	}
}

func (h *Handler) createRequest(w http.ResponseWriter, r *http.Request) {
	requesterID, ok := callerID(w, r)
	if !ok {
		return
	}
	var req createRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	if req.AddresseeID <= 0 {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "addressee_id harus ID pemain yang valid.")
		return
	}
	if req.AddresseeID == requesterID {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Pemain tidak dapat mengirim permintaan pertemanan ke diri sendiri.")
		return
	}
	if _, err := h.Store.GetPlayerByID(r.Context(), req.AddresseeID); errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	} else if err != nil {
		log.Printf("gagal memeriksa addressee %d: %v", req.AddresseeID, err)
		httputil.WriteInternalError(w)
		return
	}
	f, err := h.Store.CreateFriendRequest(r.Context(), requesterID, req.AddresseeID)
	if errors.Is(err, store.ErrInvalidFriendship) {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Pemain tidak dapat mengirim permintaan pertemanan ke diri sendiri.")
		return
	}
	if errors.Is(err, store.ErrDuplicateFriendRequest) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Permintaan pertemanan untuk pasangan ini sudah ada.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pemain tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membuat permintaan pertemanan: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusCreated, toResponse(f))
}

func (h *Handler) listRequests(w http.ResponseWriter, r *http.Request) {
	playerID, ok := callerID(w, r)
	if !ok {
		return
	}
	daftar, err := h.Store.ListFriendRequests(r.Context(), playerID)
	if err != nil {
		log.Printf("gagal membaca permintaan pertemanan pemain %d: %v", playerID, err)
		httputil.WriteInternalError(w)
		return
	}
	responses := make([]friendshipResponse, 0, len(daftar))
	for _, f := range daftar {
		responses = append(responses, toResponse(f))
	}
	httputil.WriteJSON(w, http.StatusOK, requestsResponse{Requests: responses})
}

// AcceptRequest menangani POST /api/v1/friends/requests/{id}/accept.
func (h *Handler) AcceptRequest(w http.ResponseWriter, r *http.Request) {
	h.tanggapi(w, r, store.FriendshipAccepted)
}

// DeclineRequest menangani POST /api/v1/friends/requests/{id}/decline.
// Baris declined dipertahankan (lihat komentar paket) sehingga
// pair_key-nya memblokir permintaan baru pasangan yang sama dengan 409.
func (h *Handler) DeclineRequest(w http.ResponseWriter, r *http.Request) {
	h.tanggapi(w, r, store.FriendshipDeclined)
}

// tanggapi menerapkan accept/decline: hanya addressee yang boleh,
// dan hanya dari status pending (selain itu 409).
func (h *Handler) tanggapi(w http.ResponseWriter, r *http.Request, statusBaru string) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	playerID, ok := callerID(w, r)
	if !ok {
		return
	}
	id, okID := httputil.ParseIDParam(r, "id")
	if !okID {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Permintaan pertemanan tidak ditemukan.")
		return
	}
	f, err := h.Store.GetFriendship(r.Context(), id)
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Permintaan pertemanan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca permintaan pertemanan %d: %v", id, err)
		httputil.WriteInternalError(w)
		return
	}
	if playerID != f.AddresseeID {
		httputil.WriteError(w, http.StatusForbidden, "forbidden", "Hanya penerima permintaan pertemanan yang dapat menanggapi permintaan ini.")
		return
	}
	hasil, err := h.Store.SetFriendshipStatus(r.Context(), id, statusBaru)
	if errors.Is(err, store.ErrInvalidFriendshipTransition) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Permintaan pertemanan sudah ditanggapi dan tidak lagi berstatus pending.")
		return
	}
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Permintaan pertemanan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal mengubah status permintaan pertemanan %d: %v", id, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, toResponse(hasil))
}

// ListFriends menangani GET /api/v1/friends: daftar teman accepted
// pemanggil sebagai profil publik (tanpa email/kredensial).
func (h *Handler) ListFriends(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	playerID, ok := callerID(w, r)
	if !ok {
		return
	}
	daftar, err := h.Store.ListFriends(r.Context(), playerID)
	if err != nil {
		log.Printf("gagal membaca daftar teman pemain %d: %v", playerID, err)
		httputil.WriteInternalError(w)
		return
	}
	publik := make([]*store.PublicPlayer, 0, len(daftar))
	for _, p := range daftar {
		publik = append(publik, store.PublicPlayerFrom(p))
	}
	httputil.WriteJSON(w, http.StatusOK, friendsResponse{Friends: publik})
}

// DeleteFriend menangani DELETE /api/v1/friends/{player_id}: menghapus
// baris friendships accepted antara pemanggil dan player_id. Bila
// tidak ada relasi accepted seperti itu (termasuk masih pending atau
// sudah declined), balasannya 404.
func (h *Handler) DeleteFriend(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		httputil.WriteNotFound(w)
		return
	}
	playerID, ok := callerID(w, r)
	if !ok {
		return
	}
	otherID, okID := httputil.ParseIDParam(r, "player_id")
	if !okID {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertemanan tidak ditemukan.")
		return
	}
	f, err := h.Store.GetFriendshipByPair(r.Context(), playerID, otherID)
	if errors.Is(err, store.ErrNotFound) || (err == nil && f.Status != store.FriendshipAccepted) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertemanan tidak ditemukan.")
		return
	}
	if err != nil {
		log.Printf("gagal membaca pertemanan pasangan %d-%d: %v", playerID, otherID, err)
		httputil.WriteInternalError(w)
		return
	}
	if err := h.Store.DeleteFriendship(r.Context(), f.ID); errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusNotFound, "not_found", "Pertemanan tidak ditemukan.")
		return
	} else if err != nil {
		log.Printf("gagal menghapus pertemanan %d: %v", f.ID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, removedResponse{Status: "removed"})
}
