// Package store adalah lapisan penyimpanan domain backend OpenCue.
//
// Interface Store memisahkan logika domain dari PostgreSQL maupun
// penyimpanan memori proses: handler hanya berbicara dengan interface
// ini. Ada dua implementasi:
//
//   - MemoryStore: data in-memory per proses (pengembangan/tes tanpa DB).
//   - PostgresStore: database/sql dengan driver stdlib pgx; semua query
//     terparameterisasi ($1, $2, ...), tanpa interpolasi string SQL.
//
// FinishMatch adalah operasi transaksional pada kedua implementasi:
// penguncian baris pemain, perubahan rating (khusus ranked, memakai
// internal/ranking), statistik menang/kalah/seri, baris ranking_history
// (ranked), dan penyelesaian match terjadi secara atomik, sehingga
// pemanggilan kedua atas match yang sama selalu ditolak sebagai selesai.
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"opencue/backend/internal/ranking"
)

// RatingAwal adalah rating pemain baru.
const RatingAwal = 1000

// DurasiBerlakuAssignment adalah masa berlaku token join pada assignment
// match (keputusan prototipe loopback: satu jam sejak assignment dibuat).
// Token kedaluwarsa tidak divalidasi ulang oleh backend pada sprint ini;
// field expires_at dicatat agar dedicated server/klien dapat menampilkannya.
const DurasiBerlakuAssignment = time.Hour

// Mode permainan yang valid.
const (
	ModeRanked = "ranked"
	ModeCasual = "casual"
)

// Status match yang valid. pending_verification adalah hasil yang
// sudah dilaporkan dedicated server tetapi Elo/statistiknya BELUM
// diterapkan (menunggu ApplyServerVerification); rejected_verification
// adalah hasil server yang ditolak verifikator sehingga Elo tidak
// pernah diterapkan.
const (
	StatusPending              = "pending"
	StatusFinished             = "finished"
	StatusPendingVerification  = "pending_verification"
	StatusRejectedVerification = "rejected_verification"
)

// Nilai verification_status yang valid (terpisah dari status match):
// unverified untuk match baru/jalur peserta yang belum selesai,
// pending_verification selama hasil dedicated server menunggu
// verifikasi, verified sesudah ApplyServerVerification(true),
// rejected sesudah ApplyServerVerification(false), dan
// participant_confirmed untuk penyelesaian lewat jalur peserta
// (FinishMatch langsung maupun konfirmasi ReportResult).
const (
	VerificationStatusUnverified           = "unverified"
	VerificationStatusPendingVerification  = "pending_verification"
	VerificationStatusVerified             = "verified"
	VerificationStatusRejected             = "rejected"
	VerificationStatusParticipantConfirmed = "participant_confirmed"
)

// Sumber hasil match yang valid. Jalur peserta biasa memakai
// "participants" (default kolom); hasil yang dikirim dedicated server
// Godot lewat endpoint internal memakai "dedicated_server".
const (
	ResultSourceParticipants    = "participants"
	ResultSourceDedicatedServer = "dedicated_server"
)

// Status pertemanan yang valid. Transisi yang sah hanya
// pending -> accepted atau pending -> declined (divalidasi store/handler).
const (
	FriendshipPending  = "pending"
	FriendshipAccepted = "accepted"
	FriendshipDeclined = "declined"
)

