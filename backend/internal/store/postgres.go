package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	_ "github.com/jackc/pgx/v5/stdlib" // driver database/sql "pgx"
)

// PostgresStore adalah implementasi Store di atas PostgreSQL melalui
// database/sql + driver stdlib pgx. Semua query memakai parameter
// terikat ($1, $2, ...); tidak ada interpolasi string dari input ke SQL.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgresStore membuka koneksi, memverifikasi dengan Ping, lalu
// menjalankan migrasi idempoten. Dipanggil sekali saat startup bila
// DATABASE_URL terisi.
func NewPostgresStore(dsn string) (*PostgresStore, error) {
	db, err := sql.Open("pgx", dsn)
	if err != nil {
		return nil, fmt.Errorf("membuka koneksi PostgreSQL: %w", err)
	}
	db.SetMaxOpenConns(10)
	db.SetConnMaxLifetime(30 * time.Minute)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("ping PostgreSQL gagal: %w", err)
	}
	s := &PostgresStore{db: db}
	if err := s.Migrate(ctx); err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

// rowScanner menyamakan antarmuka Scan milik *sql.Row dan *sql.Rows.
type rowScanner interface {
	Scan(dest ...any) error
}

func scanPlayer(row rowScanner) (*Player, error) {
	var p Player
	err := row.Scan(
		&p.ID, &p.Username, &p.Email, &p.DisplayName, &p.PasswordHash,
		&p.Rating, &p.Wins, &p.Losses, &p.Draws, &p.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &p, nil
}

// kolomMatch adalah daftar kolom match pada setiap SELECT/RETURNING,
// dalam urutan yang sama dengan scanMatch.
const kolomMatch = `id, mode, player1_id, player2_id, status, winner_id, reported_winner_id, reported_by_id, result_source, verification_status, server_winner_id, replay_hash, replay_signature, config_version, replay_json, created_at, finished_at`

func scanMatch(row rowScanner) (*Match, error) {
	var m Match
	var winner sql.NullInt64
	var reportedWinner sql.NullInt64
	var reportedBy sql.NullInt64
	var resultSource sql.NullString
	var verificationStatus sql.NullString
	var serverWinner sql.NullInt64
	var replayHash sql.NullString
	var replaySignature sql.NullString
	var configVersion sql.NullInt64
	var replayJSON sql.NullString
	var finished sql.NullTime
	err := row.Scan(
		&m.ID, &m.Mode, &m.Player1ID, &m.Player2ID, &m.Status,
		&winner, &reportedWinner, &reportedBy, &resultSource, &verificationStatus, &serverWinner, &replayHash, &replaySignature, &configVersion, &replayJSON,
		&m.CreatedAt, &finished,
	)
	if err != nil {
		return nil, err
	}
	if winner.Valid {
		w := winner.Int64
		m.WinnerID = &w
	}
	if reportedWinner.Valid {
		w := reportedWinner.Int64
		m.ReportedWinnerID = &w
	}
	if reportedBy.Valid {
		r := reportedBy.Int64
		m.ReportedByID = &r
	}
	if finished.Valid {
		f := finished.Time
		m.FinishedAt = &f
	}
	if resultSource.Valid && resultSource.String != "" {
		m.ResultSource = resultSource.String
	} else {
		m.ResultSource = ResultSourceParticipants
	}
	if verificationStatus.Valid && verificationStatus.String != "" {
		m.VerificationStatus = verificationStatus.String
	} else {
		m.VerificationStatus = VerificationStatusUnverified
	}
	if serverWinner.Valid {
		w := serverWinner.Int64
		m.ServerWinnerID = &w
	}
	if replayHash.Valid && replayHash.String != "" {
		h := replayHash.String
		m.ReplayHash = &h
	}
	if replaySignature.Valid && replaySignature.String != "" {
		t := replaySignature.String
		m.ReplaySignature = &t
	}
	if configVersion.Valid {
		v := int(configVersion.Int64)
		m.ConfigVersion = &v
	}
	if replayJSON.Valid && replayJSON.String != "" {
		r := replayJSON.String
		m.ReplayJSON = &r
	}
	return &m, nil
}

// kolomAssignment adalah daftar kolom match_assignments pada setiap
// SELECT/RETURNING, dalam urutan yang sama dengan scanAssignment.
const kolomAssignment = `match_id, player1_id, player2_id, mode, join_token_player1, join_token_player2, expires_at, created_at`

func scanAssignment(row rowScanner) (*Assignment, error) {
	var a Assignment
	err := row.Scan(
		&a.MatchID, &a.Player1ID, &a.Player2ID, &a.Mode,
		&a.JoinTokenPlayer1, &a.JoinTokenPlayer2, &a.ExpiresAt, &a.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &a, nil
}

func scanFriendship(row rowScanner) (*Friendship, error) {
	var f Friendship
	err := row.Scan(
		&f.ID, &f.RequesterID, &f.AddresseeID, &f.Status, &f.PairKey,
		&f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &f, nil
}

func scanHistory(row rowScanner) (*RankingHistory, error) {
	var h RankingHistory
	err := row.Scan(
		&h.ID, &h.MatchID, &h.PlayerID, &h.RatingBefore,
		&h.RatingAfter, &h.Delta, &h.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &h, nil
}

// petakanErrorDuplikat menerjemahkan pelanggaran unique-violation (23505)
// pgx menjadi sentinel duplikat yang dipahami handler.
func petakanErrorDuplikat(err error) error {
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		switch {
		case strings.Contains(pgErr.ConstraintName, "email"):
			return ErrDuplicateEmail
		case strings.Contains(pgErr.ConstraintName, "username"):
			return ErrDuplicateUsername
		default:
			return ErrDuplicatePlayer
		}
	}
	return err
}

func (s *PostgresStore) CreatePlayer(ctx context.Context, player *Player) (*Player, error) {
	rating := player.Rating
	if rating == 0 {
		rating = RatingAwal
	}
	row := s.db.QueryRowContext(ctx,
		`INSERT INTO players (email, username, display_name, password_hash, rating, wins, losses, draws)
		 VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
		 RETURNING id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at`,
		player.Email, player.Username, player.DisplayName, player.PasswordHash,
		rating, player.Wins, player.Losses, player.Draws,
	)
	p, err := scanPlayer(row)
	if err != nil {
		return nil, petakanErrorDuplikat(fmt.Errorf("menyimpan pemain: %w", err))
	}
	return p, nil
}

func (s *PostgresStore) GetPlayerByID(ctx context.Context, id int64) (*Player, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
		   FROM players WHERE id = $1`, id)
	p, err := scanPlayer(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca pemain: %w", err)
	}
	return p, nil
}

func (s *PostgresStore) GetPlayerByEmail(ctx context.Context, email string) (*Player, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
		   FROM players WHERE email = $1`, email)
	p, err := scanPlayer(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca pemain berdasarkan email: %w", err)
	}
	return p, nil
}

func (s *PostgresStore) UpdateDisplayName(ctx context.Context, id int64, displayName string) (*Player, error) {
	row := s.db.QueryRowContext(ctx,
		`UPDATE players SET display_name = $1 WHERE id = $2
		 RETURNING id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at`,
		displayName, id)
	p, err := scanPlayer(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("memperbarui display_name: %w", err)
	}
	return p, nil
}

func (s *PostgresStore) TopPlayers(ctx context.Context, limit int) ([]*Player, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
		   FROM players
		  ORDER BY rating DESC, wins DESC, id ASC
		  LIMIT $1`, clampLimit(limit))
	if err != nil {
		return nil, fmt.Errorf("membaca ranking pemain: %w", err)
	}
	defer rows.Close()

	daftar := make([]*Player, 0)
	for rows.Next() {
		p, err := scanPlayer(rows)
		if err != nil {
			return nil, fmt.Errorf("membaca baris ranking pemain: %w", err)
		}
		daftar = append(daftar, p)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("membaca ranking pemain: %w", err)
	}
	return daftar, nil
}

func (s *PostgresStore) CreateMatch(ctx context.Context, match *Match) (*Match, error) {
	status := match.Status
	if status == "" {
		status = StatusPending
	}
	resultSource := match.ResultSource
	if resultSource == "" {
		resultSource = ResultSourceParticipants
	}
	verificationStatus := match.VerificationStatus
	if verificationStatus == "" {
		verificationStatus = VerificationStatusUnverified
	}
	var serverWinnerArg sql.NullInt64
	if match.ServerWinnerID != nil {
		serverWinnerArg = sql.NullInt64{Int64: *match.ServerWinnerID, Valid: true}
	}
	var replayHashArg sql.NullString
	if match.ReplayHash != nil && *match.ReplayHash != "" {
		replayHashArg = sql.NullString{String: *match.ReplayHash, Valid: true}
	}
	var replaySignatureArg sql.NullString
	if match.ReplaySignature != nil && *match.ReplaySignature != "" {
		replaySignatureArg = sql.NullString{String: *match.ReplaySignature, Valid: true}
	}
	row := s.db.QueryRowContext(ctx,
		`INSERT INTO matches (mode, player1_id, player2_id, status, result_source, verification_status, server_winner_id, replay_hash, replay_signature)
		 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
		 RETURNING `+kolomMatch,
		match.Mode, match.Player1ID, match.Player2ID, status, resultSource, verificationStatus, serverWinnerArg, replayHashArg, replaySignatureArg)
	m, err := scanMatch(row)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("menyimpan match: %w", err)
	}
	return m, nil
}

func (s *PostgresStore) GetMatch(ctx context.Context, id int64) (*Match, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches WHERE id = $1`, id)
	m, err := scanMatch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca match: %w", err)
	}
	return m, nil
}

