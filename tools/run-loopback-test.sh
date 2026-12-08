#!/usr/bin/env bash
# Menjalankan uji loopback server authoritative Phase 5 secara headless:
# mulai server (game/server/server_main.tscn), tunggu SERVER_READY, lalu
# jalankan probe P1 (break) dan P2 (tembakan ilegal harus ditolak
# server, lalu reconnect token best-effort) dari
# tests/server/probe_client.tscn, dilanjutkan probe klien ketiga
# (bad, harus ditolak karena lobby penuh) secara foreground.
# Mencari biner Godot seperti tools/run-rules-tests.sh.
# Exit code probe diteruskan apa adanya; kegagalan prasyarat (berkas
# server/klien belum ada) dilaporkan sebagai BELUM TERVERIFIKASI (exit 2).
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

GODOT_BIN="${GODOT_BIN:-}"
if [ -z "$GODOT_BIN" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot)"
  elif command -v godot4 >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot4)"
  elif [ -x /tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64 ]; then
    GODOT_BIN=/tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64
  else
    echo "ERROR: biner Godot tidak ditemukan." >&2
    echo "Pasang Godot 4.x (https://godotengine.org/download/) atau set GODOT_BIN." >&2
    exit 2
  fi
fi

# Import headless dulu (wajib) agar class_name MultiplayerClient terdaftar
# di cache global sebelum server/probe dijalankan.
if ! GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >/dev/null 2>&1; then
  echo "ERROR: import headless proyek game/ gagal; class klien tidak bisa dipastikan terdaftar." >&2
  exit 2
fi

PORT="${OPENCUE_PORT:-17000}"
case "$PORT" in
  ''|*[!0-9]*)
    echo "ERROR: OPENCUE_PORT tidak valid: '$PORT'" >&2
    exit 2
    ;;
esac

# Prasyarat kontrak Phase 5 (milik Server Engineer + Game Developer).
MISSING=""
for required in \
  "$ROOT/game/server/server_main.tscn" \
  "$ROOT/game/server/server_main.gd" \
  "$ROOT/game/server/multiplayer_client.gd" \
  "$ROOT/tests/server/probe_client.tscn" \
  "$ROOT/tests/server/probe_client.gd"
do
  if [ ! -f "$required" ]; then
    MISSING="$MISSING $required"
  fi
done
if [ -n "$MISSING" ]; then
  echo "LOOPBACK_BELUM_TERVERIFIKASI: berkas prasyarat belum tersedia:$MISSING" >&2
  echo "Probe tidak dijalankan; ini bukan kegagalan probe." >&2
  exit 2
fi

mkdir -p /tmp/opencode
SERVER_LOG=/tmp/opencode/loopback-server.log
: > "$SERVER_LOG"

echo "=== Uji loopback OpenCue (port $PORT, log server: $SERVER_LOG) ==="
echo "--- Memulai server authoritative ---"
OPENCUE_PORT="$PORT" "$GODOT_BIN" --headless --path "$ROOT/game" res://server/server_main.tscn >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!
# Hanya PID server yang dimulai skrip ini yang dibunuh (bukan proses lain).
trap 'kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true' EXIT

# Tunggu kemunculan SERVER_READY di log server, maks ~30 detik
# (150 iterasi x sleep 0.2). Bila server mati lebih dulu, gagalkan dini.
READY=""
for _ in $(seq 1 150); do
  if grep -q "SERVER_READY" "$SERVER_LOG" 2>/dev/null; then
    READY="ya"
    break
  fi
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    break
  fi
  sleep 0.2
done

if [ -z "$READY" ]; then
  echo "ERROR: SERVER_READY tidak muncul di log server (port $PORT)." >&2
  echo "--- Isi log server ($SERVER_LOG) ---" >&2
  cat "$SERVER_LOG" >&2
  exit 2
fi
echo "SERVER_READY terdeteksi pada port $PORT."

echo "--- Menjalankan probe klien pemain 1 ---"
# Lokasi probe: tests/server/ di root repo (disepakati), dijalankan sebagai
# path berkas absolut; ext_resource di probe_client.tscn memakai path
# relatif "probe_client.gd" terhadap folder scene (bentuk res://tests/...
# menunjuk ke game/tests/... yang tidak ada). Bila suatu saat probe berada
# di dalam proyek game/, bentuk res://tests/server/... dipakai.
if [ -f "$ROOT/game/tests/server/probe_client.tscn" ]; then
  PROBE_SCENE="res://tests/server/probe_client.tscn"
else
  PROBE_SCENE="$ROOT/tests/server/probe_client.tscn"
fi

