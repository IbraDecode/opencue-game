package auth

import (
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"opencue/backend/internal/httputil"
	"opencue/backend/internal/store"
)

// Handler adalah handler domain identitas (register/login) sekaligus
// pemilik middleware RequireAuth.
type Handler struct {
	Store  store.Store
	Secret string
}

type registerRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
	Username string `json:"username"`
}

type loginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

// authResponse adalah bentuk respons register/login yang sukses.
type authResponse struct {
	Token  string        `json:"token"`
	Player *store.Player `json:"player"`
}

// pesanLoginGagal adalah pesan generik login: tidak membocorkan apakah
// email terdaftar atau kata sandi yang salah.
const pesanLoginGagal = "Email atau kata sandi salah."

func (h *Handler) buatToken(player *store.Player) (string, error) {
	return IssueToken(h.Secret, player.ID, player.Email, time.Now())
}

// Register menangani POST /api/v1/auth/register.
func (h *Handler) Register(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	var req registerRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	email := NormalizeEmail(req.Email)
	username := strings.TrimSpace(req.Username)
	if err := ValidasiRegister(email, req.Password, username); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", err.Error())
		return
	}
	hash, err := HashPassword(req.Password)
	if err != nil {
		log.Printf("gagal hash kata sandi register: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	player, err := h.Store.CreatePlayer(r.Context(), &store.Player{
		Email:        email,
		Username:     username,
		PasswordHash: hash,
	})
	if errors.Is(err, store.ErrDuplicateEmail) || errors.Is(err, store.ErrDuplicateUsername) || errors.Is(err, store.ErrDuplicatePlayer) {
		httputil.WriteError(w, http.StatusConflict, "conflict", "Email atau username sudah digunakan.")
		return
	}
	if err != nil {
		log.Printf("gagal menyimpan pemain baru: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	token, err := h.buatToken(player)
	if err != nil {
		log.Printf("gagal menerbitkan token register: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusCreated, authResponse{Token: token, Player: player})
}

// Login menangani POST /api/v1/auth/login.
func (h *Handler) Login(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		httputil.WriteNotFound(w)
		return
	}
	var req loginRequest
	if err := httputil.DecodeJSON(r, &req); err != nil {
		httputil.WriteError(w, http.StatusBadRequest, "validation_error", "Format permintaan tidak valid.")
		return
	}
	player, err := h.Store.GetPlayerByEmail(r.Context(), NormalizeEmail(req.Email))
	if errors.Is(err, store.ErrNotFound) {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", pesanLoginGagal)
		return
	}
	if err != nil {
		log.Printf("gagal membaca pemain saat login: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	if player.PasswordHash == "" || !CheckPassword(player.PasswordHash, req.Password) {
		httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", pesanLoginGagal)
		return
	}
	token, err := h.buatToken(player)
	if err != nil {
		log.Printf("gagal menerbitkan token login: %v", err)
		httputil.WriteInternalError(w)
		return
	}
	httputil.WriteJSON(w, http.StatusOK, authResponse{Token: token, Player: player})
}

// RequireAuth adalah middleware yang memverifikasi header
// "Authorization: Bearer <token>" (signature + exp), memuat pemain dari
// store, dan menyimpannya ke konteks permintaan untuk handler berikutnya.
func (h *Handler) RequireAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := strings.TrimSpace(r.Header.Get("Authorization"))
		if header == "" {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token autentikasi diperlukan.")
			return
		}
		fields := strings.Fields(header)
		if len(fields) != 2 || !strings.EqualFold(fields[0], "Bearer") || fields[1] == "" {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token tidak valid atau telah kedaluwarsa.")
			return
		}
		claims, err := ParseToken(h.Secret, fields[1], time.Now())
		if err != nil {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token tidak valid atau telah kedaluwarsa.")
			return
		}
		player, err := h.Store.GetPlayerByID(r.Context(), claims.Sub)
		if errors.Is(err, store.ErrNotFound) {
			httputil.WriteError(w, http.StatusUnauthorized, "unauthorized", "Token tidak valid atau telah kedaluwarsa.")
			return
		}
		if err != nil {
			log.Printf("gagal memuat pemain dari token: %v", err)
			httputil.WriteInternalError(w)
			return
		}
		next.ServeHTTP(w, r.WithContext(httputil.WithPlayer(r.Context(), player)))
	})
}
