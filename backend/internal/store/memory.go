package store

import (
	"context"
	"sort"
	"sync"
	"time"
)

// MemoryStore adalah implementasi Store in-memory per proses.
//
// Dipakai bila DATABASE_URL kosong (pengembangan lokal/tes handler) dan
// untuk tes unit. Data hilang saat proses mati — startup main.go mencatat
// peringatan keras untuk keadaan ini. Seluruh operasi dilindungi satu
// mutex; FinishMatch mengambil lock tulis penuh sehingga semantik
// atomiknya sama dengan transaksi Postgres.
type MemoryStore struct {
	mu               sync.RWMutex
	players          map[int64]*Player
	byEmail          map[string]int64
	byUsername       map[string]int64
	matches          map[int64]*Match
	assignments      map[int64]*Assignment
	history          []*RankingHistory
	friendships      map[int64]*Friendship
	byPairKey        map[string]int64
	nextPlayerID     int64
	nextMatchID      int64
	nextHistoryID    int64
	nextFriendshipID int64
}

// NewMemoryStore membuat MemoryStore kosong.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		players:          make(map[int64]*Player),
		byEmail:          make(map[string]int64),
		byUsername:       make(map[string]int64),
		matches:          make(map[int64]*Match),
		assignments:      make(map[int64]*Assignment),
		friendships:      make(map[int64]*Friendship),
		byPairKey:        make(map[string]int64),
		nextPlayerID:     1,
		nextMatchID:      1,
		nextHistoryID:    1,
		nextFriendshipID: 1,
	}
}

func (s *MemoryStore) CreatePlayer(ctx context.Context, player *Player) (*Player, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if _, exists := s.byEmail[player.Email]; exists {
		return nil, ErrDuplicateEmail
	}
	if _, exists := s.byUsername[player.Username]; exists {
		return nil, ErrDuplicateUsername
	}

	baru := copyPlayer(player)
	baru.ID = s.nextPlayerID
	s.nextPlayerID++
	if baru.Rating == 0 {
		baru.Rating = RatingAwal
	}
	baru.CreatedAt = time.Now().UTC()
	s.players[baru.ID] = baru
	s.byEmail[baru.Email] = baru.ID
	s.byUsername[baru.Username] = baru.ID
	return copyPlayer(baru), nil
}

func (s *MemoryStore) GetPlayerByID(ctx context.Context, id int64) (*Player, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	p, ok := s.players[id]
	if !ok {
		return nil, ErrNotFound
	}
	return copyPlayer(p), nil
}

func (s *MemoryStore) GetPlayerByEmail(ctx context.Context, email string) (*Player, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	id, ok := s.byEmail[email]
	if !ok {
		return nil, ErrNotFound
	}
	return copyPlayer(s.players[id]), nil
}

func (s *MemoryStore) UpdateDisplayName(ctx context.Context, id int64, displayName string) (*Player, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	p, ok := s.players[id]
	if !ok {
		return nil, ErrNotFound
	}
	p.DisplayName = displayName
	return copyPlayer(p), nil
}

func (s *MemoryStore) TopPlayers(ctx context.Context, limit int) ([]*Player, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	daftar := make([]*Player, 0, len(s.players))
	for _, p := range s.players {
		daftar = append(daftar, copyPlayer(p))
	}
	sort.Slice(daftar, func(i, j int) bool {
		if daftar[i].Rating != daftar[j].Rating {
			return daftar[i].Rating > daftar[j].Rating
		}
		if daftar[i].Wins != daftar[j].Wins {
			return daftar[i].Wins > daftar[j].Wins
		}
		return daftar[i].ID < daftar[j].ID
	})
	if limit = clampLimit(limit); len(daftar) > limit {
		daftar = daftar[:limit]
	}
	return daftar, nil
}

