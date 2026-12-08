// Package httputil berisi helper HTTP bersama untuk semua domain backend
// OpenCue: respons error JSON yang konsisten, decoding body, parameter
// jalur, konteks pemain terautentikasi, logging, dan rate limiting.
//
// Bentuk error selalu {"error":{"code":string,"message":string}} sesuai
// kontrak di backend/api/openapi.yaml. Pesan untuk manusia berbahasa
// Indonesia; code adalah identifier mesin yang stabil.
package httputil

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"

	"opencue/backend/internal/store"
)

// errorBody adalah skema error standar backend.
type errorBody struct {
	Error errorDetail `json:"error"`
}

// errorDetail berisi kode mesin dan pesan yang dapat dibaca manusia.
type errorDetail struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// WriteJSON menulis payload sebagai JSON dengan header yang sesuai.
func WriteJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	// Kegagalan menulis respons tidak dapat dipulihkan di titik ini;
	// koneksi client sudah tidak dapat dipakai untuk respons lain.
	_ = json.NewEncoder(w).Encode(payload)
}

// WriteError menulis respons error standar dalam format JSON.
func WriteError(w http.ResponseWriter, status int, code, message string) {
	WriteJSON(w, status, errorBody{Error: errorDetail{Code: code, Message: message}})
}

// WriteNotFound membalas 404 dengan pesan baku jalur/metode tidak ditemukan.
func WriteNotFound(w http.ResponseWriter) {
	WriteError(w, http.StatusNotFound, "not_found", "jalur atau metode tidak ditemukan")
}

// WriteInternalError membalas 500 generik. Detail kesalahan hanya untuk log
// server, tidak pernah dibocorkan ke client.
func WriteInternalError(w http.ResponseWriter) {
	WriteError(w, http.StatusInternalServerError, "internal_error", "Terjadi kesalahan pada server.")
}

// ErrBodyTooLarge berarti body permintaan melebihi batas ukuran yang
// diberikan ke DecodeJSONWithLimit. Handler dapat memetakannya menjadi
// pesan ukuran yang spesifik bila konteksnya memang punya batas field.
var ErrBodyTooLarge = errors.New("body permintaan melebihi batas ukuran")

// DecodeJSON membaca satu objek JSON dari body permintaan (maks. 1 MiB)
// ke dst. Field tak dikenal diabaikan agar client lama tidak langsung
// rusak; JSON yang rusak/truncated/trailing data menghasilkan error.
func DecodeJSON(r *http.Request, dst any) error {
	return DecodeJSONWithLimit(r, dst, 1<<20)
}

// DecodeJSONWithLimit sama seperti DecodeJSON tetapi dengan batas
// ukuran body maxBytes byte. Body dibaca paling banyak maxBytes+1 byte
// untuk mendeteksi kelebihan secara eksplisit: bila lebih besar,
// dikembalikan ErrBodyTooLarge dan dst tidak disentuh. Dipakai khusus
// endpoint internal hasil server yang replay_json-nya sah hingga
// 1.000.000 karakter sehingga bentuk JSON-nya yang ter-escape dapat
// melewati batas umum 1 MiB; token server sudah diverifikasi handler
// sebelum body dibaca pada endpoint itu.
func DecodeJSONWithLimit(r *http.Request, dst any, maxBytes int64) error {
	if r.Body == nil {
		return errors.New("body permintaan kosong")
	}
	data, err := io.ReadAll(io.LimitReader(r.Body, maxBytes+1))
	if err != nil {
		return err
	}
	if int64(len(data)) > maxBytes {
		return ErrBodyTooLarge
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	if err := dec.Decode(dst); err != nil {
		return err
	}
	// Pastikan tidak ada data JSON kedua/garbage setelah objek pertama.
	var extra any
	if err := dec.Decode(&extra); !errors.Is(err, io.EOF) {
		if err == nil {
			return errors.New("body permintaan berisi lebih dari satu JSON")
		}
		return err
	}
	return nil
}

// ParseIDParam membaca parameter jalur numerik (pola mux Go 1.22, mis.
// {id}). Mengembalikan false bila bukan bilangan bulat positif.
func ParseIDParam(r *http.Request, name string) (int64, bool) {
	id, err := strconv.ParseInt(r.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, false
	}
	return id, true
}

// contextKey adalah tipe kunci konteks yang tidak dapat dipalsukan paket lain.
type contextKey struct{}

var playerContextKey contextKey

// WithPlayer menyimpan pemain terautentikasi (yang dimuat middleware auth
// dari store) ke dalam konteks permintaan.
func WithPlayer(ctx context.Context, player *store.Player) context.Context {
	return context.WithValue(ctx, playerContextKey, player)
}

// PlayerFromContext mengambil pemain terautentikasi dari konteks.
func PlayerFromContext(ctx context.Context) (*store.Player, bool) {
	p, ok := ctx.Value(playerContextKey).(*store.Player)
	return p, ok && p != nil
}

// MustPlayerID mengembalikan ID pemain dari konteks, atau 0 bila tidak ada.
// Handler domain hanya dipanggil setelah middleware RequireAuth, sehingga
// nilai 0 berarti ada kesalahan pemasangan handler (defensive programming).
func MustPlayerID(ctx context.Context) int64 {
	if p, ok := PlayerFromContext(ctx); ok {
		return p.ID
	}
	return 0
}