// Kesalahan semantik store. Handler memetakan kesalahan ini menjadi
// status HTTP; kesalahan lain diperlakukan sebagai internal_error.
var (
	// ErrNotFound berarti entitas yang diminta tidak ada.
	ErrNotFound = errors.New("tidak ditemukan")
	// ErrDuplicateEmail berarti email sudah dipakai pemain lain.
	ErrDuplicateEmail = errors.New("email sudah digunakan")
	// ErrDuplicateUsername berarti username sudah dipakai pemain lain.
	ErrDuplicateUsername = errors.New("username sudah digunakan")
	// ErrDuplicatePlayer adalah duplikat generik (kendala unik lain).
	ErrDuplicatePlayer = errors.New("email atau username sudah digunakan")
	// ErrMatchFinished berarti match sudah selesai dan tidak dapat
	// dilaporkan hasilnya dua kali.
	ErrMatchFinished = errors.New("pertandingan sudah selesai")
	// ErrVerificationNotPending berarti ApplyServerVerification
	// dipanggil pada match yang statusnya bukan pending_verification.
	ErrVerificationNotPending = errors.New("pertandingan tidak sedang menunggu verifikasi")
	// ErrVerificationPending berarti jalur peserta mencoba melaporkan
	// hasil pada match yang hasil dedicated server-nya masih menunggu
	// verifikasi replay (pending_verification) atau sudah ditolak
	// verifikator (rejected_verification).
	ErrVerificationPending = errors.New("hasil server menunggu verifikasi replay")
	// ErrInvalidWinner berarti winner_id bukan salah satu peserta
	// (dan bukan 0 untuk seri).
	ErrInvalidWinner = errors.New("winner harus salah satu peserta atau 0 untuk seri")
	// ErrNotParticipant berarti pelapor hasil bukan peserta match.
	ErrNotParticipant = errors.New("pelapor hasil bukan peserta pertandingan")
	// ErrReportConflict berarti laporan hasil kedua peserta berbeda.
	ErrReportConflict = errors.New("laporan hasil kedua peserta berbeda")
	// ErrInvalidFriendship berarti permintaan pertemanan tidak sah,
	// misalnya requester dan addressee adalah pemain yang sama.
	ErrInvalidFriendship = errors.New("permintaan pertemanan tidak valid")
	// ErrDuplicateFriendRequest berarti sudah ada baris friendships untuk
	// pasangan pemain yang sama (pair_key unik), termasuk baris yang
	// sudah declined — baris declined dipertahankan agar pair_key-nya
	// memblokir permintaan baru pasangan yang sama (anti-spam).
	ErrDuplicateFriendRequest = errors.New("permintaan pertemanan sudah ada")
	// ErrInvalidFriendshipTransition berarti transisi status pertemanan
	// tidak sah: hanya pending -> accepted|declined yang diperbolehkan.
	ErrInvalidFriendshipTransition = errors.New("transisi status pertemanan tidak valid")
)

// Player adalah satu akun pemain. PasswordHash tidak pernah diserialisasi
// ke JSON (json:"-"). CreatedAt hanya untuk internal/integrasi.
type Player struct {
	ID           int64     `json:"id"`
	Username     string    `json:"username"`
	Email        string    `json:"email"`
	DisplayName  string    `json:"display_name"`
	PasswordHash string    `json:"-"`
	Rating       int       `json:"rating"`
	Wins         int       `json:"wins"`
	Losses       int       `json:"losses"`
	Draws        int       `json:"draws"`
	CreatedAt    time.Time `json:"-"`
}

