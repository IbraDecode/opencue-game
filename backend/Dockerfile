# syntax=docker/dockerfile:1
# Dockerfile backend OpenCue (Phase 6).
#
# Build multi-stage: hanya biner statis hasil kompilasi Go yang masuk ke
# image akhir berbasis distroless/static. Dependensi Go hanya dua:
# github.com/jackc/pgx/v5 (driver PostgreSQL database/sql) dan
# golang.org/x/crypto/bcrypt; sisanya pustaka standar. go.sum wajib ikut
# agar build memakai versi yang terkunci persis.

FROM golang:1.22-alpine AS builder

WORKDIR /src

COPY go.mod go.sum ./
COPY cmd ./cmd
COPY internal ./internal

RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/api ./cmd/api

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=builder /out/api /api

EXPOSE 8080

USER nonroot

ENTRYPOINT ["/api"]
