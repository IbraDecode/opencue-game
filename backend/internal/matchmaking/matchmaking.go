// Package matchmaking adalah domain pencarian lawan Phase 6 OpenCue.
//
// Keterbatasan yang disengaja dan didokumentasikan jujur di sprint ini:
// antrean disimpan IN-MEMORY PER PROSES (bukan Redis). Konsekuensinya
// antrean hilang bila proses mati dan pemain pada proses/replika berbeda
// tidak dapat dipasangkan. Redis untuk antrean/sesi tetap direncanakan
// di docs/07-BACKEND.md tetapi BELUM dipakai pada sprint ini.
//
// Aturan pairing sprint ini (sederhana, tanpa jendela waktu): pemain yang
// baru bergabung dipasangkan dengan pemain yang sudah antre pada mode
// yang sama dengan selisih rating terdekat; seri dimenangkan pemain yang
// antre lebih dulu (FIFO). Bila tidak ada kandidat, pemain masuk antrean.
// Pasangan dibuatkan tepat satu record match (status pending) dan kedua
// pemain mengingat match_id tersebut sampai mereka memanggil
// DELETE /matchmaking/queue (match record-nya sendiri tetap ada dan
// tetap dapat diselesaikan lewat POST /matches/{id}/result).
package matchmaking

import (
	"context"
	"errors"
	"log"
	"net/http"
	"sync"
	"time"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// entry adalah satu pemain dalam antrean tunggu.
type entry struct {
	playerID   int64
	rating     int // rating saat bergabung (snapshot untuk pencocokan)
	enqueuedAt time.Time
}

// StatusResponse adalah bentuk respons queue/status sesuai kontrak API.
type StatusResponse struct {
	Status   string `json:"status"` // queued | matched
	MatchID  *int64 `json:"match_id"`
	Position int    `json:"position"` // 1-based antrean mode ini; 0 bila matched/tidak antre
}

// Matchmaker adalah layanan antrean matchmaking per proses.
type Matchmaker struct {
	store store.Store

	mu      sync.Mutex
	waiting map[string][]entry // antrean per mode
	matched map[int64]int64    // playerID -> matchID hasil pairing
}

// NewMatchmaker membuat Matchmaker dengan store untuk pembuatan match.
func NewMatchmaker(st store.Store) *Matchmaker {
	return &Matchmaker{
		store:   st,
		waiting: make(map[string][]entry),
		matched: make(map[int64]int64),
	}
}

// cariAntreanLocked mencari pemain pada antrean mode apa pun.
// Mengembalikan mode, indeks (0-based), dan true bila ditemukan.
func (m *Matchmaker) cariAntreanLocked(playerID int64) (string, int, bool) {
	for mode, antrean := range m.waiting {
		for i, e := range antrean {
			if e.playerID == playerID {
				return mode, i, true
			}
		}
	}
	return "", -1, false
}

// cabutAntrianLocked menghapus pemain dari antrean mode yang diberikan.
func (m *Matchmaker) cabutAntrianLocked(mode string, idx int) {
	antrean := m.waiting[mode]
	m.waiting[mode] = append(antrean[:idx], antrean[idx+1:]...)
}

// statusMatchedLocked memeriksa penunjuk matched pemain. Penunjuk dibersihkan
// bila match sudah finished atau sudah tidak ada, agar pemain dapat antre
// lagi untuk match berikutnya. Mengembalikan (matchID, true, nil) bila masih
// sah, (0, false, nil) bila tidak ada penunjuk sah, dan error untuk kegagalan
// store lain (penunjuk tidak dihapus berdasarkan tebakan).
func (m *Matchmaker) statusMatchedLocked(ctx context.Context, playerID int64) (int64, bool, error) {
	matchID, ok := m.matched[playerID]
	if !ok {
		return 0, false, nil
	}
	match, err := m.store.GetMatch(ctx, matchID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			delete(m.matched, playerID)
			return 0, false, nil
		}
		return 0, false, err
	}
	if match.Status == store.StatusFinished {
		delete(m.matched, playerID)
		return 0, false, nil
	}
	return matchID, true, nil
}