func (s *PostgresStore) ListMatchesByPlayer(ctx context.Context, playerID int64) ([]*Match, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches
		  WHERE player1_id = $1 OR player2_id = $1
		  ORDER BY created_at DESC, id DESC
		  LIMIT $2`, playerID, 50)
	if err != nil {
		return nil, fmt.Errorf("membaca daftar match pemain: %w", err)
	}
	defer rows.Close()

	daftar := make([]*Match, 0)
	for rows.Next() {
		m, err := scanMatch(rows)
		if err != nil {
			return nil, fmt.Errorf("membaca baris match pemain: %w", err)
		}
		daftar = append(daftar, m)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("membaca daftar match pemain: %w", err)
	}
	return daftar, nil
}

// FinishMatch menyelesaikan match jalur peserta dalam SATU transaksi
// database: kunci baris match (FOR UPDATE) -> validasi status/winner ->
// kunci baris kedua pemain berurutan ID naik (menghindari deadlock) ->
// hitung Elo dari rating yang terkunci -> perbarui pemain -> (ranked)
// sisipkan dua baris ranking_history -> tandai match finished dengan
// verification_status participant_confirmed -> commit.
// Jalur peserta biasa: result_source "participants", server_winner_id
// dan kolom replay NULL.
func (s *PostgresStore) FinishMatch(ctx context.Context, matchID, winnerID int64) (*Match, error) {
	return s.finishMatchInternal(ctx, matchID, winnerID)
}

// FinishMatchFromServer MEREKAM hasil dedicated server (fase pertama
// dua fase) dalam satu transaksi: kunci baris match (FOR UPDATE) ->
// validasi hanya dari status pending dan winner peserta -> setel
// status/verification_status pending_verification, result_source
// dedicated_server, winner_id (NULL untuk seri), server_winner_id
// (= winnerID, 0 untuk seri) serta replay_hash, replay_signature,
// config_version, dan replay_json (string kosong / configVersion <= 0
// disimpan sebagai NULL) -> commit. Elo/statistik/riwayat TIDAK
// diterapkan di sini; match yang dikembalikan EloChanges-nya nil.
func (s *PostgresStore) FinishMatchFromServer(ctx context.Context, matchID, winnerID int64, replayHash, replaySignature, replayJSON string, configVersion int) (*Match, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("memulai transaksi rekam hasil server: %w", err)
	}
	defer tx.Rollback() // nol-op setelah Commit berhasil

	row := tx.QueryRowContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches WHERE id = $1 FOR UPDATE`, matchID)
	m, err := scanMatch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca match di dalam transaksi rekam hasil server: %w", err)
	}
	if m.Status != StatusPending {
		return nil, ErrMatchFinished
	}
	if err := validasiWinner(m, winnerID); err != nil {
		return nil, err
	}

	var winnerArg sql.NullInt64
	if winnerID != 0 {
		winnerArg = sql.NullInt64{Int64: winnerID, Valid: true}
	}
	serverWinnerArg := sql.NullInt64{Int64: winnerID, Valid: true}
	var replayHashArg sql.NullString
	if replayHash != "" {
		replayHashArg = sql.NullString{String: replayHash, Valid: true}
	}
	var replaySignatureArg sql.NullString
	if replaySignature != "" {
		replaySignatureArg = sql.NullString{String: replaySignature, Valid: true}
	}
	var configVersionArg sql.NullInt64
	if configVersion > 0 {
		configVersionArg = sql.NullInt64{Int64: int64(configVersion), Valid: true}
	}
	var replayJSONArg sql.NullString
	if replayJSON != "" {
		replayJSONArg = sql.NullString{String: replayJSON, Valid: true}
	}
	if _, err := tx.ExecContext(ctx,
		`UPDATE matches SET status = $1, winner_id = $2, server_winner_id = $3, result_source = $4, replay_hash = $5, replay_signature = $6, config_version = $7, replay_json = $8, verification_status = $9 WHERE id = $10`,
		StatusPendingVerification, winnerArg, serverWinnerArg, ResultSourceDedicatedServer, replayHashArg, replaySignatureArg, configVersionArg, replayJSONArg, VerificationStatusPendingVerification, m.ID); err != nil {
		return nil, fmt.Errorf("merekam hasil server di dalam transaksi: %w", err)
	}

	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("commit transaksi rekam hasil server: %w", err)
	}

	m.Status = StatusPendingVerification
	m.VerificationStatus = VerificationStatusPendingVerification
	m.ResultSource = ResultSourceDedicatedServer
	w := winnerID
	m.ServerWinnerID = &w
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		winner := winnerID
		m.WinnerID = &winner
	}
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
	return m, nil
}