// Match adalah satu pertandingan. WinnerID nil berarti belum ada pemenang
// (masih pending) atau hasil seri. ReportedWinnerID/ReportedByID mencatat
// laporan hasil peserta pertama (konfirmasi dua pihak sebelum Elo
// diterapkan — lihat ReportResult). EloChanges diisi hanya pada respons
// FinishMatch untuk mode ranked (peta ID pemain -> delta); pada tempat
// lain nil sehingga terserialisasi sebagai null sesuai kontrak.
// ResultSource mencatat asal hasil: "participants" untuk jalur peserta
// biasa, "dedicated_server" untuk hasil dari server pertandingan.
// VerificationStatus adalah keadaan verifikasi hasil (unverified,
// pending_verification, verified, rejected, participant_confirmed).
// ServerWinnerID adalah winner yang dilaporkan dedicated server
// (0 = seri) khusus jalur internal; nil bila belum ada laporan server.
// Field itu sengaja TIDAK diserialisasi (json:"-"): winner publik
// selalu dari WinnerID, yang bernilai nil untuk seri, dan
// ServerWinnerID hanya dipakai store saat ApplyServerVerification
// menerapkan hasil seri yang tersimpan.
// ReplayHash hanya terisi pada jalur dedicated server; nil pada tempat
// lain sehingga terserialisasi sebagai null. ReplaySignature adalah
// tanda tangan HMAC-SHA256 hex dari hasil dedicated server; nil pada
// jalur peserta sehingga terserialisasi sebagai null.
// ReplayJSON adalah isi replay dari dedicated server (opsional pada
// body hasil internal; string kosong disimpan sebagai nil/NULL). ReplayJSON
// dan ConfigVersion sengaja TIDAK diserialisasi ke JSON (json:"-"):
// keduanya tidak pernah muncul pada respons match biasa/daftar match;
// hanya endpoint internal GET /internal/matches/{id}/replay yang
// membacanya. ConfigVersion adalah config_version dari body hasil
// internal (>= 1 pada jalur dedicated server); nil pada jalur peserta.
type Match struct {
	ID                 int64         `json:"id"`
	Mode               string        `json:"mode"`
	Player1ID          int64         `json:"player1_id"`
	Player2ID          int64         `json:"player2_id"`
	Status             string        `json:"status"`
	WinnerID           *int64        `json:"winner_id"`
	ReportedWinnerID   *int64        `json:"reported_winner_id"`
	ReportedByID       *int64        `json:"reported_by_id"`
	ResultSource       string        `json:"result_source"`
	VerificationStatus string        `json:"verification_status"`
	ServerWinnerID     *int64        `json:"-"`
	ReplayHash         *string       `json:"replay_hash"`
	ReplaySignature    *string       `json:"replay_signature"`
	ConfigVersion      *int          `json:"-"`
	ReplayJSON         *string       `json:"-"`
	EloChanges         map[int64]int `json:"elo_changes"`
	CreatedAt          time.Time     `json:"-"`
	FinishedAt         *time.Time    `json:"-"`
}

// Assignment adalah pengikatan satu match backend ke sesi dedicated
// server Godot: satu token join berbeda per pemain. Token mentah
// disimpan apa adanya pada prototipe loopback ini (lihat README
// backend — keterbatasan eksplisit) dan field token sengaja TIDAK
// diserialisasi ke JSON (json:"-") agar handler tidak dapat
// membocorkan token pemain lain secara tidak sengaja; handler
// peserta hanya mengembalikan token milik pemanggil melalui DTO
// sendiri, dan handler internal hanya mengembalikan hash SHA-256
// token.
type Assignment struct {
	MatchID          int64     `json:"match_id"`
	Player1ID        int64     `json:"player1_id"`
	Player2ID        int64     `json:"player2_id"`
	Mode             string    `json:"mode"`
	JoinTokenPlayer1 string    `json:"-"`
	JoinTokenPlayer2 string    `json:"-"`
	ExpiresAt        time.Time `json:"expires_at"`
	CreatedAt        time.Time `json:"-"`
}

