package httputil

import (
	"log"
	"net"
	"net/http"
	"sync"
	"time"
)

// statusRecorder membungkus ResponseWriter untuk mencatat status akhir.
type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(status int) {
	if r.status == 0 {
		r.status = status
	}
	r.ResponseWriter.WriteHeader(status)
}

func (r *statusRecorder) Write(p []byte) (int, error) {
	if r.status == 0 {
		r.status = http.StatusOK
	}
	return r.ResponseWriter.Write(p)
}

// Logging mencatat satu baris per permintaan: metode, jalur, status, dan
// durasi. Body permintaan/respons tidak dicatat (dapat berisi kata sandi
// atau token), dan query string tidak dicatat.
func Logging(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mulai := time.Now()
		rec := &statusRecorder{ResponseWriter: w}
		next.ServeHTTP(rec, r)
		status := rec.status
		if status == 0 {
			status = http.StatusOK
		}
		log.Printf("%s %s %d durasi=%s", r.Method, r.URL.Path, status, time.Since(mulai))
	})
}

// rateWindow adalah penghitung jendela tetap untuk satu alamat IP.
type rateWindow struct {
	start time.Time
	count int
}

// RateLimiter adalah limiter in-memory per proses berdasarkan jendela
// tetap per alamat IP client. Ini perlindungan kasar tahap awal (bukan
// pengganti limiter terdistribusi di belakang load balancer); batasnya
// sengaja longgar agar tidak mengganggu client normal.
type RateLimiter struct {
	mu     sync.Mutex
	limit  int
	window time.Duration
	hits   map[string]*rateWindow
}

// NewRateLimiter membuat limiter dengan batas request per jendela waktu.
func NewRateLimiter(limit int, window time.Duration) *RateLimiter {
	return &RateLimiter{limit: limit, window: window, hits: make(map[string]*rateWindow)}
}

func clientIP(r *http.Request) string {
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

// Middleware menolak permintaan yang melewati batas dengan 429.
// Endpoint /healthz dan /readyz dibebaskan agar probe infrastruktur tidak
// ikut ter-throttle.
func (l *RateLimiter) Middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/healthz" || r.URL.Path == "/readyz" {
			next.ServeHTTP(w, r)
			return
		}
		now := time.Now()
		ip := clientIP(r)
		l.mu.Lock()
		// Pangkas entri kedaluwarsa secara oportunistik agar map tidak
		// tumbuh tanpa batas pada proses yang berumur panjang.
		if len(l.hits) > 10000 {
			for k, v := range l.hits {
				if now.Sub(v.start) >= l.window {
					delete(l.hits, k)
				}
			}
		}
		win, ok := l.hits[ip]
		if !ok || now.Sub(win.start) >= l.window {
			l.hits[ip] = &rateWindow{start: now, count: 1}
			l.mu.Unlock()
			next.ServeHTTP(w, r)
			return
		}
		if win.count >= l.limit {
			l.mu.Unlock()
			WriteError(w, http.StatusTooManyRequests, "too_many_requests", "Terlalu banyak permintaan. Coba lagi nanti.")
			return
		}
		win.count++
		l.mu.Unlock()
		next.ServeHTTP(w, r)
	})
}