// ApplyServerVerification adalah fase kedua dua fase (lihat Store):
// hanya dari pending_verification, dalam satu transaksi ia mengunci
// baris match; penolakan menandai rejected_verification tanpa Elo,
// persetujuan menerapkan penyelesaian yang sama persis seperti
// FinishMatch peserta lama memakai winner dari server_winner_id
// (0 = seri) lalu menandai finished/verified.
func (s *PostgresStore) ApplyServerVerification(ctx context.Context, matchID int64, verified bool) (*Match, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("memulai transaksi verifikasi server: %w", err)
	}
	defer tx.Rollback() // nol-op setelah Commit berhasil

	row := tx.QueryRowContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches WHERE id = $1 FOR UPDATE`, matchID)
	m, err := scanMatch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca match di dalam transaksi verifikasi server: %w", err)
	}
	if m.Status != StatusPendingVerification {
		return nil, ErrVerificationNotPending
	}
	if !verified {
		if _, err := tx.ExecContext(ctx,
			`UPDATE matches SET status = $1, verification_status = $2 WHERE id = $3`,
			StatusRejectedVerification, VerificationStatusRejected, m.ID); err != nil {
			return nil, fmt.Errorf("menolak hasil server di dalam transaksi: %w", err)
		}
		if err := tx.Commit(); err != nil {
			return nil, fmt.Errorf("commit transaksi penolakan verifikasi: %w", err)
		}
		m.Status = StatusRejectedVerification
		m.VerificationStatus = VerificationStatusRejected
		m.EloChanges = nil
		return m, nil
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

	// Kunci kedua pemain dalam urutan ID naik agar dua transaksi finish
	// yang berlawanan arah tidak saling menunggu (deadlock).
	ids := []int64{m.Player1ID, m.Player2ID}
	if ids[0] > ids[1] {
		ids[0], ids[1] = ids[1], ids[0]
	}
	pemain := make(map[int64]*Player, 2)
	for _, id := range ids {
		prow := tx.QueryRowContext(ctx,
			`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
			   FROM players WHERE id = $1 FOR UPDATE`, id)
		p, err := scanPlayer(prow)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		if err != nil {
			return nil, fmt.Errorf("mengunci baris pemain di dalam transaksi verifikasi: %w", err)
		}
		pemain[id] = p
	}
	p1, p2 := pemain[m.Player1ID], pemain[m.Player2ID]

	h1, h2, eloChanges := hitungHasil(p1, p2, m.Mode, winnerID)
	hasil := map[int64]hasilPemain{m.Player1ID: h1, m.Player2ID: h2}
	for _, id := range ids {
		h := hasil[id]
		if _, err := tx.ExecContext(ctx,
			`UPDATE players SET rating = $1, wins = $2, losses = $3, draws = $4 WHERE id = $5`,
			h.Rating, h.Wins, h.Losses, h.Draws, id); err != nil {
			return nil, fmt.Errorf("memperbarui pemain di dalam transaksi verifikasi: %w", err)
		}
	}

	if m.Mode == ModeRanked {
		for _, id := range ids {
			p := pemain[id]
			h := hasil[id]
			if _, err := tx.ExecContext(ctx,
				`INSERT INTO ranking_history (match_id, player_id, rating_before, rating_after, delta)
				 VALUES ($1, $2, $3, $4, $5)`,
				m.ID, id, p.Rating, h.Rating, eloChanges[id]); err != nil {
				return nil, fmt.Errorf("menyimpan riwayat ranking di dalam transaksi verifikasi: %w", err)
			}
		}
	}

	if _, err := tx.ExecContext(ctx,
		`UPDATE matches SET status = $1, verification_status = $2, finished_at = now() WHERE id = $3`,
		StatusFinished, VerificationStatusVerified, m.ID); err != nil {
		return nil, fmt.Errorf("menandai match selesai di dalam transaksi verifikasi: %w", err)
	}

	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("commit transaksi verifikasi server: %w", err)
	}

	now := time.Now().UTC()
	m.Status = StatusFinished
	m.VerificationStatus = VerificationStatusVerified
	m.FinishedAt = &now
	m.EloChanges = eloChanges
	return m, nil
}

func (s *PostgresStore) finishMatchInternal(ctx context.Context, matchID, winnerID int64) (*Match, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("memulai transaksi finish match: %w", err)
	}
	defer tx.Rollback() // nol-op setelah Commit berhasil

	row := tx.QueryRowContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches WHERE id = $1 FOR UPDATE`, matchID)
	m, err := scanMatch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca match di dalam transaksi: %w", err)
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

	// Kunci kedua pemain dalam urutan ID naik agar dua transaksi finish
	// yang berlawanan arah tidak saling menunggu (deadlock).
	ids := []int64{m.Player1ID, m.Player2ID}
	if ids[0] > ids[1] {
		ids[0], ids[1] = ids[1], ids[0]
	}
	pemain := make(map[int64]*Player, 2)
	for _, id := range ids {
		prow := tx.QueryRowContext(ctx,
			`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
			   FROM players WHERE id = $1 FOR UPDATE`, id)
		p, err := scanPlayer(prow)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		if err != nil {
			return nil, fmt.Errorf("mengunci baris pemain di dalam transaksi: %w", err)
		}
		pemain[id] = p
	}
	p1, p2 := pemain[m.Player1ID], pemain[m.Player2ID]

	h1, h2, eloChanges := hitungHasil(p1, p2, m.Mode, winnerID)
	hasil := map[int64]hasilPemain{m.Player1ID: h1, m.Player2ID: h2}
	for _, id := range ids {
		h := hasil[id]
		if _, err := tx.ExecContext(ctx,
			`UPDATE players SET rating = $1, wins = $2, losses = $3, draws = $4 WHERE id = $5`,
			h.Rating, h.Wins, h.Losses, h.Draws, id); err != nil {
			return nil, fmt.Errorf("memperbarui pemain di dalam transaksi: %w", err)
		}
	}

	if m.Mode == ModeRanked {
		for _, id := range ids {
			p := pemain[id]
			h := hasil[id]
			if _, err := tx.ExecContext(ctx,
				`INSERT INTO ranking_history (match_id, player_id, rating_before, rating_after, delta)
				 VALUES ($1, $2, $3, $4, $5)`,
				m.ID, id, p.Rating, h.Rating, eloChanges[id]); err != nil {
				return nil, fmt.Errorf("menyimpan riwayat ranking di dalam transaksi: %w", err)
			}
		}
	}

	var winnerArg sql.NullInt64
	if winnerID != 0 {
		winnerArg = sql.NullInt64{Int64: winnerID, Valid: true}
	}
	if _, err := tx.ExecContext(ctx,
		`UPDATE matches SET status = $1, winner_id = $2, result_source = $3, verification_status = $4, server_winner_id = NULL, replay_hash = NULL, replay_signature = NULL, config_version = NULL, replay_json = NULL, finished_at = now() WHERE id = $5`,
		StatusFinished, winnerArg, ResultSourceParticipants, VerificationStatusParticipantConfirmed, m.ID); err != nil {
		return nil, fmt.Errorf("menandai match selesai di dalam transaksi: %w", err)
	}

	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("commit transaksi finish match: %w", err)
	}

	now := time.Now().UTC()
	m.Status = StatusFinished
	m.VerificationStatus = VerificationStatusParticipantConfirmed
	m.FinishedAt = &now
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		w := winnerID
		m.WinnerID = &w
	}
	m.ResultSource = ResultSourceParticipants
	m.ServerWinnerID = nil
	m.ReplayHash = nil
	m.ReplaySignature = nil
	m.ReplayJSON = nil
	m.ConfigVersion = nil
	m.EloChanges = eloChanges
	return m, nil
}

