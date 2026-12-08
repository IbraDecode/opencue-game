// Command api adalah titik masuk backend OpenCue Phase 6: modular
// monolith Go dengan domain auth, profil, pertandingan, matchmaking,
// ranking, dan pertemanan (lihat docs/07-BACKEND.md). Multiplayer
// kompetitif server-authoritative untuk simulasi bola tetap domain
// dedicated server Godot; backend ini mencatat hasil pertandingan
// yang dilaporkan peserta, atau hasil resmi dedicated server lewat
// endpoint internal bertoken (lihat GODOT_SERVER_TOKEN).
//
// Pemilihan penyimpanan: DATABASE_URL terisi -> PostgresStore (dengan
// migrasi idempoten saat startup); kosong -> MemoryStore per proses
// dengan peringatan keras. Port dari env PORT (default 8080).
package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"opencue/backend/internal/auth"
	"opencue/backend/internal/friends"
	"opencue/backend/internal/httputil"
	"opencue/backend/internal/matches"
	"opencue/backend/internal/matchmaking"
	"opencue/backend/internal/players"
	"opencue/backend/internal/rankings"
	"opencue/backend/internal/store"
)

type healthzResponse struct {
	Status string `json:"status"`
}

// healthz menangani GET /healthz (liveness): selalu ok selama proses hidup.
func healthz(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		httputil.WriteNotFound(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, healthzResponse{Status: "ok"})
}

// readyz menangani GET /readyz (readiness): melakukan Ping ke store.
// Dengan DATABASE_URL berarti Ping PostgreSQL; tanpa DATABASE_URL berarti
// store memori yang selalu siap. Gagal ping membalas 503.
func readyz(st store.Store) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			httputil.WriteNotFound(w)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		if err := st.Ping(ctx); err != nil {
			log.Printf("readyz gagal ping penyimpanan: %v", err)
			httputil.WriteError(w, http.StatusServiceUnavailable, "not_ready", "Layanan backend belum siap.")
			return
		}
		httputil.WriteJSON(w, http.StatusOK, healthzResponse{Status: "ok"})
	}
}

// buildHandler merakit handler dengan token server internal dibaca
// dari lingkungan (GODOT_SERVER_TOKEN) pada saat buildHandler dipanggil.
func buildHandler(st store.Store, secret string) http.Handler {
	return buildHandlerWithServerToken(st, secret, strings.TrimSpace(os.Getenv("GODOT_SERVER_TOKEN")))
}

// buildHandlerWithServerToken merakit mux stdlib (pola Go 1.22) beserta
// handler semua domain. Semua endpoint /api/v1/* selain register/login
// dilindungi middleware RequireAuth. Routing memakai pola {id} Go 1.22;
// pemeriksaan metode dilakukan per handler agar metode yang salah
// membalas 404 JSON sesuai perilaku fondasi. Endpoint
// /internal/matches/{id}/result, /internal/matches/{id}/verify,
// /internal/matches/{id}/assignment, dan
// /internal/matches/{id}/replay sengaja di luar /api/v1 dan tanpa
// Bearer pemain: semuanya memakai header X-Server-Token
// (serverToken); token kosong berarti endpoint itu nonaktif (503).
func buildHandlerWithServerToken(st store.Store, secret string, serverToken string) http.Handler {
	authHandler := &auth.Handler{Store: st, Secret: secret}
	playersHandler := &players.Handler{Store: st}
	matchesHandler := &matches.Handler{Store: st, ServerToken: serverToken}
	mmHandler := &matchmaking.Handler{Service: matchmaking.NewMatchmaker(st)}
	rankingsHandler := &rankings.Handler{Store: st}
	friendsHandler := &friends.Handler{Store: st}

	protected := func(next http.HandlerFunc) http.Handler {
		return authHandler.RequireAuth(next)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", healthz)
	mux.HandleFunc("/readyz", readyz(st))
	mux.HandleFunc("/api/v1/auth/register", authHandler.Register)
	mux.HandleFunc("/api/v1/auth/login", authHandler.Login)
	mux.Handle("/api/v1/players/me", protected(playersHandler.Me))
	mux.Handle("/api/v1/players/{id}", protected(playersHandler.GetByID))
	mux.Handle("/api/v1/players/{id}/matches", protected(playersHandler.ListMatches))
	mux.Handle("/api/v1/matches", protected(matchesHandler.Create))
	mux.Handle("/api/v1/matches/{id}/result", protected(matchesHandler.Result))
	mux.Handle("/api/v1/matches/{id}/assignment", protected(matchesHandler.Assignment))
	mux.Handle("/api/v1/matchmaking/queue", protected(mmHandler.Queue))
	mux.Handle("/api/v1/matchmaking/status", protected(mmHandler.StatusHandler))
	mux.Handle("/api/v1/rankings", protected(rankingsHandler.List))
	mux.Handle("/api/v1/friends/requests", protected(friendsHandler.Requests))
	mux.Handle("/api/v1/friends/requests/{id}/accept", protected(friendsHandler.AcceptRequest))
	mux.Handle("/api/v1/friends/requests/{id}/decline", protected(friendsHandler.DeclineRequest))
	mux.Handle("/api/v1/friends", protected(friendsHandler.ListFriends))
	mux.Handle("/api/v1/friends/{player_id}", protected(friendsHandler.DeleteFriend))
	mux.HandleFunc("/internal/matches/{id}/result", matchesHandler.InternalResult)
	mux.HandleFunc("/internal/matches/{id}/verify", matchesHandler.InternalVerify)
	mux.HandleFunc("/internal/matches/{id}/assignment", matchesHandler.InternalAssignment)
	mux.HandleFunc("/internal/matches/{id}/replay", matchesHandler.InternalReplay)
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		httputil.WriteNotFound(w)
	})

	limiter := httputil.NewRateLimiter(1200, time.Minute)
	return httputil.Logging(limiter.Middleware(mux))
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
	secret, memakaiDefault := auth.SecretFromEnv()
	if memakaiDefault && os.Getenv("OPENCUE_DEV_MODE") != "1" {
		log.Fatalf("AUTH_SECRET wajib disetel dari secret manager, atau OPENCUE_DEV_MODE=1 khusus development lokal. Server menolak memakai secret default yang terpublikasi di repo.")
	}
	if memakaiDefault {
		log.Printf("PERINGATAN KERAS: OPENCUE_DEV_MODE=1 dengan AUTH_SECRET kosong — memakai secret dev default yang terpublikasi. JANGAN dipakai di luar localhost.")
	}

	databaseURL := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	var st store.Store
	if databaseURL != "" {
		pg, err := store.NewPostgresStore(databaseURL)
		if err != nil {
			log.Fatalf("backend OpenCue gagal membuka PostgreSQL: %v", err)
		}
		defer pg.Close()
		st = pg
		log.Printf("backend OpenCue memakai PostgreSQL sebagai penyimpanan")
	} else {
		st = store.NewMemoryStore()
		log.Printf("PERINGATAN KERAS: DATABASE_URL kosong — memakai STORE MEMORI per proses. Semua data hilang saat proses berhenti. Hanya untuk pengembangan/tes lokal.")
	}

	port := portDariEnv()
	server := &http.Server{
		Addr:              ":" + port,
		Handler:           buildHandler(st, secret),
		ReadHeaderTimeout: 5 * time.Second,
	}

	log.Printf("backend OpenCue mendengarkan pada port %s", port)
	if err := server.ListenAndServe(); err != nil {
		log.Fatalf("backend OpenCue berhenti: %v", err)
	}
}
