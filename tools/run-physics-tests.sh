#!/usr/bin/env bash
# Menjalankan suite regresi fisika OpenCue secara headless.
# Urutan: import proyek (agar global class terdaftar) -> jalankan runner.
# Biner Godot dicari dari: $GODOT_BIN, PATH (godot/godot4), lalu lokasi
# unduhan lokal /tmp/opencode/godot (versi 4.7.2.stable, lihat docs/RESEARCH.md).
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

# Import agar cache global class (PhysicsConfig, BallState, dll.) tersedia.
GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >/dev/null 2>&1 || true

exec "$GODOT_BIN" --headless --path "$ROOT/game" --script "$ROOT/tests/physics/run_tests.gd"