// ReportResult menerapkan konfirmasi dua pihak dalam satu transaksi:
// laporan pertama hanya disimpan; konfirmasi peserta lain dengan
// winner yang sama menyelesaikan match dengan logika FinishMatch
// yang sama di dalam transaksi yang sama (kunci baris match dipertahankan).
func (s *PostgresStore) ReportResult(ctx context.Context, matchID, reporterID, winnerID int64) (*Match, bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, false, fmt.Errorf("memulai transaksi laporan hasil: %w", err)
	}
	defer tx.Rollback()

	row := tx.QueryRowContext(ctx,
		`SELECT `+kolomMatch+`
		   FROM matches WHERE id = $1 FOR UPDATE`, matchID)
	m, err := scanMatch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, false, ErrNotFound
	}
	if err != nil {
		return nil, false, fmt.Errorf("membaca match di dalam transaksi laporan: %w", err)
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
		if _, err := tx.ExecContext(ctx,
			`UPDATE matches SET reported_winner_id = $1, reported_by_id = $2 WHERE id = $3`,
			winnerID, reporterID, m.ID); err != nil {
			return nil, false, fmt.Errorf("menyimpan laporan hasil pertama: %w", err)
		}
		if err := tx.Commit(); err != nil {
			return nil, false, fmt.Errorf("commit laporan hasil pertama: %w", err)
		}
		w := winnerID
		r := reporterID
		m.ReportedWinnerID = &w
		m.ReportedByID = &r
		return m, false, nil
	}
	if *m.ReportedByID == reporterID {
		if *m.ReportedWinnerID == winnerID {
			return m, false, nil
		}
		return nil, false, ErrReportConflict
	}
	if winnerID != *m.ReportedWinnerID {
		return nil, false, ErrReportConflict
	}

	// Konfirmasi kedua: selesaikan di transaksi yang sama.
	ids := []int64{m.Player1ID, m.Player2ID}
	if ids[0] > ids[1] {
		ids[0], ids[1] = ids[1], ids[0]
	}
	pemain := make(map[int64]*Player, 2)
	for _, id := range ids {
		prow := tx.QueryRowContext(ctx,
			`SELECT id, username, email, display_name, password_hash, rating, wins, losses, draws, created_at
			   FROM players WHERE id = $1 FOR UPDATE`, id)
		p, err := scanPlayer(prow)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, false, ErrNotFound
		}
		if err != nil {
			return nil, false, fmt.Errorf("mengunci baris pemain di dalam transaksi laporan: %w", err)
		}
		pemain[id] = p
	}
	p1, p2 := pemain[m.Player1ID], pemain[m.Player2ID]
	h1, h2, eloChanges := hitungHasil(p1, p2, m.Mode, winnerID)
	hasil := map[int64]hasilPemain{m.Player1ID: h1, m.Player2ID: h2}
	for _, id := range ids {
		h := hasil[id]
		if _, err := tx.ExecContext(ctx,
			`UPDATE players SET rating = $1, wins = $2, losses = $3, draws = $4 WHERE id = $5`,
			h.Rating, h.Wins, h.Losses, h.Draws, id); err != nil {
			return nil, false, fmt.Errorf("memperbarui pemain di dalam transaksi laporan: %w", err)
		}
	}
	if m.Mode == ModeRanked {
		for _, id := range ids {
			p := pemain[id]
			h := hasil[id]
			if _, err := tx.ExecContext(ctx,
				`INSERT INTO ranking_history (match_id, player_id, rating_before, rating_after, delta)
				 VALUES ($1, $2, $3, $4, $5)`,
				m.ID, id, p.Rating, h.Rating, eloChanges[id]); err != nil {
				return nil, false, fmt.Errorf("menyimpan riwayat ranking di dalam transaksi laporan: %w", err)
			}
		}
	}
	var winnerArg sql.NullInt64
	if winnerID != 0 {
		winnerArg = sql.NullInt64{Int64: winnerID, Valid: true}
	}
	if _, err := tx.ExecContext(ctx,
		`UPDATE matches SET status = $1, winner_id = $2, result_source = 'participants', verification_status = $3, server_winner_id = NULL, replay_hash = NULL, replay_signature = NULL, config_version = NULL, replay_json = NULL, finished_at = now() WHERE id = $4`,
		StatusFinished, winnerArg, VerificationStatusParticipantConfirmed, m.ID); err != nil {
		return nil, false, fmt.Errorf("menandai match selesai di dalam transaksi laporan: %w", err)
	}
	if err := tx.Commit(); err != nil {
		return nil, false, fmt.Errorf("commit transaksi laporan hasil: %w", err)
	}
	now := time.Now().UTC()
	m.Status = StatusFinished
	m.VerificationStatus = VerificationStatusParticipantConfirmed
	m.FinishedAt = &now
	if winnerID == 0 {
		m.WinnerID = nil
	} else {
		w := winnerID
		m.WinnerID = &w
	}
	m.ResultSource = ResultSourceParticipants
	m.ServerWinnerID = nil
	m.ReplayHash = nil
	m.ReplaySignature = nil
	m.ConfigVersion = nil
	m.ReplayJSON = nil
	m.EloChanges = eloChanges
	return m, true, nil
}

