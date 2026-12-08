// Package ranking berisi perhitungan Elo untuk rating pemain ranked.
//
// Formula klasik dengan faktor K=32 tetap (disepakati untuk sprint
// Phase 6 ini): expected score pemain A melawan B adalah
// 1 / (1 + 10^((ratingB-ratingA)/400)), lalu delta = round(K*(skor-ekspektasi)).
// Pembulatan memakai math.Round (half away from zero). Fungsi di paket ini
// murni matematis: tanpa I/O, tanpa penyimpanan.
package ranking

import (
	"math"
)

// FaktorK adalah faktor K Elo yang dipakai backend OpenCue.
const FaktorK = 32

// ExpectedScore mengembalikan skor harapan (0..1) pemain dengan ratingA
// melawan pemain dengan ratingB.
func ExpectedScore(ratingA, ratingB int) float64 {
	return 1.0 / (1.0 + math.Pow(10, float64(ratingB-ratingA)/400.0))
}

// Deltas menghitung delta rating untuk kedua pemain dalam satu pertandingan.
//
// score1 adalah skor pemain pertama: 1 = menang, 0 = kalah, 0.5 = seri.
// Skor pemain kedua selalu 1-score1. Mengembalikan (delta pemain1,
// delta pemain2) yang berjumlah nol (sistem tertutup) setelah pembulatan
// dalam hampir semua kasus; pembulatan dapat menyisakan selisih 1 poin
// pada kasus ekspektasi sangat asimetris, dan itu diterima apa adanya.
func Deltas(rating1, rating2 int, score1 float64) (int, int) {
	score2 := 1 - score1
	delta1 := int(math.Round(float64(FaktorK) * (score1 - ExpectedScore(rating1, rating2))))
	delta2 := int(math.Round(float64(FaktorK) * (score2 - ExpectedScore(rating2, rating1))))
	return delta1, delta2
}