func (s *MemoryStore) CreateMatch(ctx context.Context, match *Match) (*Match, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.players[match.Player1ID]; !ok {
		return nil, ErrNotFound
	}
	if _, ok := s.players[match.Player2ID]; !ok {
		return nil, ErrNotFound
	}
	baru := copyMatch(match)
	baru.ID = s.nextMatchID
	s.nextMatchID++
	if baru.Status == "" {
		baru.Status = StatusPending
	}
	baru.WinnerID = nil
	baru.ReportedWinnerID = nil
	baru.ReportedByID = nil
	if baru.ResultSource == "" {
		baru.ResultSource = ResultSourceParticipants
	}
	if baru.VerificationStatus == "" {
		baru.VerificationStatus = VerificationStatusUnverified
	}
	baru.ServerWinnerID = nil
	baru.ReplayHash = nil
	baru.ReplaySignature = nil
	baru.ConfigVersion = nil
	baru.ReplayJSON = nil
	baru.EloChanges = nil
	baru.FinishedAt = nil
	baru.CreatedAt = time.Now().UTC()
	s.matches[baru.ID] = baru
	return copyMatch(baru), nil
}

func (s *MemoryStore) GetMatch(ctx context.Context, id int64) (*Match, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	m, ok := s.matches[id]
	if !ok {
		return nil, ErrNotFound
	}
	return copyMatch(m), nil
}

func (s *MemoryStore) ListMatchesByPlayer(ctx context.Context, playerID int64) ([]*Match, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	daftar := make([]*Match, 0)
	for _, m := range s.matches {
		if m.Player1ID == playerID || m.Player2ID == playerID {
			daftar = append(daftar, copyMatch(m))
		}
	}
	sort.Slice(daftar, func(i, j int) bool {
		if !daftar[i].CreatedAt.Equal(daftar[j].CreatedAt) {
			return daftar[i].CreatedAt.After(daftar[j].CreatedAt)
		}
		return daftar[i].ID > daftar[j].ID
	})
	if len(daftar) > 50 {
		daftar = daftar[:50]
	}
	return daftar, nil
}

func (s *MemoryStore) FinishMatch(ctx context.Context, matchID, winnerID int64) (*Match, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	m, ok := s.matches[matchID]
	if !ok {
		return nil, ErrNotFound
	}
	if m.Status == StatusPendingVerification || m.Status == StatusRejectedVerification {
		return nil, ErrVerificationPending
	}
	if m.Status == StatusFinished {
		return nil, ErrMatchFinished
	}
	if err := validasiWinner(m, winnerID); err != nil {
		return nil, err
	}
	return s.selesaikanMatchLocked(m, winnerID, ResultSourceParticipants, nil, nil, nil, 0, VerificationStatusParticipantConfirmed, nil)
}

// FinishMatchFromServer MEREKAM hasil jalur server pertandingan
// (fase pertama dua fase, lihat Store): dari status pending saja,
// ia menyetel pending_verification beserta sumber dedicated_server,
// winner_id (nil untuk seri), server_winner_id, dan bukti replay
// dalam kunci/mutex yang sama — tanpa Elo/statistik/riwayat.
// Match yang dikembalikan selalu membawa EloChanges nil.
func (s *MemoryStore) FinishMatchFromServer(ctx context.Context, matchID, winnerID int64, replayHash, replaySignature, replayJSON string, configVersion int) (*Match, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	m, ok := s.matches[matchID]
	if !ok {
		return nil, ErrNotFound
	}
	if m.Status != StatusPending {
		return nil, ErrMatchFinished
	}
	if err := validasiWinner(m, winnerID); err != nil {
		return nil, err
	}
	nowWinner := winnerID
	m.ServerWinnerID = &nowWinner
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		w := winnerID
		m.WinnerID = &w
	}
	m.Status = StatusPendingVerification
	m.VerificationStatus = VerificationStatusPendingVerification
	m.ResultSource = ResultSourceDedicatedServer
	if replayHash != "" {
		h := replayHash
		m.ReplayHash = &h
	} else {
		m.ReplayHash = nil
	}
	if replaySignature != "" {
		t := replaySignature
		m.ReplaySignature = &t
	} else {
		m.ReplaySignature = nil
	}
	if replayJSON != "" {
		r := replayJSON
		m.ReplayJSON = &r
	} else {
		m.ReplayJSON = nil
	}
	if configVersion > 0 {
		v := configVersion
		m.ConfigVersion = &v
	} else {
		m.ConfigVersion = nil
	}
	m.FinishedAt = nil
	m.EloChanges = nil
	return copyMatch(m), nil
}

