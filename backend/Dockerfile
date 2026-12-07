# syntax=docker/dockerfile:1
# Dockerfile fondasi backend OpenCue (Phase 6).
#
# Build multi-stage: hanya biner statis hasil kompilasi Go standar
# yang masuk ke image akhir berbasis distroless/static. Kode saat ini
# hanya memakai pustaka standar Go (net/http dan encoding/json),
# tanpa dependensi eksternal.

FROM golang:1.22-alpine AS builder

WORKDIR /src

COPY go.mod ./
COPY cmd ./cmd
COPY internal ./internal

RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/api ./cmd/api

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=builder /out/api /api

EXPOSE 8080

USER nonroot

ENTRYPOINT ["/api"]
