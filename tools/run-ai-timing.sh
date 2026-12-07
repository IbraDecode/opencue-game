#!/usr/bin/env bash
# Menjalankan pengukuran timing rollout AI shot planner secara headless.
# Mencari biner Godot seperti tools/run-ai-tests.sh.
# Catatan: angka yang dicetak adalah INFO timing desktop/CI headless,
# bukan angka perangkat mobile dan bukan assertion milidetik.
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

GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >/dev/null 2>&1 || true

exec "$GODOT_BIN" --headless --path "$ROOT/game" --script "$ROOT/tests/ai/run_timing_tests.gd"