// ApplyServerVerification menerapkan keputusan verifikator atas hasil
// server yang direkam FinishMatchFromServer (fase kedua, lihat
// Store): hanya dari pending_verification. Penolakan menandai
// rejected_verification tanpa pernah menyentuh Elo; persetujuan
// menerapkan penyelesaian yang sama persis seperti FinishMatch lama
// memakai winner dari server_winner_id (0 = seri).
func (s *MemoryStore) ApplyServerVerification(ctx context.Context, matchID int64, verified bool) (*Match, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	m, ok := s.matches[matchID]
	if !ok {
		return nil, ErrNotFound
	}
	if m.Status != StatusPendingVerification {
		return nil, ErrVerificationNotPending
	}
	if !verified {
		m.Status = StatusRejectedVerification
		m.VerificationStatus = VerificationStatusRejected
		return copyMatch(m), nil
	}
	// Winner dilaporkan server ada di ServerWinnerID (0 = seri);
	// WinnerID kolom publik nil untuk seri sehingga tidak dapat
	// membedakan seri dari belum ada pemenang. Fallback WinnerID
	// hanya untuk ketahanan baris lama tanpa server_winner_id.
	winnerID := int64(0)
	if m.ServerWinnerID != nil {
		winnerID = *m.ServerWinnerID
	} else if m.WinnerID != nil {
		winnerID = *m.WinnerID
	}
	if err := validasiWinner(m, winnerID); err != nil {
		return nil, err
	}
	configVersion := 0
	if m.ConfigVersion != nil {
		configVersion = *m.ConfigVersion
	}
	// Bukti replay yang tersimpan diteruskan apa adanya agar
	// selesaikanMatchLocked menyimpannya kembali persis sama.
	return s.selesaikanMatchLocked(m, winnerID, ResultSourceDedicatedServer, m.ReplayHash, m.ReplaySignature, m.ReplayJSON, configVersion, VerificationStatusVerified, &winnerID)
}

// CreateOrGetAssignment membuat assignment baru bila belum ada (lihat
// Store). Seluruh pemeriksaan dan pembuatan terjadi dalam satu kunci
// tulis sehingga panggilan konkuren menghasilkan assignment yang sama.
func (s *MemoryStore) CreateOrGetAssignment(ctx context.Context, matchID int64) (*Assignment, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	m, ok := s.matches[matchID]
	if !ok {
		return nil, ErrNotFound
	}
	if m.Status == StatusFinished {
		return nil, ErrMatchFinished
	}
	if ada, ok := s.assignments[matchID]; ok {
		return copyAssignment(ada), nil
	}
	token1, err := buatTokenAssignment()
	if err != nil {
		return nil, err
	}
	token2, err := buatTokenAssignment()
	if err != nil {
		return nil, err
	}
	for token2 == token1 {
		token2, err = buatTokenAssignment()
		if err != nil {
			return nil, err
		}
	}
	now := time.Now().UTC()
	baru := &Assignment{
		MatchID:          m.ID,
		Player1ID:        m.Player1ID,
		Player2ID:        m.Player2ID,
		Mode:             m.Mode,
		JoinTokenPlayer1: token1,
		JoinTokenPlayer2: token2,
		ExpiresAt:        now.Add(DurasiBerlakuAssignment),
		CreatedAt:        now,
	}
	s.assignments[matchID] = baru
	return copyAssignment(baru), nil
}

// GetAssignment mengambil assignment berdasarkan match ID (lihat Store).
func (s *MemoryStore) GetAssignment(ctx context.Context, matchID int64) (*Assignment, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	a, ok := s.assignments[matchID]
	if !ok {
		return nil, ErrNotFound
	}
	return copyAssignment(a), nil
}