// CreateOrGetAssignment membuat assignment dalam satu transaksi:
// kunci baris match (FOR UPDATE) -> validasi status -> bila assignment
// sudah ada kembalikan apa adanya, bila belum sisipkan assignment baru
// dengan token acak per pemain. Penguncian baris match membuat dua
// pembuatan konkuren untuk match yang sama ter-serialisasi, sehingga
// tepat satu assignment yang tercipta (idempoten). Semua nilai masuk
// sebagai parameter terikat.
func (s *PostgresStore) CreateOrGetAssignment(ctx context.Context, matchID int64) (*Assignment, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("memulai transaksi assignment: %w", err)
	}
	defer tx.Rollback() // nol-op setelah Commit berhasil

	var mode, status string
	var player1ID, player2ID int64
	row := tx.QueryRowContext(ctx,
		`SELECT mode, player1_id, player2_id, status FROM matches WHERE id = $1 FOR UPDATE`, matchID)
	if err := row.Scan(&mode, &player1ID, &player2ID, &status); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("mengunci match untuk assignment: %w", err)
	}
	if status == StatusFinished {
		return nil, ErrMatchFinished
	}

	arow := tx.QueryRowContext(ctx,
		`SELECT `+kolomAssignment+` FROM match_assignments WHERE match_id = $1 FOR UPDATE`, matchID)
	ada, err := scanAssignment(arow)
	if err == nil {
		if err := tx.Commit(); err != nil {
			return nil, fmt.Errorf("commit transaksi assignment yang ada: %w", err)
		}
		return ada, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return nil, fmt.Errorf("membaca assignment di dalam transaksi: %w", err)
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
	expiresAt := time.Now().UTC().Add(DurasiBerlakuAssignment)
	irow := tx.QueryRowContext(ctx,
		`INSERT INTO match_assignments (match_id, player1_id, player2_id, mode, join_token_player1, join_token_player2, expires_at)
		 VALUES ($1, $2, $3, $4, $5, $6, $7)
		 RETURNING `+kolomAssignment,
		matchID, player1ID, player2ID, mode, token1, token2, expiresAt)
	baru, err := scanAssignment(irow)
	if err != nil {
		return nil, fmt.Errorf("menyimpan assignment: %w", err)
	}
	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("commit transaksi assignment: %w", err)
	}
	return baru, nil
}

