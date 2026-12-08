package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"time"
)

// Token adalah JWT-like HS256 buatan sendiri (tanpa library JWT):
// header.payload.sig, ketiganya base64url tanpa padding, sig =
// HMAC-SHA256(secret, header+"."+payload). Klaim: sub (ID pemain),
// email, iat, exp (7 hari setelah iat).
//
// Keterbatasan yang disadari: tidak ada daftar blokir/revocation, tidak
// ada refresh token, dan algoritme dikunci HS256 oleh verifikator di sini
// (header alg selain HS256 ditolak). Secret wajib berasal dari env
// AUTH_SECRET di produksi; lihat SecretFromEnv.
const (
	// DefaultDevSecret dipakai HANYA bila AUTH_SECRET kosong saat
	// pengembangan lokal. main.go mencatat peringatan keras bila ini terpakai.
	DefaultDevSecret = "opencue-dev-secret-jangan-dipakai-di-produksi"
	// masaToken adalah umur token sejak diterbitkan.
	masaToken = 7 * 24 * time.Hour
)

var (
	// ErrTokenInvalid berarti struktur, signature, atau alg token tidak valid.
	ErrTokenInvalid = errors.New("token tidak valid")
	// ErrTokenExpired berarti token melewati exp.
	ErrTokenExpired = errors.New("token telah kedaluwarsa")
)

type tokenHeader struct {
	Alg string `json:"alg"`
	Typ string `json:"typ"`
}

// Claims adalah isi payload token.
type Claims struct {
	Sub   int64  `json:"sub"`
	Email string `json:"email"`
	Iat   int64  `json:"iat"`
	Exp   int64  `json:"exp"`
}

// SecretFromEnv membaca AUTH_SECRET. Bila kosong, mengembalikan secret dev
// default beserta usingDefault=true agar pemanggil mencatat peringatan.
func SecretFromEnv() (secret string, usingDefault bool) {
	if s := strings.TrimSpace(os.Getenv("AUTH_SECRET")); s != "" {
		return s, false
	}
	return DefaultDevSecret, true
}

func tandatangani(secret, data string) []byte {
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(data))
	return mac.Sum(nil)
}

// IssueToken menerbitkan token untuk pemain pada waktu now.
func IssueToken(secret string, playerID int64, email string, now time.Time) (string, error) {
	header := tokenHeader{Alg: "HS256", Typ: "JWT"}
	claims := Claims{
		Sub:   playerID,
		Email: email,
		Iat:   now.Unix(),
		Exp:   now.Add(masaToken).Unix(),
	}
	headerJSON, err := json.Marshal(header)
	if err != nil {
		return "", err
	}
	claimsJSON, err := json.Marshal(claims)
	if err != nil {
		return "", err
	}
	enc := base64.RawURLEncoding
	kiri := enc.EncodeToString(headerJSON) + "." + enc.EncodeToString(claimsJSON)
	sig := enc.EncodeToString(tandatangani(secret, kiri))
	return kiri + "." + sig, nil
}

// ParseToken memverifikasi signature (HMAC konstan-waktu hmac.Equal) dan
// masa berlaku token pada waktu now. Algoritme selain HS256 ditolak
// sebelum payload dipercaya.
func ParseToken(secret, token string, now time.Time) (*Claims, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] == "" || parts[1] == "" || parts[2] == "" {
		return nil, ErrTokenInvalid
	}
	enc := base64.RawURLEncoding

	headerJSON, err := enc.DecodeString(parts[0])
	if err != nil {
		return nil, ErrTokenInvalid
	}
	var header tokenHeader
	if err := json.Unmarshal(headerJSON, &header); err != nil || header.Alg != "HS256" {
		return nil, ErrTokenInvalid
	}

	sig, err := enc.DecodeString(parts[2])
	if err != nil {
		return nil, ErrTokenInvalid
	}
	if !hmac.Equal(sig, tandatangani(secret, parts[0]+"."+parts[1])) {
		return nil, ErrTokenInvalid
	}

	payloadJSON, err := enc.DecodeString(parts[1])
	if err != nil {
		return nil, ErrTokenInvalid
	}
	var claims Claims
	if err := json.Unmarshal(payloadJSON, &claims); err != nil {
		return nil, ErrTokenInvalid
	}
	if claims.Sub <= 0 || claims.Exp == 0 {
		return nil, ErrTokenInvalid
	}
	if now.Unix() >= claims.Exp {
		return nil, ErrTokenExpired
	}
	return &claims, nil
}