// selesaikanMatchLocked menerapkan penyelesaian satu match. Pemanggil
// wajib sudah memegang s.mu dan sudah memvalidasi status/winner.
// replayHash/replaySignature/replayJSON nil atau string kosong disimpan
// sebagai nil (JSON null); configVersion <= 0 disimpan sebagai nil.
// verificationStatus kosong berarti participant_confirmed (jalur
// peserta); serverWinnerID nil membersihkan winner internal server,
// non-nil menyimpannya (jalur verifikasi dedicated server).
func (s *MemoryStore) selesaikanMatchLocked(m *Match, winnerID int64, resultSource string, replayHash, replaySignature, replayJSON *string, configVersion int, verificationStatus string, serverWinnerID *int64) (*Match, error) {
	p1, ok1 := s.players[m.Player1ID]
	p2, ok2 := s.players[m.Player2ID]
	if !ok1 || !ok2 {
		return nil, ErrNotFound
	}

	h1, h2, eloChanges := hitungHasil(p1, p2, m.Mode, winnerID)
	ratingSebelum1, ratingSebelum2 := p1.Rating, p2.Rating
	p1.Rating, p1.Wins, p1.Losses, p1.Draws = h1.Rating, h1.Wins, h1.Losses, h1.Draws
	p2.Rating, p2.Wins, p2.Losses, p2.Draws = h2.Rating, h2.Wins, h2.Losses, h2.Draws

	if m.Mode == ModeRanked {
		for _, entri := range []struct {
			playerID int64
			sebelum  int
			sesudah  int
			delta    int
		}{
			{m.Player1ID, ratingSebelum1, h1.Rating, eloChanges[m.Player1ID]},
			{m.Player2ID, ratingSebelum2, h2.Rating, eloChanges[m.Player2ID]},
		} {
			s.history = append(s.history, &RankingHistory{
				ID:           s.nextHistoryID,
				MatchID:      m.ID,
				PlayerID:     entri.playerID,
				RatingBefore: entri.sebelum,
				RatingAfter:  entri.sesudah,
				Delta:        entri.delta,
				CreatedAt:    time.Now().UTC(),
			})
			s.nextHistoryID++
		}
	}

	now := time.Now().UTC()
	m.Status = StatusFinished
	m.FinishedAt = &now
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		w := winnerID
		m.WinnerID = &w
	}
	if resultSource == "" {
		resultSource = ResultSourceParticipants
	}
	m.ResultSource = resultSource
	if verificationStatus == "" {
		verificationStatus = VerificationStatusParticipantConfirmed
	}
	m.VerificationStatus = verificationStatus
	if serverWinnerID != nil {
		w := *serverWinnerID
		m.ServerWinnerID = &w
	} else {
		m.ServerWinnerID = nil
	}
	if replayHash != nil && *replayHash != "" {
		h := *replayHash
		m.ReplayHash = &h
	} else {
		m.ReplayHash = nil
	}
	if replaySignature != nil && *replaySignature != "" {
		t := *replaySignature
		m.ReplaySignature = &t
	} else {
		m.ReplaySignature = nil
	}
	if replayJSON != nil && *replayJSON != "" {
		r := *replayJSON
		m.ReplayJSON = &r
	} else {
		m.ReplayJSON = nil
	}
	if configVersion > 0 {
		v := configVersion
		m.ConfigVersion = &v
	} else {
		m.ConfigVersion = nil
	}

	hasil := copyMatch(m)
	hasil.EloChanges = eloChanges
	return hasil, nil
}