// Friendship adalah satu baris relasi pertemanan antar dua pemain.
// PairKey adalah "<minID>:<maxID>" kedua peserta dan unik di basis data,
// sehingga pasangan yang sama tidak dapat memiliki dua baris (termasuk
// dua arah). Baris declined dipertahankan: pair_key-nya tetap memblokir
// permintaan baru pasangan yang sama. PairKey/CreatedAt/UpdatedAt tidak
// diekspos ke JSON; handler memakai DTO sendiri.
type Friendship struct {
	ID          int64     `json:"id"`
	RequesterID int64     `json:"requester_id"`
	AddresseeID int64     `json:"addressee_id"`
	Status      string    `json:"status"`
	PairKey     string    `json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// PublicPlayer adalah tampilan publik pemain tanpa email/kredensial,
// dipakai untuk profil orang lain dan daftar ranking.
type PublicPlayer struct {
	ID          int64  `json:"id"`
	Username    string `json:"username"`
	DisplayName string `json:"display_name"`
	Rating      int    `json:"rating"`
	Wins        int    `json:"wins"`
	Losses      int    `json:"losses"`
	Draws       int    `json:"draws"`
}

// PublicPlayerFrom memetakan Player penuh menjadi tampilan publiknya.
func PublicPlayerFrom(p *Player) *PublicPlayer {
	if p == nil {
		return nil
	}
	return &PublicPlayer{
		ID: p.ID, Username: p.Username, DisplayName: p.DisplayName,
		Rating: p.Rating, Wins: p.Wins, Losses: p.Losses, Draws: p.Draws,
	}
}

// RankingHistory adalah satu baris perubahan rating ranked satu pemain
// dalam satu match. Hanya dibuat untuk mode ranked.
type RankingHistory struct {
	ID           int64     `json:"id"`
	MatchID      int64     `json:"match_id"`
	PlayerID     int64     `json:"player_id"`
	RatingBefore int       `json:"rating_before"`
	RatingAfter  int       `json:"rating_after"`
	Delta        int       `json:"delta"`
	CreatedAt    time.Time `json:"-"`
}

// Store adalah kontrak penyimpanan yang dipakai semua domain backend.
type Store interface {
	// CreatePlayer menyimpan pemain baru dan mengembalikan salinannya
	// dengan ID terisi. Rating 0 diisi RatingAwal. Duplikat email atau
	// username menghasilkan ErrDuplicateEmail/ErrDuplicateUsername.
	CreatePlayer(ctx context.Context, player *Player) (*Player, error)
	// GetPlayerByID mengambil pemain berdasarkan ID.
	GetPlayerByID(ctx context.Context, id int64) (*Player, error)
	// GetPlayerByEmail mengambil pemain berdasarkan email (persis).
	GetPlayerByEmail(ctx context.Context, email string) (*Player, error)
	// UpdateDisplayName mengubah display_name dan mengembalikan pemain baru.
	UpdateDisplayName(ctx context.Context, id int64, displayName string) (*Player, error)
	// TopPlayers mengembalikan pemain terurut rating desc, wins desc, id asc.
	TopPlayers(ctx context.Context, limit int) ([]*Player, error)

	// CreateMatch menyimpan match pending baru.
	CreateMatch(ctx context.Context, match *Match) (*Match, error)
	// GetMatch mengambil match berdasarkan ID.
	GetMatch(ctx context.Context, id int64) (*Match, error)
	// ListMatchesByPlayer mengembalikan match terbaru dulu (maks. 50)
	// di mana pemain adalah player1 atau player2.
	ListMatchesByPlayer(ctx context.Context, playerID int64) ([]*Match, error)
	// FinishMatch menyelesaikan match secara transaksional.
	//
	// winnerID adalah ID pemenang, atau 0 untuk seri (kedua mode boleh).
	// Ranked: rating kedua pemain diperbarui dengan Elo K=32, statistik
	// W/L/D diperbarui, dan dua baris ranking_history ditulis; match yang
	// dikembalikan membawa EloChanges. Casual: hanya statistik W/L/D.
	// Penyelesaian jalur peserta ini menandai verification_status
	// "participant_confirmed". Match yang sudah finished menghasilkan
	// ErrMatchFinished; winner bukan peserta menghasilkan
	// ErrInvalidWinner.
	FinishMatch(ctx context.Context, matchID, winnerID int64) (*Match, error)
	// ReportResult mencatat laporan hasil dari satu peserta. Laporan
	// pertama hanya disimpan (applied=false, Elo belum berubah);
	// laporan kedua dari peserta lain dengan winner yang sama
	// menerapkan penyelesaian persis FinishMatch (applied=true) dengan
	// verification_status "participant_confirmed".
	// Reporter yang sama melaporkan ulang winner yang sama bersifat
	// idempoten (applied=false); winner berbeda menghasilkan
	// ErrReportConflict. Reporter bukan peserta menghasilkan
	// ErrNotParticipant. Match berstatus pending_verification atau
	// rejected_verification menghasilkan ErrVerificationPending agar
	// hasil server yang menunggu/ditolak verifikasi tidak dapat
	// ditimpa peserta.
	ReportResult(ctx context.Context, matchID, reporterID, winnerID int64) (*Match, bool, error)
	// FinishMatchFromServer MEREKAM (fase pertama dua fase) hasil yang
	// dilaporkan dedicated server Godot, melewati konfirmasi dua
	// pihak: dalam satu transaksi ia hanya boleh dipanggil dari
	// status "pending" (status lain menghasilkan ErrMatchFinished),
	// memvalidasi winner peserta, lalu menyetel status dan
	// verification_status menjadi "pending_verification",
	// result_source "dedicated_server", winner_id (nil untuk seri),
	// server_winner_id (= winnerID, 0 untuk seri) dan
	// replayHash/replaySignature/replayJSON/configVersion apa adanya
	// (string kosong disimpan sebagai NULL/null; configVersion <= 0
	// disimpan sebagai NULL; handler wajib sudah memvalidasi >= 1 dan
	// ikatan hash-isi replay). Elo, statistik, dan ranking_history
	// TIDAK diterapkan pada fase ini; match yang dikembalikan selalu
	// membawa EloChanges nil. Penerapan hasil dilakukan kemudian
	// lewat ApplyServerVerification. Isi replay TIDAK diverifikasi
	// store terhadap replayHash — store hanya menyimpannya.
	// Verifikasi tanda tangan HMAC adalah tugas handler, bukan store.
	// Winner bukan peserta menghasilkan ErrInvalidWinner.
	FinishMatchFromServer(ctx context.Context, matchID, winnerID int64, replayHash, replaySignature, replayJSON string, configVersion int) (*Match, error)
	// ApplyServerVerification adalah fase kedua dua fase: menerapkan
	// keputusan verifikator atas match berstatus pending_verification
	// (status lain menghasilkan ErrVerificationNotPending). Bila
	// verified=false, match menjadi rejected_verification dengan
	// verification_status "rejected" dan Elo tidak pernah diterapkan.
	// Bila verified=true, store menerapkan penyelesaian yang sama
	// persis seperti FinishMatch lama (hitungHasil, pembaruan pemain,
	// ranking_history ranked) memakai winner yang tersimpan di
	// server_winner_id (0 = seri; WinnerID kolom winner_id yang nil
	// untuk seri tidak cukup untuk membedakannya), lalu menandai
	// status finished dengan verification_status "verified" dan
	// EloChanges terisi. Replay dan sumber hasil yang tersimpan pada
	// fase perekaman dipertahankan apa adanya.
	ApplyServerVerification(ctx context.Context, matchID int64, verified bool) (*Match, error)

	// CreateOrGetAssignment mengambil assignment match, atau membuat
	// satu assignment baru (token join acak 32 byte hex per pemain,
	// kedaluwarsa DurasiBerlakuAssignment) bila belum ada. Match yang
	// tidak ada menghasilkan ErrNotFound; match yang sudah finished
	// menghasilkan ErrMatchFinished (assignment hanya untuk match
	// pending). Panggilan ulang bersifat idempoten: assignment dan
	// token yang sama dikembalikan.
	CreateOrGetAssignment(ctx context.Context, matchID int64) (*Assignment, error)
	// GetAssignment mengambil assignment berdasarkan match ID.
	// Assignment yang belum dibuat menghasilkan ErrNotFound.
	GetAssignment(ctx context.Context, matchID int64) (*Assignment, error)

	// CreateFriendRequest membuat permintaan pertemanan pending dari
	// requesterID ke addresseeID. Requester sama dengan addressee
	// menghasilkan ErrInvalidFriendship; pemain yang tidak ada
	// menghasilkan ErrNotFound; pasangan yang sudah memiliki baris
	// friendships (apa pun arah/statusnya, termasuk declined)
	// menghasilkan ErrDuplicateFriendRequest.
	CreateFriendRequest(ctx context.Context, requesterID, addresseeID int64) (*Friendship, error)
	// GetFriendship mengambil satu baris friendships berdasarkan ID.
	GetFriendship(ctx context.Context, id int64) (*Friendship, error)
	// GetFriendshipByPair mengambil baris friendships untuk pasangan dua
	// pemain (urutan argumen tidak penting). Dipakai handler unfriend
	// untuk menemukan baris accepted antara pemanggil dan pemain lain.
	GetFriendshipByPair(ctx context.Context, playerA, playerB int64) (*Friendship, error)
	// SetFriendshipStatus mengubah status friendships. Hanya transisi
	// pending -> accepted atau pending -> declined yang sah; selain itu
	// menghasilkan ErrInvalidFriendshipTransition.
	SetFriendshipStatus(ctx context.Context, id int64, status string) (*Friendship, error)
	// ListFriendRequests mengembalikan permintaan masuk yang masih
	// pending untuk satu pemain (addressee_id = playerID).
	ListFriendRequests(ctx context.Context, playerID int64) ([]*Friendship, error)
	// ListFriends mengembalikan pemain lawan dari semua relasi accepted
	// milik satu pemain (sebagai requester maupun addressee).
	ListFriends(ctx context.Context, playerID int64) ([]*Player, error)
	// DeleteFriendship menghapus satu baris friendships berdasarkan ID.
	// Otorisasi peserta dan batasan status accepted ditegakkan handler.
	DeleteFriendship(ctx context.Context, id int64) error

	// InsertRankingHistory menambahkan satu baris riwayat rating.
	InsertRankingHistory(ctx context.Context, h *RankingHistory) (*RankingHistory, error)
	// RankingHistoryByPlayer mengembalikan riwayat rating satu pemain,
	// terbaru dulu.
	RankingHistoryByPlayer(ctx context.Context, playerID int64) ([]*RankingHistory, error)

	// Ping memeriksa kesehatan penyimpanan (untuk /readyz).
	Ping(ctx context.Context) error
	// Close melepaskan sumber daya penyimpanan.
	Close() error
}

// copyPlayer membuat salinan pemain agar pemanggil tidak dapat memutasi
// keadaan internal store melalui pointer yang dikembalikan.
func copyPlayer(p *Player) *Player {
	if p == nil {
		return nil
	}
	c := *p
	return &c
}

// copyMatch membuat salinan match termasuk WinnerID dan EloChanges.
func copyMatch(m *Match) *Match {
	if m == nil {
		return nil
	}
	c := *m
	if m.WinnerID != nil {
		w := *m.WinnerID
		c.WinnerID = &w
	}
	if m.FinishedAt != nil {
		f := *m.FinishedAt
		c.FinishedAt = &f
	}
	if m.ReportedWinnerID != nil {
		w := *m.ReportedWinnerID
		c.ReportedWinnerID = &w
	}
	if m.ReportedByID != nil {
		r := *m.ReportedByID
		c.ReportedByID = &r
	}
	// VerificationStatus adalah string biasa sehingga sudah tersalin
	// oleh c := *m di atas; ServerWinnerID pointer perlu salinan baru.
	if m.ServerWinnerID != nil {
		w := *m.ServerWinnerID
		c.ServerWinnerID = &w
	}
	if m.ReplayHash != nil {
		h := *m.ReplayHash
		c.ReplayHash = &h
	}
	if m.ReplaySignature != nil {
		s := *m.ReplaySignature
		c.ReplaySignature = &s
	}
	if m.ConfigVersion != nil {
		v := *m.ConfigVersion
		c.ConfigVersion = &v
	}
	if m.ReplayJSON != nil {
		r := *m.ReplayJSON
		c.ReplayJSON = &r
	}
	if m.EloChanges != nil {
		c.EloChanges = make(map[int64]int, len(m.EloChanges))
		for k, v := range m.EloChanges {
			c.EloChanges[k] = v
		}
	}
	return &c
}

// copyAssignment membuat salinan assignment agar pemanggil tidak dapat
// memutasi keadaan internal store melalui pointer yang dikembalikan.
func copyAssignment(a *Assignment) *Assignment {
	if a == nil {
		return nil
	}
	c := *a
	return &c
}

// buatTokenAssignment membuat satu token join assignment: 32 byte acak
// kriptografis dari crypto/rand, dihex menjadi 64 karakter [0-9a-f].
func buatTokenAssignment() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", fmt.Errorf("membuat token assignment: %w", err)
	}
	return hex.EncodeToString(b), nil
}

// pairKey membuat kunci pasangan dua pemain "<minID>:<maxID>" agar
// pasangan yang sama selalu menghasilkan kunci yang sama tanpa memandang
// arah requester/addressee.
func pairKey(playerA, playerB int64) string {
	if playerA < playerB {
		return fmt.Sprintf("%d:%d", playerA, playerB)
	}
	return fmt.Sprintf("%d:%d", playerB, playerA)
}

// copyFriendship membuat salinan baris pertemanan.
func copyFriendship(f *Friendship) *Friendship {
	if f == nil {
		return nil
	}
	c := *f
	return &c
}

// validasiTransisiFriendship memastikan hanya transisi
// pending -> accepted|declined yang dilakukan.
func validasiTransisiFriendship(statusSekarang, statusBaru string) error {
	if statusSekarang != FriendshipPending {
		return ErrInvalidFriendshipTransition
	}
	if statusBaru != FriendshipAccepted && statusBaru != FriendshipDeclined {
		return ErrInvalidFriendshipTransition
	}
	return nil
}

// copyHistory membuat salinan baris riwayat.
func copyHistory(h *RankingHistory) *RankingHistory {
	if h == nil {
		return nil
	}
	c := *h
	return &c
}

// hasilPemain adalah keadaan statistik+rating satu pemain setelah hasil
// suatu match diterapkan. Dipakai bersama oleh MemoryStore dan
// PostgresStore agar semantik FinishMatch persis sama di keduanya.
type hasilPemain struct {
	Rating int
	Wins   int
	Losses int
	Draws  int
}

// hitungHasil menerapkan satu hasil match ke kedua pemain.
// score1: 1 bila player1 menang, 0 bila kalah, 0.5 bila seri.
// eloChanges hanya terisi (non-nil) untuk mode ranked.
func hitungHasil(p1, p2 *Player, mode string, winnerID int64) (h1, h2 hasilPemain, eloChanges map[int64]int) {
	h1 = hasilPemain{Rating: p1.Rating, Wins: p1.Wins, Losses: p1.Losses, Draws: p1.Draws}
	h2 = hasilPemain{Rating: p2.Rating, Wins: p2.Wins, Losses: p2.Losses, Draws: p2.Draws}

	var score1 float64
	switch winnerID {
	case 0:
		score1 = 0.5
		h1.Draws++
		h2.Draws++
	case p1.ID:
		score1 = 1
		h1.Wins++
		h2.Losses++
	default: // winnerID == p2.ID, sudah divalidasi pemanggil
		score1 = 0
		h2.Wins++
		h1.Losses++
	}

	if mode == ModeRanked {
		d1, d2 := ranking.Deltas(p1.Rating, p2.Rating, score1)
		h1.Rating += d1
		h2.Rating += d2
		eloChanges = map[int64]int{p1.ID: d1, p2.ID: d2}
	}
	return h1, h2, eloChanges
}

// validasiWinner memastikan winnerID adalah 0 (seri) atau salah satu peserta.
func validasiWinner(m *Match, winnerID int64) error {
	if winnerID == 0 || winnerID == m.Player1ID || winnerID == m.Player2ID {
		return nil
	}
	return ErrInvalidWinner
}

// clampLimit membatasi n ke rentang 1..50 (default 10 bila di luar rentang
// tidak valid berupa 0/negatif ditangani pemanggil).
func clampLimit(n int) int {
	if n < 1 {
		return 10
	}
	if n > 50 {
		return 50
	}
	return n
}