# Dua proses klien utama: P1 aktif (slot 1, mengirim break) harus
# terhubung lebih dulu agar mendapat slot 1; P2 (slot 2) melengkapi
# lobby sehingga server memulai pertandingan (both_connected), lalu
# segera mengirim satu tembakan ilegal yang harus ditolak server.
# Sesudah P2 terhubung, probe klien ketiga (bad) dijalankan foreground
# sampai selesai sebelum runner menunggu P1/P2 selesai; bad harus
# ditolak karena lobby sudah penuh, dan kegagalan bad adalah
# kegagalan uji keseluruhan.
P1_LOG=/tmp/opencode/loopback-probe-p1.log
P2_LOG=/tmp/opencode/loopback-probe-p2.log
BAD_LOG=/tmp/opencode/loopback-probe-bad.log
: > "$P1_LOG"
: > "$P2_LOG"
: > "$BAD_LOG"
# Berkas tanda koordinasi deterministik: P2 menulisnya sesudah
# server_error atas tembakan ilegalnya diterima; P1 menunggu berkas
# ini sebelum mengirim break. Tanpa itu urutan RPC balapan dan
# break P1 bisa membalik giliran ke P2 sebelum ilegal P2 diproses.
SIGNAL_FILE=/tmp/opencode/loopback-p2-illegal-ok.flag
rm -f "$SIGNAL_FILE"
# Berkas rilis P1: P1 ditahan tetap terhubung sesudah break sukses
# sampai P2 menulis berkas ini (sesudah reconnect/match_state atau
# akhir probe-nya), agar join ulang P2 mengklaim slot 2 cadangannya.
RELEASE_FILE=/tmp/opencode/loopback-p2-reconnect-done.flag
rm -f "$RELEASE_FILE"
OPENCUE_PORT="$PORT" OPENCUE_ROLE=p1 OPENCUE_PROBE_SIGNAL_FILE="$SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$P1_LOG" 2>&1 &
P1_PID=$!
SLOT1_READY=""
for _ in $(seq 1 150); do
  if grep -q "PROBE_SLOT_OK" "$P1_LOG" 2>/dev/null; then
    SLOT1_READY="ya"
    break
  fi
  if ! kill -0 "$P1_PID" 2>/dev/null; then
    break
  fi
  sleep 0.2
done
if [ -z "$SLOT1_READY" ]; then
  echo "ERROR: probe P1 tidak mendapat slot (log P1):" >&2
  cat "$P1_LOG" >&2
  kill "$P1_PID" 2>/dev/null || true
  exit 2
fi
OPENCUE_PORT="$PORT" OPENCUE_ROLE=p2 OPENCUE_PROBE_SIGNAL_FILE="$SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$P2_LOG" 2>&1 &
P2_PID=$!
# Tunggu slot P2 di log P2 (maks ~30 detik: 150 iterasi x sleep 0.2)
# sebelum probe bad dijalankan; lobby wajib sudah penuh oleh P1+P2.
SLOT2_READY=""
for _ in $(seq 1 150); do
  if grep -q "PROBE_SLOT_OK" "$P2_LOG" 2>/dev/null; then
    SLOT2_READY="ya"
    break
  fi
  if ! kill -0 "$P2_PID" 2>/dev/null; then
    break
  fi
  sleep 0.2
done
if [ -z "$SLOT2_READY" ]; then
  echo "ERROR: probe P2 tidak mendapat slot (log P2):" >&2
  cat "$P2_LOG" >&2
  kill "$P1_PID" "$P2_PID" 2>/dev/null || true
  exit 2
fi
# Probe klien ketiga (bad) foreground sampai selesai SEBELUM runner
# menunggu P1/P2; exit bad dilaporkan eksplisit dan kegagalannya
# menggagalkan uji keseluruhan.
echo "--- Menjalankan probe klien ketiga (bad, foreground) ---"
OPENCUE_PORT="$PORT" OPENCUE_ROLE=bad timeout 60 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$BAD_LOG" 2>&1
BAD_EXIT=$?
echo "--- Log probe BAD ---"
cat "$BAD_LOG"
echo "PROBE_BAD_EXIT=$BAD_EXIT"
if [ "$BAD_EXIT" -ne 0 ]; then
  echo "PROBE_BAD_GAGAL exit=$BAD_EXIT (kegagalan uji keseluruhan)" >&2
fi
wait "$P1_PID"
P1_EXIT=$?
wait "$P2_PID"
P2_EXIT=$?
echo "--- Log probe P1 ---"
cat "$P1_LOG"
echo "--- Log probe P2 ---"
cat "$P2_LOG"
if [ "$P1_EXIT" -ne 0 ]; then
  PROBE_EXIT="$P1_EXIT"
elif [ "$P2_EXIT" -ne 0 ]; then
  PROBE_EXIT="$P2_EXIT"
else
  PROBE_EXIT="$BAD_EXIT"
fi

if [ "$PROBE_EXIT" -ne 0 ]; then
  echo "--- Probe gagal (P1=$P1_EXIT P2=$P2_EXIT BAD=$BAD_EXIT). Akhir log server: ---" >&2
  tail -n 100 "$SERVER_LOG" >&2
fi

echo "=== Uji loopback selesai (exit probe $PROBE_EXIT; P1=$P1_EXIT P2=$P2_EXIT BAD=$BAD_EXIT) ==="
exit "$PROBE_EXIT"