// ReportResult menerapkan konfirmasi dua pihak (lihat Store): laporan
// pertama disimpan saja, laporan kedua peserta lain dengan winner sama
// menyelesaikan match dengan logika yang sama persis seperti
// FinishMatch di bawah kunci yang sama.
func (s *MemoryStore) ReportResult(ctx context.Context, matchID, reporterID, winnerID int64) (*Match, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	m, ok := s.matches[matchID]
	if !ok {
		return nil, false, ErrNotFound
	}
	if m.Status == StatusPendingVerification || m.Status == StatusRejectedVerification {
		return nil, false, ErrVerificationPending
	}
	if m.Status == StatusFinished {
		return nil, false, ErrMatchFinished
	}
	if reporterID != m.Player1ID && reporterID != m.Player2ID {
		return nil, false, ErrNotParticipant
	}
	if err := validasiWinner(m, winnerID); err != nil {
		return nil, false, err
	}
	if m.ReportedByID == nil {
		w := winnerID
		r := reporterID
		m.ReportedWinnerID = &w
		m.ReportedByID = &r
		return copyMatch(m), false, nil
	}
	if *m.ReportedByID == reporterID {
		if *m.ReportedWinnerID == winnerID {
			return copyMatch(m), false, nil
		}
		return nil, false, ErrReportConflict
	}
	if winnerID != *m.ReportedWinnerID {
		return nil, false, ErrReportConflict
	}

	// Konfirmasi kedua: terapkan penyelesaian yang sama seperti
	// FinishMatch (duplikasi sengaja kecil agar jalur lama utuh).
	p1, ok1 := s.players[m.Player1ID]
	p2, ok2 := s.players[m.Player2ID]
	if !ok1 || !ok2 {
		return nil, false, ErrNotFound
	}
	h1, h2, eloChanges := hitungHasil(p1, p2, m.Mode, winnerID)
	ratingSebelum1, ratingSebelum2 := p1.Rating, p2.Rating
	p1.Rating, p1.Wins, p1.Losses, p1.Draws = h1.Rating, h1.Wins, h1.Losses, h1.Draws
	p2.Rating, p2.Wins, p2.Losses, p2.Draws = h2.Rating, h2.Wins, h2.Losses, h2.Draws
	if m.Mode == ModeRanked {
		for _, entri := range []struct {
			playerID int64
			sebelum  int
			sesudah  int
			delta    int
		}{
			{m.Player1ID, ratingSebelum1, h1.Rating, eloChanges[m.Player1ID]},
			{m.Player2ID, ratingSebelum2, h2.Rating, eloChanges[m.Player2ID]},
		} {
			s.history = append(s.history, &RankingHistory{
				ID:           s.nextHistoryID,
				MatchID:      m.ID,
				PlayerID:     entri.playerID,
				RatingBefore: entri.sebelum,
				RatingAfter:  entri.sesudah,
				Delta:        entri.delta,
				CreatedAt:    time.Now().UTC(),
			})
			s.nextHistoryID++
		}
	}
	now := time.Now().UTC()
	m.Status = StatusFinished
	m.FinishedAt = &now
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		w := winnerID
		m.WinnerID = &w
	}
	m.ResultSource = ResultSourceParticipants
	m.VerificationStatus = VerificationStatusParticipantConfirmed
	m.ServerWinnerID = nil
	m.ReplayHash = nil
	m.ReplaySignature = nil
	m.ConfigVersion = nil
	m.ReplayJSON = nil
	hasil := copyMatch(m)
	hasil.EloChanges = eloChanges
	return hasil, true, nil
}