// GetAssignment mengambil assignment berdasarkan match ID (lihat Store).
func (s *PostgresStore) GetAssignment(ctx context.Context, matchID int64) (*Assignment, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT `+kolomAssignment+` FROM match_assignments WHERE match_id = $1`, matchID)
	a, err := scanAssignment(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca assignment: %w", err)
	}
	return a, nil
}

func (s *PostgresStore) CreateFriendRequest(ctx context.Context, requesterID, addresseeID int64) (*Friendship, error) {
	if requesterID == addresseeID {
		return nil, ErrInvalidFriendship
	}
	row := s.db.QueryRowContext(ctx,
		`INSERT INTO friendships (requester_id, addressee_id, status, pair_key)
		 VALUES ($1, $2, $3, $4)
		 RETURNING id, requester_id, addressee_id, status, pair_key, created_at, updated_at`,
		requesterID, addresseeID, FriendshipPending, pairKey(requesterID, addresseeID))
	f, err := scanFriendship(row)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) {
			switch pgErr.Code {
			case "23505": // unique_violation pada pair_key
				return nil, ErrDuplicateFriendRequest
			case "23503": // foreign_key_violation: pemain tidak ada
				return nil, ErrNotFound
			}
		}
		return nil, fmt.Errorf("menyimpan permintaan pertemanan: %w", err)
	}
	return f, nil
}

func (s *PostgresStore) GetFriendship(ctx context.Context, id int64) (*Friendship, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT id, requester_id, addressee_id, status, pair_key, created_at, updated_at
		   FROM friendships WHERE id = $1`, id)
	f, err := scanFriendship(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca pertemanan: %w", err)
	}
	return f, nil
}

