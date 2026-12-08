// Package auth adalah domain identitas Phase 6 OpenCue: registrasi,
// login, password hashing (bcrypt), token HS256 buatan sendiri, dan
// middleware autentikasi Bearer.
package auth

import (
	"errors"
	"strings"
	"unicode/utf8"
)

// Kriteria validasi register sesuai kontrak API Phase 6.
const (
	passwordMinRunes    = 8
	usernameMinRunes    = 3
	usernameMaxRunes    = 24
	displayNameMaxRunes = 40
)

// NormalizeEmail menormalkan email untuk lookup/penyimpanan: trim spasi
// dan huruf kecil, sehingga "User@X.com" dan "user@x.com" adalah akun sama.
func NormalizeEmail(email string) string {
	return strings.ToLower(strings.TrimSpace(email))
}

// ValidasiRegister memeriksa email, password, dan username dari permintaan
// registrasi. Mengembalikan error berbahasa Indonesia yang menjadi pesan
// respons 400 (pemanggil membungkusnya sebagai validation_error).
func ValidasiRegister(email, password, username string) error {
	if !strings.Contains(email, "@") || strings.HasPrefix(email, "@") || strings.HasSuffix(email, "@") {
		return errors.New("Email harus mengandung '@'.")
	}
	if utf8.RuneCountInString(password) < passwordMinRunes {
		return errors.New("Kata sandi minimal 8 karakter.")
	}
	if !UsernameValid(username) {
		return errors.New("Username harus 3-24 karakter dan hanya boleh berisi huruf, angka, atau underscore.")
	}
	return nil
}

// UsernameValid memeriksa panjang 3..24 rune dan charset [A-Za-z0-9_].
func UsernameValid(username string) bool {
	n := utf8.RuneCountInString(username)
	if n < usernameMinRunes || n > usernameMaxRunes {
		return false
	}
	for _, r := range username {
		switch {
		case r >= 'a' && r <= 'z':
		case r >= 'A' && r <= 'Z':
		case r >= '0' && r <= '9':
		case r == '_':
		default:
			return false
		}
	}
	return true
}

// DisplayNameValid memeriksa display_name tidak melewati 40 rune.
func DisplayNameValid(displayName string) bool {
	return utf8.RuneCountInString(displayName) <= displayNameMaxRunes
}