// Join menggabungkan pemain ke antrean mode, atau langsung memasangkannya.
// Idempoten: pemain yang sudah antre/matched menerima statusnya saat ini
// tanpa antrean ganda dan tanpa match kedua.
func (m *Matchmaker) Join(ctx context.Context, player *store.Player, mode string) (StatusResponse, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	matchID, terpasangkan, err := m.statusMatchedLocked(ctx, player.ID)
	if err != nil {
		return StatusResponse{}, err
	}
	if terpasangkan {
		return matchedResponse(matchID), nil
	}
	if posisi, ok := m.posisiAntreanLocked(player.ID); ok {
		return StatusResponse{Status: "queued", MatchID: nil, Position: posisi}, nil
	}

	antrean := m.waiting[mode]
	bestIdx := -1
	bestDiff := int(^uint(0) >> 1) // MaxInt
	for i, e := range antrean {
		if e.playerID == player.ID {
			continue
		}
		diff := e.rating - player.Rating
		if diff < 0 {
			diff = -diff
		}
		// Strict < : seri selisih dipertahankan kandidat FIFO terawal.
		if diff < bestDiff {
			bestDiff = diff
			bestIdx = i
		}
	}

	if bestIdx >= 0 {
		lawan := antrean[bestIdx]
		match, err := m.store.CreateMatch(ctx, &store.Match{
			Mode:      mode,
			Player1ID: lawan.playerID, // yang antre lebih dulu menjadi player1
			Player2ID: player.ID,
			Status:    store.StatusPending,
		})
		if err != nil {
			return StatusResponse{}, err
		}
		m.cabutAntrianLocked(mode, bestIdx)
		m.matched[lawan.playerID] = match.ID
		m.matched[player.ID] = match.ID
		return matchedResponse(match.ID), nil
	}

	m.waiting[mode] = append(antrean, entry{
		playerID:   player.ID,
		rating:     player.Rating,
		enqueuedAt: time.Now(),
	})
	return StatusResponse{Status: "queued", MatchID: nil, Position: len(m.waiting[mode])}, nil
}

// Status mengembalikan status antrean/pairing saat ini untuk satu pemain.
// Pemain yang tidak sedang antre maupun matched menerima
// {"status":"queued","match_id":null,"position":0}; position 0 berarti
// tidak ada posisi antrean aktif.
func (m *Matchmaker) Status(ctx context.Context, playerID int64) (StatusResponse, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	matchID, terpasangkan, err := m.statusMatchedLocked(ctx, playerID)
	if err != nil {
		return StatusResponse{}, err
	}
	if terpasangkan {
		return matchedResponse(matchID), nil
	}
	if posisi, ok := m.posisiAntreanLocked(playerID); ok {
		return StatusResponse{Status: "queued", MatchID: nil, Position: posisi}, nil
	}
	return StatusResponse{Status: "queued", MatchID: nil, Position: 0}, nil
}

// Leave menghapus pemain dari antrean tunggu dan membersihkan penunjuk
// matched-nya sebagai tanda acknowledgement. Record match yang sudah
// dibuat tetap ada (pending) dan tidak disentuh.
func (m *Matchmaker) Leave(playerID int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if mode, idx, ok := m.cariAntreanLocked(playerID); ok {
		m.cabutAntrianLocked(mode, idx)
	}
	delete(m.matched, playerID)
}

func (m *Matchmaker) posisiAntreanLocked(playerID int64) (int, bool) {
	for _, antrean := range m.waiting {
		for i, e := range antrean {
			if e.playerID == playerID {
				return i + 1, true
			}
		}
	}
	return 0, false
}

func matchedResponse(matchID int64) StatusResponse {
	id := matchID
	return StatusResponse{Status: "matched", MatchID: &id, Position: 0}
}

// Handler adalah handler HTTP domain matchmaking.
type Handler struct {
	Service *Matchmaker
}

type queueRequest struct {
	Mode string `json:"mode"`
}

type leftResponse struct {
	Status string `json:"status"`
}

// Queue menangani /api/v1/matchmaking/queue: POST bergabung, DELETE keluar.
func (h *Handler) Queue(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodPost:
		player, ok := httputil.PlayerFromContext(r.Context())
		if !ok {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
			return
		}
		var req queueRequest
		if err := httputil.DecodeJSON(r, &req); err != nil {
			httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
			return
		}
		if req.Mode != store.ModeRanked && req.Mode != store.ModeCasual {
			httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Mode harus 'ranked' atau 'casual'.")
			return
		}
		resp, err := h.Service.Join(r.Context(), player, req.Mode)
		if err != nil {
			log.Printf("gagal memproses antrean matchmaking pemain %d: %v", player.ID, err)
			httputil.WriteInternalError(w)
			return
		}
		httputil.WriteJSON(w, http.StatusOK, resp)
	case http.MethodDelete:
		playerID := httputil.MustPlayerID(r.Context())
		if playerID == 0 {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
			return
		}
		h.Service.Leave(playerID)
		httputil.WriteJSON(w, http.StatusOK, leftResponse{Status: "left"})
	default:
		httputil.WriteNotFound(w)
	}
}

// Status menangani GET /api/v1/matchmaking/status.
func (h *Handler) StatusHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	playerID := httputil.MustPlayerID(r.Context())
	if playerID == 0 {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
		return
	}
	resp, err := h.Service.Status(r.Context(), playerID)
	if err != nil {
		log.Printf("gagal membaca status matchmaking pemain %d: %v", playerID, err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, resp)
}
