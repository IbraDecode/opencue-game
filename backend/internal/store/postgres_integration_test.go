package store

import (
	"context"
	"errors"
	"fmt"
	"os"
	"testing"
	"time"
)

// TestPostgresIntegration adalah tes integrasi PostgreSQL nyata.
//
// TANPA build tag khusus: tes ini di-skip bila env TEST_DATABASE_URL
// kosong, sehingga `go test ./...` biasa tetap hijau tanpa database.
// Untuk menjalankannya, sediakan PostgreSQL yang dapat dijangkau lalu:
//
//	TEST_DATABASE_URL=postgres://user:pass@host:5432/dbname?sslmode=disable \
//	  go test ./internal/store/ -run TestPostgresIntegration -v
//
// Data uji memakai email unik berawalan "test-phase6-" (unik per nano-waktu)
// dan dibersihkan baris per baris lewat t.Cleanup; tabel tidak pernah
// di-drop/di-truncate.
func TestPostgresIntegration(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL kosong — tes integrasi PostgreSQL di-skip")
	}
	ctx := context.Background()

	st, err := NewPostgresStore(dsn)
	if err != nil {
		t.Fatalf("membuka PostgresStore: %v", err)
	}
	// Urutan cleanup (LIFO): cleanup penghapusan data didaftarkan kemudian
	// (setelah match dibuat) sehingga ia berjalan SEBELUM penutupan db ini.
	// Jangan memakai defer st.Close(): defer berjalan saat fungsi tes
	// return, sebelum seluruh t.Cleanup, sehingga penghapusan data akan
	// melihat "sql: database is closed".
	t.Cleanup(func() { _ = st.Close() })

	prefix := fmt.Sprintf("test-phase6-%d", time.Now().UnixNano())
	email1 := prefix + "-a@contoh.id"
	email2 := prefix + "-b@contoh.id"

	p1, err := st.CreatePlayer(ctx, &Player{
		Email: email1, Username: prefix + "-a", PasswordHash: "hash-uji-a", Rating: RatingAwal,
	})
	if err != nil {
		t.Fatalf("CreatePlayer p1: %v", err)
	}
	p2, err := st.CreatePlayer(ctx, &Player{
		Email: email2, Username: prefix + "-b", PasswordHash: "hash-uji-b", Rating: RatingAwal,
	})
	if err != nil {
		t.Fatalf("CreatePlayer p2: %v", err)
	}
	match, err := st.CreateMatch(ctx, &Match{
		Mode: ModeRanked, Player1ID: p1.ID, Player2ID: p2.ID, Status: StatusPending,
	})
	if err != nil {
		t.Fatalf("CreateMatch: %v", err)
	}

	// Bersihkan hanya baris uji ini (urut dependents: history -> match ->
	// player), bukan tabel.
	t.Cleanup(func() {
		cleanCtx := context.Background()
		for _, stmt := range []struct {
			sql  string
			args []any
		}{
			{"DELETE FROM ranking_history WHERE match_id = $1", []any{match.ID}},
			{"DELETE FROM matches WHERE id = $1", []any{match.ID}},
			{"DELETE FROM players WHERE id IN ($1, $2)", []any{p1.ID, p2.ID}},
		} {
			if _, err := st.db.ExecContext(cleanCtx, stmt.sql, stmt.args...); err != nil {
				t.Logf("cleanup peringatan (%s): %v", stmt.sql, err)
			}
		}
	})

	// P1 menang pada rating sama -> delta +16/-16.
	hasil, err := st.FinishMatch(ctx, match.ID, p1.ID)
	if err != nil {
		t.Fatalf("FinishMatch: %v", err)
	}
	if hasil.Status != StatusFinished || hasil.WinnerID == nil || *hasil.WinnerID != p1.ID {
		t.Fatalf("hasil FinishMatch tidak sesuai: %+v", hasil)
	}
	if hasil.EloChanges[p1.ID] != 16 || hasil.EloChanges[p2.ID] != -16 {
		t.Fatalf("elo_changes = %v, ingin p1:+16 p2:-16", hasil.EloChanges)
	}

	// Baca balik rating & statistik dari database.
	got1, err := st.GetPlayerByID(ctx, p1.ID)
	if err != nil {
		t.Fatalf("GetPlayerByID p1: %v", err)
	}
	if got1.Rating != 1016 || got1.Wins != 1 || got1.Losses != 0 {
		t.Fatalf("p1 setelah menang: rating=%d wins=%d losses=%d, ingin 1016/1/0", got1.Rating, got1.Wins, got1.Losses)
	}
	got2, err := st.GetPlayerByID(ctx, p2.ID)
	if err != nil {
		t.Fatalf("GetPlayerByID p2: %v", err)
	}
	if got2.Rating != 984 || got2.Losses != 1 || got2.Wins != 0 {
		t.Fatalf("p2 setelah kalah: rating=%d wins=%d losses=%d, ingin 984/0/1", got2.Rating, got2.Wins, got2.Losses)
	}

	// Riwayat ranking tercatat untuk kedua pemain.
	hist1, err := st.RankingHistoryByPlayer(ctx, p1.ID)
	if err != nil {
		t.Fatalf("RankingHistoryByPlayer p1: %v", err)
	}
	if len(hist1) != 1 || hist1[0].MatchID != match.ID || hist1[0].RatingBefore != 1000 ||
		hist1[0].RatingAfter != 1016 || hist1[0].Delta != 16 {
		t.Fatalf("riwayat p1 salah: %+v", hist1)
	}
	hist2, err := st.RankingHistoryByPlayer(ctx, p2.ID)
	if err != nil {
		t.Fatalf("RankingHistoryByPlayer p2: %v", err)
	}
	if len(hist2) != 1 || hist2[0].RatingBefore != 1000 || hist2[0].RatingAfter != 984 || hist2[0].Delta != -16 {
		t.Fatalf("riwayat p2 salah: %+v", hist2)
	}

	// Finish kedua harus ditolak ErrMatchFinished (semantik transaksional).
	if _, err := st.FinishMatch(ctx, match.ID, p2.ID); !errors.Is(err, ErrMatchFinished) {
		t.Fatalf("FinishMatch kedua: err=%v, ingin ErrMatchFinished", err)
	}
}