func (s *PostgresStore) GetFriendshipByPair(ctx context.Context, playerA, playerB int64) (*Friendship, error) {
	row := s.db.QueryRowContext(ctx,
		`SELECT id, requester_id, addressee_id, status, pair_key, created_at, updated_at
		   FROM friendships WHERE pair_key = $1`, pairKey(playerA, playerB))
	f, err := scanFriendship(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("membaca pertemanan berdasarkan pasangan: %w", err)
	}
	return f, nil
}

func (s *PostgresStore) SetFriendshipStatus(ctx context.Context, id int64, status string) (*Friendship, error) {
	if status != FriendshipAccepted && status != FriendshipDeclined {
		return nil, ErrInvalidFriendshipTransition
	}
	row := s.db.QueryRowContext(ctx,
		`UPDATE friendships SET status = $1, updated_at = now()
		  WHERE id = $2 AND status = $3
		  RETURNING id, requester_id, addressee_id, status, pair_key, created_at, updated_at`,
		status, id, FriendshipPending)
	f, err := scanFriendship(row)
	if errors.Is(err, sql.ErrNoRows) {
		// Bedakan tidak ada sama sekali vs sudah tidak pending.
		if _, cariErr := s.GetFriendship(ctx, id); errors.Is(cariErr, ErrNotFound) {
			return nil, ErrNotFound
		} else if cariErr != nil {
			return nil, fmt.Errorf("membaca pertemanan saat transisi status: %w", cariErr)
		}
		return nil, ErrInvalidFriendshipTransition
	}
	if err != nil {
		return nil, fmt.Errorf("memperbarui status pertemanan: %w", err)
	}
	return f, nil
}

