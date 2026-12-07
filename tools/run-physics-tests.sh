#!/usr/bin/env bash
# Menjalankan suite fisika OpenCue secara headless, berurutan:
#   1. tests/physics/run_tests.gd      (regresi unit & skenario)
#   2. tests/physics/run_benchmark.gd  (benchmark skenario standar)
#   3. tests/physics/run_edge_tests.gd (kasus tepi)
# Urutan: import proyek (agar global class terdaftar) -> tiap runner.
# Biner Godot dicari dari: $GODOT_BIN, PATH (godot/godot4), lalu lokasi
# unduhan lokal /tmp/opencode/godot (versi 4.7.2.stable, lihat docs/RESEARCH.md).
# Exit code adalah exit code kegagalan pertama (0 bila semua lulus).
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

status=0
for script in \
  "tests/physics/run_tests.gd" \
  "tests/physics/run_benchmark.gd" \
  "tests/physics/run_edge_tests.gd"
do
  echo "--- $script"
  "$GODOT_BIN" --headless --path "$ROOT/game" --script "$ROOT/$script"
  code=$?
  if [ "$code" -ne 0 ] && [ "$status" -eq 0 ]; then
    status="$code"
  fi
done

exit "$status"
