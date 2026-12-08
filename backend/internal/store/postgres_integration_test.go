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

	// Match tambahan untuk jalur server dua fase di bawah; ID-nya
	// diisi setelah dibuat agar cleanup selalu mencakupnya.
	var match2ID, match3ID int64

	// Bersihkan hanya baris uji ini (urut dependents: history -> match ->
	// player), bukan tabel.
	t.Cleanup(func() {
		cleanCtx := context.Background()
		for _, id := range []int64{match.ID, match2ID, match3ID} {
			if id == 0 {
				continue
			}
			if _, err := st.db.ExecContext(cleanCtx, "DELETE FROM ranking_history WHERE match_id = $1", id); err != nil {
				t.Logf("cleanup peringatan (ranking_history match %d): %v", id, err)
			}
			if _, err := st.db.ExecContext(cleanCtx, "DELETE FROM matches WHERE id = $1", id); err != nil {
				t.Logf("cleanup peringatan (matches %d): %v", id, err)
			}
		}
		if _, err := st.db.ExecContext(cleanCtx, "DELETE FROM players WHERE id IN ($1, $2)", p1.ID, p2.ID); err != nil {
			t.Logf("cleanup peringatan (players): %v", err)
		}
	})

	// P1 menang pada rating sama -> delta +16/-16.
	hasil, err := st.FinishMatch(ctx, match.ID, p1.ID)
	if err != nil {
		t.Fatalf("FinishMatch: %v", err)
	}
	if hasil.Status != StatusFinished || hasil.WinnerID == nil || *hasil.WinnerID != p1.ID ||
		hasil.VerificationStatus != VerificationStatusParticipantConfirmed {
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

	// --- Jalur server dua fase pada PostgresStore ---
	match2, err := st.CreateMatch(ctx, &Match{
		Mode: ModeRanked, Player1ID: p1.ID, Player2ID: p2.ID, Status: StatusPending,
	})
	if err != nil {
		t.Fatalf("CreateMatch kedua: %v", err)
	}
	match2ID = match2.ID
	if match2.VerificationStatus != VerificationStatusUnverified {
		t.Fatalf("match2 baru harus unverified: %+v", match2)
	}

	sebelum1, err := st.GetPlayerByID(ctx, p1.ID)
	if err != nil {
		t.Fatalf("baca p1 sebelum fase server: %v", err)
	}
	sebelum2, err := st.GetPlayerByID(ctx, p2.ID)
	if err != nil {
		t.Fatalf("baca p2 sebelum fase server: %v", err)
	}

	// Fase pertama: perekaman saja, Elo belum diterapkan.
	rekaman, err := st.FinishMatchFromServer(ctx, match2.ID, p2.ID, "hash-rekaman-uji", "sig-rekaman-uji", `{"config_version":2}`, 2)
	if err != nil {
		t.Fatalf("FinishMatchFromServer: %v", err)
	}
	if rekaman.Status != StatusPendingVerification || rekaman.VerificationStatus != VerificationStatusPendingVerification ||
		rekaman.WinnerID == nil || *rekaman.WinnerID != p2.ID ||
		rekaman.ServerWinnerID == nil || *rekaman.ServerWinnerID != p2.ID ||
		rekaman.EloChanges != nil || rekaman.ResultSource != ResultSourceDedicatedServer {
		t.Fatalf("rekaman server tidak sesuai: %+v", rekaman)
	}
	if got, _ := st.GetPlayerByID(ctx, p1.ID); got.Rating != sebelum1.Rating {
		t.Fatalf("rating p1 berubah pada fase perekaman: %d -> %d", sebelum1.Rating, got.Rating)
	}
	if got, _ := st.GetPlayerByID(ctx, p2.ID); got.Rating != sebelum2.Rating {
		t.Fatalf("rating p2 berubah pada fase perekaman: %d -> %d", sebelum2.Rating, got.Rating)
	}

	// Laporan internal kedua dan laporan peserta ditolak pada fase ini.
	if _, err := st.FinishMatchFromServer(ctx, match2.ID, p1.ID, "hash-rekaman-uji", "sig-rekaman-uji", `{"config_version":2}`, 2); !errors.Is(err, ErrMatchFinished) {
		t.Fatalf("FinishMatchFromServer kedua: err=%v, ingin ErrMatchFinished", err)
	}
	if _, _, err := st.ReportResult(ctx, match2.ID, p1.ID, p2.ID); !errors.Is(err, ErrVerificationPending) {
		t.Fatalf("ReportResult saat pending_verification: err=%v, ingin ErrVerificationPending", err)
	}

	// Fase kedua verified: finished/verified dan Elo diterapkan.
	terverifikasi, err := st.ApplyServerVerification(ctx, match2.ID, true)
	if err != nil {
		t.Fatalf("ApplyServerVerification verified: %v", err)
	}
	if terverifikasi.Status != StatusFinished || terverifikasi.VerificationStatus != VerificationStatusVerified ||
		terverifikasi.WinnerID == nil || *terverifikasi.WinnerID != p2.ID || terverifikasi.EloChanges == nil {
		t.Fatalf("hasil verifikasi server tidak sesuai: %+v", terverifikasi)
	}
	if got, _ := st.GetPlayerByID(ctx, p2.ID); got.Rating <= sebelum2.Rating {
		t.Fatalf("rating p2 tidak naik sesudah verifikasi: %d -> %d", sebelum2.Rating, got.Rating)
	}
	if got, _ := st.GetPlayerByID(ctx, p1.ID); got.Rating >= sebelum1.Rating {
		t.Fatalf("rating p1 tidak turun sesudah verifikasi: %d -> %d", sebelum1.Rating, got.Rating)
	}
	// Verifikasi kedua harus ErrVerificationNotPending.
	if _, err := st.ApplyServerVerification(ctx, match2.ID, true); !errors.Is(err, ErrVerificationNotPending) {
		t.Fatalf("ApplyServerVerification kedua: err=%v, ingin ErrVerificationNotPending", err)
	}

	// Match ketiga: verifikasi rejected tidak pernah menerapkan Elo.
	match3, err := st.CreateMatch(ctx, &Match{
		Mode: ModeRanked, Player1ID: p1.ID, Player2ID: p2.ID, Status: StatusPending,
	})
	if err != nil {
		t.Fatalf("CreateMatch ketiga: %v", err)
	}
	match3ID = match3.ID
	sebelum1, _ = st.GetPlayerByID(ctx, p1.ID)
	sebelum2, _ = st.GetPlayerByID(ctx, p2.ID)
	if _, err := st.FinishMatchFromServer(ctx, match3.ID, p1.ID, "hash-rekaman-uji", "sig-rekaman-uji", `{"config_version":2}`, 2); err != nil {
		t.Fatalf("FinishMatchFromServer ketiga: %v", err)
	}
	ditolak, err := st.ApplyServerVerification(ctx, match3.ID, false)
	if err != nil {
		t.Fatalf("ApplyServerVerification rejected: %v", err)
	}
	if ditolak.Status != StatusRejectedVerification || ditolak.VerificationStatus != VerificationStatusRejected || ditolak.EloChanges != nil {
		t.Fatalf("hasil rejected tidak sesuai: %+v", ditolak)
	}
	if got, _ := st.GetPlayerByID(ctx, p1.ID); got.Rating != sebelum1.Rating {
		t.Fatalf("rating p1 berubah padahal rejected: %d -> %d", sebelum1.Rating, got.Rating)
	}
	if got, _ := st.GetPlayerByID(ctx, p2.ID); got.Rating != sebelum2.Rating {
		t.Fatalf("rating p2 berubah padahal rejected: %d -> %d", sebelum2.Rating, got.Rating)
	}
	if _, _, err := st.ReportResult(ctx, match3.ID, p1.ID, p1.ID); !errors.Is(err, ErrVerificationPending) {
		t.Fatalf("ReportResult sesudah rejected: err=%v, ingin ErrVerificationPending", err)
	}
}
