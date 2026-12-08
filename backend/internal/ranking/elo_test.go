package ranking

import "testing"

// Rating sama, menang: delta +16/-16 untuk K=32 (ekspektasi 0.5).
func TestDeltasRatingSamaMenang(t *testing.T) {
	d1, d2 := Deltas(1000, 1000, 1)
	if d1 != 16 || d2 != -16 {
		t.Fatalf("Deltas(1000,1000,menang) = (%d,%d), ingin (16,-16)", d1, d2)
	}
}

// Favorite kalah dari underdog: delta pemenang underdog harus lebih besar
// daripada delta kemenangan pada rating sama.
func TestDeltasUnderdogMenangLebihBesar(t *testing.T) {
	dUnderdog, dFavorite := Deltas(1000, 1200, 1)
	if dUnderdog <= 16 {
		t.Fatalf("delta underdog menang = %d, ingin > 16 (lebih besar dari rating sama)", dUnderdog)
	}
	if dFavorite != -dUnderdog {
		t.Fatalf("delta (%d,%d) harus simetris berlawanan tanda", dUnderdog, dFavorite)
	}
	dFavWin, _ := Deltas(1200, 1000, 1)
	if dFavWin >= dUnderdog {
		t.Fatalf("delta favorite menang (%d) harus < delta underdog menang (%d)", dFavWin, dUnderdog)
	}
}

// Seri pada rating sama: delta 0 untuk kedua pemain.
func TestDeltasSeriRatingSamaNol(t *testing.T) {
	d1, d2 := Deltas(1000, 1000, 0.5)
	if d1 != 0 || d2 != 0 {
		t.Fatalf("Deltas(1000,1000,seri) = (%d,%d), ingin (0,0)", d1, d2)
	}
}

// Seri tidak seimbang: underdog naik, favorite turun.
func TestDeltasSeriTidakSeimbang(t *testing.T) {
	d1, d2 := Deltas(1000, 1200, 0.5)
	if d1 <= 0 || d2 >= 0 {
		t.Fatalf("Deltas(1000,1200,seri) = (%d,%d), ingin underdog positif & favorite negatif", d1, d2)
	}
}