func (s *PostgresStore) ListFriendRequests(ctx context.Context, playerID int64) ([]*Friendship, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, requester_id, addressee_id, status, pair_key, created_at, updated_at
		   FROM friendships
		  WHERE addressee_id = $1 AND status = $2
		  ORDER BY id ASC`, playerID, FriendshipPending)
	if err != nil {
		return nil, fmt.Errorf("membaca permintaan pertemanan: %w", err)
	}
	defer rows.Close()

	daftar := make([]*Friendship, 0)
	for rows.Next() {
		f, err := scanFriendship(rows)
		if err != nil {
			return nil, fmt.Errorf("membaca baris permintaan pertemanan: %w", err)
		}
		daftar = append(daftar, f)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("membaca permintaan pertemanan: %w", err)
	}
	return daftar, nil
}

func (s *PostgresStore) ListFriends(ctx context.Context, playerID int64) ([]*Player, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT p.id, p.username, p.email, p.display_name, p.password_hash, p.rating, p.wins, p.losses, p.draws, p.created_at
		   FROM friendships f
		   JOIN players p ON p.id = CASE WHEN f.requester_id = $1 THEN f.addressee_id ELSE f.requester_id END
		  WHERE f.status = $2 AND (f.requester_id = $1 OR f.addressee_id = $1)
		  ORDER BY f.id ASC`, playerID, FriendshipAccepted)
	if err != nil {
		return nil, fmt.Errorf("membaca daftar teman: %w", err)
	}
	defer rows.Close()

	daftar := make([]*Player, 0)
	for rows.Next() {
		p, err := scanPlayer(rows)
		if err != nil {
			return nil, fmt.Errorf("membaca baris teman: %w", err)
		}
		daftar = append(daftar, p)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("membaca daftar teman: %w", err)
	}
	return daftar, nil
}

func (s *PostgresStore) DeleteFriendship(ctx context.Context, id int64) error {
	res, err := s.db.ExecContext(ctx, `DELETE FROM friendships WHERE id = $1`, id)
	if err != nil {
		return fmt.Errorf("menghapus pertemanan: %w", err)
	}
	n, err := res.RowsAffected()
	if err != nil {
		return fmt.Errorf("menghapus pertemanan: %w", err)
	}
	if n == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *PostgresStore) InsertRankingHistory(ctx context.Context, h *RankingHistory) (*RankingHistory, error) {
	row := s.db.QueryRowContext(ctx,
		`INSERT INTO ranking_history (match_id, player_id, rating_before, rating_after, delta)
		 VALUES ($1, $2, $3, $4, $5)
		 RETURNING id, match_id, player_id, rating_before, rating_after, delta, created_at`,
		h.MatchID, h.PlayerID, h.RatingBefore, h.RatingAfter, h.Delta)
	baru, err := scanHistory(row)
	if err != nil {
		return nil, fmt.Errorf("menyimpan riwayat ranking: %w", err)
	}
	return baru, nil
}

func (s *PostgresStore) RankingHistoryByPlayer(ctx context.Context, playerID int64) ([]*RankingHistory, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, match_id, player_id, rating_before, rating_after, delta, created_at
		   FROM ranking_history WHERE player_id = $1
		  ORDER BY created_at DESC, id DESC`, playerID)
	if err != nil {
		return nil, fmt.Errorf("membaca riwayat ranking pemain: %w", err)
	}
	defer rows.Close()

	daftar := make([]*RankingHistory, 0)
	for rows.Next() {
		h, err := scanHistory(rows)
		if err != nil {
			return nil, fmt.Errorf("membaca baris riwayat ranking: %w", err)
		}
		daftar = append(daftar, h)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("membaca riwayat ranking pemain: %w", err)
	}
	return daftar, nil
}

// Ping memeriksahkan konektivitas database untuk /readyz.
func (s *PostgresStore) Ping(ctx context.Context) error {
	return s.db.PingContext(ctx)
}

// Close menutup pool koneksi database.
func (s *PostgresStore) Close() error {
	return s.db.Close()
}
