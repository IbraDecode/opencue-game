package auth

import (
	"golang.org/x/crypto/bcrypt"
)

// HashPassword membuat bcrypt hash dari kata sandi plaintext. Hash inilah
// yang disimpan (kolom password_hash); plaintext tidak pernah disimpan
// atau dicatat ke log.
func HashPassword(password string) (string, error) {
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
	if err != nil {
		return "", err
	}
	return string(hash), nil
}

// CheckPassword memeriksa plaintext terhadap bcrypt hash tersimpan.
func CheckPassword(hash, password string) bool {
	return bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)) == nil
}