func (s *MemoryStore) CreateFriendRequest(ctx context.Context, requesterID, addresseeID int64) (*Friendship, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if requesterID == addresseeID {
		return nil, ErrInvalidFriendship
	}
	if _, ok := s.players[requesterID]; !ok {
		return nil, ErrNotFound
	}
	if _, ok := s.players[addresseeID]; !ok {
		return nil, ErrNotFound
	}
	kunci := pairKey(requesterID, addresseeID)
	if _, ada := s.byPairKey[kunci]; ada {
		return nil, ErrDuplicateFriendRequest
	}
	now := time.Now().UTC()
	baru := &Friendship{
		ID:          s.nextFriendshipID,
		RequesterID: requesterID,
		AddresseeID: addresseeID,
		Status:      FriendshipPending,
		PairKey:     kunci,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	s.nextFriendshipID++
	s.friendships[baru.ID] = baru
	s.byPairKey[kunci] = baru.ID
	return copyFriendship(baru), nil
}

func (s *MemoryStore) GetFriendship(ctx context.Context, id int64) (*Friendship, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	f, ok := s.friendships[id]
	if !ok {
		return nil, ErrNotFound
	}
	return copyFriendship(f), nil
}

func (s *MemoryStore) GetFriendshipByPair(ctx context.Context, playerA, playerB int64) (*Friendship, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	id, ok := s.byPairKey[pairKey(playerA, playerB)]
	if !ok {
		return nil, ErrNotFound
	}
	return copyFriendship(s.friendships[id]), nil
}

func (s *MemoryStore) SetFriendshipStatus(ctx context.Context, id int64, status string) (*Friendship, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	f, ok := s.friendships[id]
	if !ok {
		return nil, ErrNotFound
	}
	if err := validasiTransisiFriendship(f.Status, status); err != nil {
		return nil, err
	}
	f.Status = status
	f.UpdatedAt = time.Now().UTC()
	return copyFriendship(f), nil
}

func (s *MemoryStore) ListFriendRequests(ctx context.Context, playerID int64) ([]*Friendship, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	daftar := make([]*Friendship, 0)
	for _, f := range s.friendships {
		if f.AddresseeID == playerID && f.Status == FriendshipPending {
			daftar = append(daftar, copyFriendship(f))
		}
	}
	sort.Slice(daftar, func(i, j int) bool { return daftar[i].ID < daftar[j].ID })
	return daftar, nil
}

func (s *MemoryStore) ListFriends(ctx context.Context, playerID int64) ([]*Player, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	baris := make([]*Friendship, 0)
	for _, f := range s.friendships {
		if f.Status == FriendshipAccepted && (f.RequesterID == playerID || f.AddresseeID == playerID) {
			baris = append(baris, f)
		}
	}
	sort.Slice(baris, func(i, j int) bool { return baris[i].ID < baris[j].ID })
	daftar := make([]*Player, 0, len(baris))
	for _, f := range baris {
		lawanID := f.AddresseeID
		if lawanID == playerID {
			lawanID = f.RequesterID
		}
		if p, ok := s.players[lawanID]; ok {
			daftar = append(daftar, copyPlayer(p))
		}
	}
	return daftar, nil
}

func (s *MemoryStore) DeleteFriendship(ctx context.Context, id int64) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	f, ok := s.friendships[id]
	if !ok {
		return ErrNotFound
	}
	delete(s.byPairKey, f.PairKey)
	delete(s.friendships, id)
	return nil
}

func (s *MemoryStore) InsertRankingHistory(ctx context.Context, h *RankingHistory) (*RankingHistory, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	baru := copyHistory(h)
	baru.ID = s.nextHistoryID
	s.nextHistoryID++
	if baru.CreatedAt.IsZero() {
		baru.CreatedAt = time.Now().UTC()
	}
	s.history = append(s.history, baru)
	return copyHistory(baru), nil
}

func (s *MemoryStore) RankingHistoryByPlayer(ctx context.Context, playerID int64) ([]*RankingHistory, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	daftar := make([]*RankingHistory, 0)
	for _, h := range s.history {
		if h.PlayerID == playerID {
			daftar = append(daftar, copyHistory(h))
		}
	}
	sort.Slice(daftar, func(i, j int) bool {
		if !daftar[i].CreatedAt.Equal(daftar[j].CreatedAt) {
			return daftar[i].CreatedAt.After(daftar[j].CreatedAt)
		}
		return daftar[i].ID > daftar[j].ID
	})
	return daftar, nil
}

// Ping pada store memori selalu berhasil (tidak ada dependensi eksternal).
func (s *MemoryStore) Ping(ctx context.Context) error { return nil }

// Close pada store memori tidak melakukan apa-apa.
func (s *MemoryStore) Close() error { return nil }
