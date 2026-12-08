#!/usr/bin/env bash
# Validasi fondasi repositori OpenCue (Phase 0).
# Memastikan berkas wajib ada dan aturan dasar (termasuk tanda tangan
# resmi) terpenuhi. Dipakai oleh CI dan kontributor secara lokal.
set -u

gagal=0

wajib=(
  "README.md"
  "LICENSE"
  "AGENTS.md"
  "CLAUDE.md"
  "GEMINI.md"
  "CONTRIBUTING.md"
  "CODE_OF_CONDUCT.md"
  "SECURITY.md"
  "CHANGELOG.md"
  "ROADMAP.md"
  "docs/README.md"
  "docs/00-PRODUCT-VISION.md"
  "docs/01-MASTER-PLAN.md"
  "docs/04-PHYSICS-ENGINE.md"
  "docs/05-GAME-ARCHITECTURE.md"
  "docs/06-MULTIPLAYER.md"
  "docs/07-BACKEND.md"
  "docs/08-AI-SYSTEM.md"
  "docs/11-TECH-STACK.md"
  "docs/14-TESTING.md"
  "docs/17-ROADMAP.md"
  "docs/RESEARCH.md"
  "docs/TEAM.md"
  "docs/ADR/0001-godot-dan-fisika-kustom.md"
  "game/project.godot"
  "game/scenes/main.tscn"
  "game/README.md"
  "server/README.md"
  "backend/README.md"
  "assets/ASSET-REGISTRY.md"
  "tests/README.md"
  "assets/README.md"
  ".opencode/skills/opencue-physics/SKILL.md"
  ".opencode/skills/opencue-architecture/SKILL.md"
  ".opencode/skills/opencue-git-workflow/SKILL.md"
  ".opencode/agents/physics-engineer.md"
  ".github/workflows/ci.yml"
  ".github/pull_request_template.md"
  "game/physics/physics_config.gd"
  "game/physics/ball_state.gd"
  "game/physics/billiards_simulation.gd"
  "game/physics_lab/lab.gd"
  "game/physics_lab/lab.tscn"
  "tests/physics/run_tests.gd"
  "tools/run-physics-tests.sh"
  "game/rules/eight_ball_rules.gd"
  "game/gameplay/playable_game.gd"
  "game/scenes/game.tscn"
  "tests/rules/run_tests.gd"
  "tools/run-rules-tests.sh"
  "game/physics/scenario.gd"
  "tests/physics/run_benchmark.gd"
  "tests/physics/run_edge_tests.gd"
  "backend/go.mod"
  "backend/cmd/api/main.go"
  "backend/Dockerfile"
  "backend/docker-compose.yml"
  "backend/api/openapi.yaml"
  "docs/PLAYTEST.md"
  "docs/ADR/0002-replay-kanonik-dan-otoritas-server.md"
  ".opencode/agents/server-engineer.md"
  "game/ai/shot_planner.gd"
  "game/core/match_session.gd"
  "game/physics/rack_layout.gd"
  "tests/ai/run_ai_tests.gd"
  "tests/ai/run_ai_edge_tests.gd"
  "tests/core/run_match_session_tests.gd"
  "tools/run-ai-tests.sh"
  "tools/run-ai-edge-tests.sh"
  "tools/run-core-tests.sh"
  "tests/ai/run_timing_tests.gd"
  "tools/run-ai-timing.sh"
  "tests/core/run_session_integration_tests.gd"
  "tools/run-session-integration-tests.sh"
  "game/server/server_main.gd"
  "game/server/server_main.tscn"
  "game/server/lobby.gd"
  "game/server/multiplayer_client.gd"
  "tests/server/run_lobby_tests.gd"
  "tests/server/probe_client.gd"
  "tests/server/probe_client.tscn"
  "tests/physics/run_serialization_tests.gd"
  "tools/run-lobby-tests.sh"
  "tools/run-loopback-test.sh"
  "tools/run-serialization-tests.sh"
  "backend/go.sum"
  "game/backend/backend_client.gd"
  "game/core/match_recorder.gd"
  "tests/backend/probe_backend_client.gd"
  "tests/backend/probe_backend_client.tscn"
  "tests/core/run_recorder_tests.gd"
  "tools/run-recorder-tests.sh"
  "tools/run-backend-integration-test.sh"
  "docs/12-DATABASE.md"
  "backend/internal/friends/handler.go"
  "backend/internal/store/store.go"
  "docs/ADR/0003-recorder-dan-endpoint-internal.md"
  "game/server/backend_reporter.gd"
  "tests/server/probe_reporter.gd"
  "tests/server/probe_reporter.tscn"
  "tests/core/run_recorder_fullgame_tests.gd"
  "tools/run-recorder-fullgame-tests.sh"
  "tools/run-server-proof-test.sh"
  "tools/proof_setup.py"
  "tests/core/run_signature_tests.gd"
  "tools/run-signature-tests.sh"
)

for f in "${wajib[@]}"; do
  if [ ! -f "$f" ]; then
    echo "HILANG: $f"
    gagal=1
  fi
done

# Tanda tangan resmi wajib ada di berkas kunci.
for f in "README.md" "LICENSE" "AGENTS.md"; do
  if [ -f "$f" ] && ! grep -q "Anomalyid By Ibra Ramdan" "$f"; then
    echo "TANDA TANGAN TIDAK ADA di: $f"
    gagal=1
  fi
done

# Setiap agent kustom OpenCode wajib memiliki description (frontmatter V2).
for f in .opencode/agents/*.md; do
  [ -f "$f" ] || continue
  if ! grep -q "^description:" "$f"; then
    echo "AGENT TANPA description: $f"
    gagal=1
  fi
done

# Setiap skill wajib memiliki description (frontmatter V2).
for f in .opencode/skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  if ! grep -q "^description:" "$f"; then
    echo "SKILL TANPA description: $f"
    gagal=1
  fi
done

if [ "$gagal" -eq 0 ]; then
  echo "OK: validasi fondasi lulus (${#wajib[@]} berkas wajib terpenuhi)."
else
  echo "GAGAL: validasi fondasi menemukan masalah di atas."
fi

exit "$gagal"
