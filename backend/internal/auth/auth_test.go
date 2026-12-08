package auth

import (
	"strings"
	"testing"
	"time"
)

func TestTokenRoundTrip(t *testing.T) {
	now := time.Unix(1_700_000_000, 0).UTC()
	token, err := IssueToken("secret-uji", 42, "uji@contoh.id", now)
	if err != nil {
		t.Fatalf("IssueToken gagal: %v", err)
	}
	if strings.Count(token, ".") != 2 {
		t.Fatalf("token harus 3 bagian dipisah titik: %q", token)
	}
	if strings.Contains(token, "=") {
		t.Fatalf("token base64url tanpa padding tidak boleh mengandung '=': %q", token)
	}
	claims, err := ParseToken("secret-uji", token, now.Add(time.Hour))
	if err != nil {
		t.Fatalf("ParseToken gagal: %v", err)
	}
	if claims.Sub != 42 || claims.Email != "uji@contoh.id" {
		t.Fatalf("klaim = %+v, ingin sub=42 email=uji@contoh.id", claims)
	}
	wantExp := now.Add(7 * 24 * time.Hour).Unix()
	if claims.Exp != wantExp {
		t.Fatalf("exp = %d, ingin %d (7 hari)", claims.Exp, wantExp)
	}
}

func TestTokenRusakDitolak(t *testing.T) {
	now := time.Unix(1_700_000_000, 0).UTC()
	token, err := IssueToken("secret-uji", 42, "uji@contoh.id", now)
	if err != nil {
		t.Fatalf("IssueToken gagal: %v", err)
	}
	parts := strings.Split(token, ".")

	// Signature diubah pada karakter pertama (bit signifikan) -> signature
	// hasil decode berbeda -> harus ditolak.
	sig := []byte(parts[2])
	if sig[0] == 'A' {
		sig[0] = 'B'
	} else {
		sig[0] = 'A'
	}
	rusak := parts[0] + "." + parts[1] + "." + string(sig)
	if _, err := ParseToken("secret-uji", rusak, now); err == nil {
		t.Fatal("token dengan signature diubah harus ditolak")
	}

	// Secret salah.
	if _, err := ParseToken("secret-lain", token, now); err == nil {
		t.Fatal("token dengan secret salah harus ditolak")
	}

	// Struktur rusak.
	for _, j := range []string{"", "abc", "a.b", "a.b.c.d", "..", token + ".x"} {
		if _, err := ParseToken("secret-uji", j, now); err == nil {
			t.Fatalf("token rusak %q harus ditolak", j)
		}
	}
}

func TestTokenKedaluwarsaDitolak(t *testing.T) {
	now := time.Unix(1_700_000_000, 0).UTC()
	// Diterbitkan 8 hari lalu -> exp sudah lewat 1 hari.
	token, err := IssueToken("secret-uji", 42, "uji@contoh.id", now.Add(-8*24*time.Hour))
	if err != nil {
		t.Fatalf("IssueToken gagal: %v", err)
	}
	if _, err := ParseToken("secret-uji", token, now); err != ErrTokenExpired {
		t.Fatalf("ParseToken token kedaluwarsa: err = %v, ingin ErrTokenExpired", err)
	}
	// Tepat pada batas exp juga kedaluwarsa (now >= exp).
	tepat := now.Add(7 * 24 * time.Hour)
	token2, err := IssueToken("secret-uji", 42, "uji@contoh.id", now)
	if err != nil {
		t.Fatalf("IssueToken gagal: %v", err)
	}
	if _, err := ParseToken("secret-uji", token2, tepat); err != ErrTokenExpired {
		t.Fatalf("ParseToken pada tepat exp: err = %v, ingin ErrTokenExpired", err)
	}
}

func TestValidasiRegister(t *testing.T) {
	kasus := []struct {
		nama                string
		email, pass, user   string
		inginErrorDijelasin bool
	}{
		{"valid", "a@b.id", "rahasia123", "user_1", false},
		{"email tanpa @", "bukan-email", "rahasia123", "user_1", true},
		{"email hanya @", "@", "rahasia123", "user_1", true},
		{"password pendek", "a@b.id", "pendek", "user_1", true},
		{"password tepat 8", "a@b.id", "12345678", "user_1", false},
		{"username terlalu pendek", "a@b.id", "rahasia123", "ab", true},
		{"username terlalu panjang", "a@b.id", "rahasia123", strings.Repeat("a", 25), true},
		{"username spasi", "a@b.id", "rahasia123", "user name", true},
		{"username strip", "a@b.id", "rahasia123", "user-name", true},
		{"username underscore angka", "a@b.id", "rahasia123", "u_9", false},
		{"username tepat 24", "a@b.id", "rahasia123", strings.Repeat("a", 24), false},
	}
	for _, k := range kasus {
		err := ValidasiRegister(k.email, k.pass, k.user)
		if k.inginErrorDijelasin && err == nil {
			t.Errorf("%s: ValidasiRegister(%q,%q,%q) = nil, ingin error", k.nama, k.email, k.pass, k.user)
		}
		if !k.inginErrorDijelasin && err != nil {
			t.Errorf("%s: ValidasiRegister = %v, ingin nil", k.nama, err)
		}
	}
}

func TestHashPasswordCheck(t *testing.T) {
	hash, err := HashPassword("rahasia123")
	if err != nil {
		t.Fatalf("HashPassword gagal: %v", err)
	}
	if hash == "rahasia123" || !strings.HasPrefix(hash, "$2") {
		t.Fatalf("hash tidak berformat bcrypt: %q", hash)
	}
	if !CheckPassword(hash, "rahasia123") {
		t.Fatal("CheckPassword dengan kata sandi benar harus true")
	}
	if CheckPassword(hash, "salah12345") {
		t.Fatal("CheckPassword dengan kata sandi salah harus false")
	}
}
