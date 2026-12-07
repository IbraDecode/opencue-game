// Command api adalah titik masuk fondasi backend OpenCue (Phase 6).
//
// Status saat ini: hanya menyediakan pemeriksaan kesehatan `GET /healthz`.
// Endpoint domain (autentikasi, profil, pertandingan, matchmaking, dan
// ranking) BELUM DIIMPLEMENTASIKAN dan sengaja tidak disediakan di sini
// agar tidak menimbulkan kesan bahwa fitur tersebut sudah tersedia.
// Lihat docs/07-BACKEND.md untuk rancangan domain Phase 6.
package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"strings"
	"time"
)

// healthzResponse adalah bentuk JSON yang dikembalikan oleh GET /healthz.
type healthzResponse struct {
	Status string `json:"status"`
}

// errorBody adalah skema error standar fondasi backend.
// Skema ini juga dinyatakan di backend/api/openapi.yaml (Error).
type errorBody struct {
	Error errorDetail `json:"error"`
}

// errorDetail berisi kode mesin dan pesan yang dapat dibaca manusia.
type errorDetail struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// handler adalah handler HTTP utama fondasi backend.
//
// Hanya `GET /healthz` yang berhasil. Jalur lain dan metode selain GET
// membalas 404 sesuai cakupan fondasi saat ini.
func handler(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/healthz" || r.Method != http.MethodGet {
		writeError(w, http.StatusNotFound, "not_found", "jalur atau metode tidak ditemukan")
		return
	}

	writeJSON(w, http.StatusOK, healthzResponse{Status: "ok"})
}

// writeError menulis respons error standar dalam format JSON.
func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, errorBody{Error: errorDetail{Code: code, Message: message}})
}

// writeJSON menulis payload sebagai JSON dengan header yang sesuai.
func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	// Kegagalan menulis respons tidak dapat dipulihkan di titik ini;
	// koneksi client sudah menjadi tidak dapat dipakai untuk respons lain.
	_ = json.NewEncoder(w).Encode(payload)
}

// portDariEnv membaca PORT dari lingkungan dan memakai 8080 bila kosong.
func portDariEnv() string {
	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		return "8080"
	}
	return port
}

func main() {
	port := portDariEnv()

	server := &http.Server{
		Addr:              ":" + port,
		Handler:           http.HandlerFunc(handler),
		ReadHeaderTimeout: 5 * time.Second,
	}

	log.Printf("backend OpenCue (fondasi) mendengarkan pada port %s", port)
	if err := server.ListenAndServe(); err != nil {
		log.Fatalf("backend OpenCue berhenti: %v", err)
	}
}
