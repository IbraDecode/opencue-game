#!/usr/bin/env bash
# Uji pembuktian rantai per-instance OpenCue secara nyata, per tahap:
#   1. GODOT_IMPORT    : pola pencarian biner Godot sama seperti harness
#        lama (tools/run-server-proof-test.sh), lalu import headless
#        proyek game/ (wajib sebelum probe GDScript).
#   2. API_STACK       : dari backend/, dengan
#        COMPOSE_PROJECT_NAME=opencue_proof jalankan
#        docker compose up -d --build postgres redis api.
#        GODOT_SERVER_TOKEN digenerate acak per run oleh skrip ini
#        (python3 secrets.token_hex(32); cadangan openssl rand -hex 32)
#        dan TIDAK PERNAH dicetak. Port host api: API_PORT pemanggil
#        dihormati; bila tidak diset, port bebas pertama mulai 18081.
#        AUTH_SECRET memakai bawaan compose. Lalu tunggu
#        GET /healthz membalas 200, maks 90 detik.
#   3. SETUP_MATCH + BUAT_ASSIGNMENT: tools/proof_setup.py setup
#        (register dua pemain unik, keduanya POST
#        /api/v1/matchmaking/queue ranked sampai matched; stdout hanya
#        JSON {match_id, player_a_id, player_b_id}), lalu assignment
#        sebagai A (POST, mundur GET hanya pada 404/405) dan
#        assignment-b sebagai B (GET, mundur POST hanya pada
#        404/405). Token auth dan join_token A/B hanya hidup di berkas
#        token sementara 0600, tangkapan/variabel runner ini (tidak
#        pernah di-echo; stdout assignment yang memuat token TIDAK
#        dicetak), dan env proses anak. Pemetaan wajib
#        player1=A/player2=B.
#   4. SERVER_ASSIGNMENT: naikkan dedicated server per-instance
#        sungguhan (server_main.tscn) dengan env OPENCUE_PORT (bebas
#        mulai 17002; OPENCUE_PORT pemanggil dihormati bila bebas —
#        bila terpakai, runner BLOCKED dan TIDAK memulai server kedua
#        pada port yang sama), OPENCUE_BACKEND_MATCH_ID=<match_id>,
#        OPENCUE_BACKEND_URL=http://127.0.0.1:<port-api>,
#        GODOT_SERVER_TOKEN=<sama, tidak dicetak>,
#        OPENCUE_REPLAY_DIR=/tmp/opencode/instance-replays
#        (dibersihkan dulu sesudah pemeriksaan path persis itu),
#        OPENCUE_MATCH_DEADLINE_SEC=600, dan
#        OPENCUE_EXIT_AFTER_REPORT=1 HANYA bila nama env itu ditemukan
#        dibaca server_main.gd. Pola tunggu: polling log server
#        menunggu penanda SERVER_ASSIGNMENT_OK (assignment internal
#        termuat), BUKAN hanya SERVER_READY; SERVER_ASSIGNMENT_GAGAL
#        atau proses mati mengakhiri tunggu sebagai gagal.
#   5. PROBE_INSTANCE  : probe P1 ber-token-A dan P2 ber-token-B
#        seperti loopback lama (P1 break sesudah ilegal P2 ditolak,
#        P2 reconnect tetap menempati slotnya), lalu probe bad
#        ber-OPENCUE_JOIN_TOKEN=salah secara eksplisit (wajib ditolak
#        tanpa slot>0).
#   6. PERSIST_REPLAY  : sesudah break termuat di server (bukti
#        PROBE_OK P1/P2), polling maks 30 detik menunggu berkas
#        replay persisten server match_<match_id>_*.json di
#        OPENCUE_REPLAY_DIR. Bila tidak muncul: tahap ini GAGAL
#        dengan isi log server. Sesudah polling (muncul maupun
#        timeout), server milik skrip ini dimatikan bila masih hidup;
#        bila server tidak mendukung OPENCUE_EXIT_AFTER_REPORT,
#        pembunuhan oleh harness setelah tahap ini adalah adaptasi
#        yang dinyatakan eksplisit di output.
#   7. VERIFY_CLI      : godot --headless --path game --script
#        tests/server/run_verifier_cli.gd (path absolut root repo,
#        pola runner lobby/signature lama) dengan env
#        REPLAY_FILE=<berkas replay>, VERIFY_KEY=<token server, tidak
#        dicetak>, VERIFY_MATCH_ID=<match_id>, dan SIG_FILE bila
#        server menulis berkas .sig sibling (termasuk bila isinya
#        kosong, yang oleh verifier terbaca sebagai
#        expected_signature kosong); bila .sig tidak ada, SIG_FILE
#        tidak disetel sama sekali. Verifier tetap wajib exit 0 DAN
#        mencetak penanda VERIFY_OK; bila .sig tidak ada/kosong
#        batas itu dilaporkan eksplisit (replay-ok internal saja,
#        bukan kecocokan tanda tangan). Bila berkas verifier CLI
#        belum mendarat: BLOCKED.
#   8. VERIFY_BACKEND_REPLAY: GET /internal/matches/<match_id>/replay
#        dengan header X-Server-Token (token server, tidak dicetak).
#        Pada tahap ini (belum ada game over) kriteria yang diterima
#        adalah HTTP 404 berbody error replay-spesifik (kode/pesan
#        menyebut replay) sebagai bukti jalur replay backend belum
#        terisi. HTTP 404 berbody routing (bukan error replay) ->
#        BLOCKED; status lain -> GAGAL. Klaim dibatasi persis pada
#        yang terbukti dari status+body itu.
#   9. CLEANUP         : trap EXIT selalu membunuh hanya proses anak
#        yang dimulai skrip ini (server per-instance + probe yang
#        masih hidup), docker compose down -v proyek opencue_proof
#        hanya bila stack dimulai skrip ini, dan menghapus berkas
#        token/log sementara. Direktori replay
#        /tmp/opencode/instance-replays ditinggalkan apa adanya
#        untuk pemeriksaan; run berikutnya membersihkannya di awal
#        tahap SERVER_ASSIGNMENT.
#
# Kriteria akhir: semua tahap lulus -> exit 0. Exit akhir adalah
# kegagalan pertama (prasyarat assignment/env replay BLOCKED bernilai
# 2 dari tahap deteksi; kegagalan perintah diteruskan apa adanya;
# kegagalan verifikasi bernilai 1). Semua pesan skrip berbahasa
# Indonesia. Token/rahasia tidak dicetak (log server/probe/verifier
# ditampilkan lewat penyembunyi nilai rahasia yang dikenal skrip ini).
#
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
BACKEND_DIR="$ROOT/backend"
COMPOSE_FILE="$BACKEND_DIR/docker-compose.yml"
COMPOSE_PROJECT_NAME="opencue_proof"
export COMPOSE_PROJECT_NAME
TOKENS_FILE="/tmp/opencode/instance_proof_tokens.json"
PROOF_SETUP="$ROOT/tools/proof_setup.py"
# Path replay persisten per-instance TETAP literal ini (persyaratan
# tugas); pembersihan hanya dilakukan terhadap path persis ini.
REPLAY_DIR="/tmp/opencode/instance-replays"
SERVER_MAIN="$ROOT/game/server/server_main.gd"

FINAL_EXIT=0
STACK_STARTED=0
IMPORT_LOG=""
SERVER_LOG=""
P1_LOG=""
P2_LOG=""
BAD_LOG=""
VERIFIER_LOG=""
BACKEND_REPLAY_BODY=""
SIGNAL_FILE=""
RELEASE_FILE=""
SERVER_PID=""
P1_PID=""
P2_PID=""
JOIN_TOKEN_A=""
JOIN_TOKEN_B=""

catat_kegagalan() {
  # Kegagalan pertama yang tercatat menjadi exit akhir; berikutnya
  # tidak menimpanya (pola harness lama).
  if [ "$FINAL_EXIT" -eq 0 ]; then
    FINAL_EXIT="$1"
  fi
}

## Tampilkan satu berkas log dengan nilai rahasia yang dikenal skrip
## ini (semua nilai string berkas token sementara 0600 dan
## GODOT_SERVER_TOKEN) diganti penanda.
tampilkan_log_tersembunyi() {
  local berkas="$1"
  local label="${2:-log}"
  echo "--- $label (nilai rahasia tersembunyi) ---"
  if [ -f "$berkas" ] && command -v python3 >/dev/null 2>&1; then
    python3 - "$berkas" "$TOKENS_FILE" <<'PYEOF_SCRUB'
import json
import os
import sys

try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as berkas:
        teks = berkas.read()
except OSError:
    teks = ""
rahasia = set()
token_server = os.environ.get("GODOT_SERVER_TOKEN", "")
if len(token_server) >= 6:
    rahasia.add(token_server)
try:
    with open(sys.argv[2], encoding="utf-8") as berkas:
        data_token = json.load(berkas)
except Exception:
    data_token = {}

def kumpulkan(nilai):
    if isinstance(nilai, str) and len(nilai) >= 6:
        rahasia.add(nilai)
    elif isinstance(nilai, dict):
        for item in nilai.values():
            kumpulkan(item)
    elif isinstance(nilai, list):
        for item in nilai:
            kumpulkan(item)

kumpulkan(data_token)
for nilai in sorted(rahasia, key=len, reverse=True):
    teks = teks.replace(nilai, "***disembunyikan***")
sys.stdout.write(teks)
if teks and not teks.endswith("\n"):
    sys.stdout.write("\n")
PYEOF_SCRUB
  elif [ -f "$berkas" ]; then
    cat "$berkas"
  else
    echo "(berkas log tidak ada: $berkas)"
  fi
}

cleanup() {
  local rc=$?
  trap - EXIT
  echo "=== [CLEANUP] ==="
  # Hanya PID anak yang dimulai skrip ini yang boleh dibunuh.
  for pid_sementara in "$P1_PID" "$P2_PID" "$SERVER_PID"; do
    if [ -n "$pid_sementara" ]; then
      echo "Memmatikan proses anak milik skrip ini (PID $pid_sementara) ..."
      kill "$pid_sementara" 2>/dev/null || true
      wait "$pid_sementara" 2>/dev/null || true
    fi
  done
  P1_PID=""
  P2_PID=""
  SERVER_PID=""
  if [ "$STACK_STARTED" -eq 1 ]; then
    echo "Menurunkan stack yang dimulai skrip ini: docker compose down -v (proyek $COMPOSE_PROJECT_NAME) ..."
    (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose down -v)
    local down_rc=$?
    if [ "$down_rc" -ne 0 ]; then
      echo "CLEANUP: GAGAL exit=$down_rc" >&2
      if [ "$rc" -eq 0 ]; then
        rc="$down_rc"
      fi
    else
      echo "CLEANUP: selesai"
    fi
  else
    echo "CLEANUP: stack tidak dimulai skrip ini; tidak ada yang diturunkan."
  fi
  # Berkas token/log sementara selalu dihapus, termasuk bila gagal.
  rm -f "$TOKENS_FILE"
  for berkas_sementara in "$IMPORT_LOG" "$SERVER_LOG" "$P1_LOG" "$P2_LOG" "$BAD_LOG" "$VERIFIER_LOG" "$BACKEND_REPLAY_BODY" "$SIGNAL_FILE" "$RELEASE_FILE"; do
    if [ -n "$berkas_sementara" ]; then
      rm -f "$berkas_sementara"
    fi
  done
  echo "CLEANUP: direktori replay $REPLAY_DIR ditinggalkan untuk pemeriksaan (run berikutnya membersihkannya)."
  if [ -d "$REPLAY_DIR" ]; then
    echo "CLEANUP: isi $REPLAY_DIR saat cleanup:"
    ls -la "$REPLAY_DIR" 2>/dev/null || true
  fi
  exit "$rc"
}
trap cleanup EXIT

mkdir -p /tmp/opencode
rm -f "$TOKENS_FILE"

echo "=== Uji pembuktian rantai per-instance OpenCue (proyek compose $COMPOSE_PROJECT_NAME) ==="

# ---------------------------------------------------------------------------
# Prasyarat umum: docker/compose, python3, curl.
# ---------------------------------------------------------------------------
DOCKER_OK=1
if ! command -v docker >/dev/null 2>&1; then
  echo "PRASYARAT: BLOCKED — biner docker tidak ditemukan; tahap API_STACK dan turunannya tidak dapat dijalankan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
elif ! (cd "$BACKEND_DIR" 2>/dev/null && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose version >/dev/null 2>&1); then
  echo "PRASYARAT: BLOCKED — 'docker compose' tidak dapat dijalankan dari folder backend/; tahap API_STACK dan turunannya tidak dapat dijalankan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
fi
if [ ! -f "$COMPOSE_FILE" ]; then
  echo "PRASYARAT: BLOCKED — berkas $COMPOSE_FILE tidak ditemukan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
fi

PYTHON_OK=1
if ! command -v python3 >/dev/null 2>&1; then
  echo "PRASYARAT: BLOCKED — biner python3 tidak ditemukan; proof_setup.py dan pembuatan GODOT_SERVER_TOKEN tidak dapat dijalankan." >&2
  PYTHON_OK=0
  catat_kegagalan 2
fi

CURL_OK=1
if ! command -v curl >/dev/null 2>&1; then
  echo "PRASYARAT: BLOCKED — biner curl tidak ditemukan; healthz dan verifikasi backend replay tidak dapat dijalankan." >&2
  CURL_OK=0
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Port host: API_PORT pemanggil dihormati; bila tidak diset, port bebas
# pertama mulai 18081 (pola harness lama). Postgres/redis: default
# compose bila bebas, selain itu port bebas cadangan.
# ---------------------------------------------------------------------------
port_terpakai() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

cari_port_bebas() {
  local awal="$1" kandidat
  for kandidat in $(seq "$awal" $((awal + 99))); do
    if ! port_terpakai "$kandidat"; then
      printf '%s' "$kandidat"
      return 0
    fi
  done
  return 1
}

port_valid() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

PORT_OK=1
API_PORT_EKSPLISIT=0
if [ -n "${API_PORT:-}" ]; then
  API_PORT_EKSPLISIT=1
fi
if [ "$API_PORT_EKSPLISIT" -eq 1 ]; then
  if port_valid "$API_PORT"; then
    echo "API_PORT: memakai port host eksplisit dari pemanggil: $API_PORT."
  else
    echo "PRASYARAT: BLOCKED — API_PORT eksplisit tidak valid: '$API_PORT'." >&2
    PORT_OK=0
    catat_kegagalan 2
    API_PORT=18081
  fi
else
  API_PORT_PILIHAN="$(cari_port_bebas 18081)" || API_PORT_PILIHAN=""
  if [ -n "$API_PORT_PILIHAN" ]; then
    API_PORT="$API_PORT_PILIHAN"
    echo "API_PORT: memakai port host bebas $API_PORT (mulai pencarian 18081; variabel lingkungan API_PORT untuk interpolasi compose)."
  else
    echo "PRASYARAT: BLOCKED — tidak ditemukan port host bebas pada rentang 18081-18180." >&2
    PORT_OK=0
    catat_kegagalan 2
    API_PORT=18081
  fi
fi
export API_PORT

POSTGRES_PORT_EKSPLISIT=0
if [ -n "${POSTGRES_PORT:-}" ]; then
  POSTGRES_PORT_EKSPLISIT=1
fi
if [ "$POSTGRES_PORT_EKSPLISIT" -eq 1 ]; then
  if ! port_valid "$POSTGRES_PORT"; then
    echo "PRASYARAT: BLOCKED — POSTGRES_PORT eksplisit tidak valid: '$POSTGRES_PORT'." >&2
    PORT_OK=0
    catat_kegagalan 2
  fi
elif port_terpakai 5432; then
  POSTGRES_PORT_PILIHAN="$(cari_port_bebas 15432)" || POSTGRES_PORT_PILIHAN=""
  if [ -n "$POSTGRES_PORT_PILIHAN" ]; then
    POSTGRES_PORT="$POSTGRES_PORT_PILIHAN"
    echo "POSTGRES_PORT: port default compose 5432 sudah terpakai di host; memakai port host bebas $POSTGRES_PORT (hanya pemetaan host)."
  else
    echo "PRASYARAT: BLOCKED — tidak ditemukan port host bebas untuk postgres pada rentang 15432-15531." >&2
    PORT_OK=0
    catat_kegagalan 2
    POSTGRES_PORT=5432
  fi
else
  POSTGRES_PORT=5432
fi
export POSTGRES_PORT

REDIS_PORT_EKSPLISIT=0
if [ -n "${REDIS_PORT:-}" ]; then
  REDIS_PORT_EKSPLISIT=1
fi
if [ "$REDIS_PORT_EKSPLISIT" -eq 1 ]; then
  if ! port_valid "$REDIS_PORT"; then
    echo "PRASYARAT: BLOCKED — REDIS_PORT eksplisit tidak valid: '$REDIS_PORT'." >&2
    PORT_OK=0
    catat_kegagalan 2
  fi
elif port_terpakai 6379; then
  REDIS_PORT_PILIHAN="$(cari_port_bebas 16379)" || REDIS_PORT_PILIHAN=""
  if [ -n "$REDIS_PORT_PILIHAN" ]; then
    REDIS_PORT="$REDIS_PORT_PILIHAN"
    echo "REDIS_PORT: port default compose 6379 sudah terpakai di host; memakai port host bebas $REDIS_PORT (hanya pemetaan host)."
  else
    echo "PRASYARAT: BLOCKED — tidak ditemukan port host bebas untuk redis pada rentang 16379-16478." >&2
    PORT_OK=0
    catat_kegagalan 2
    REDIS_PORT=6379
  fi
else
  REDIS_PORT=6379
fi
export REDIS_PORT

# ---------------------------------------------------------------------------
# GODOT_SERVER_TOKEN: digenerate acak per run, hanya di variabel skrip
# ini dan env proses anak; nilai TIDAK PERNAH dicetak.
# ---------------------------------------------------------------------------
TOKEN_OK=1
GODOT_SERVER_TOKEN=""
if [ "$PYTHON_OK" -eq 1 ]; then
  GODOT_SERVER_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))' 2>/dev/null)" || GODOT_SERVER_TOKEN=""
fi
if [ -z "$GODOT_SERVER_TOKEN" ] && command -v openssl >/dev/null 2>&1; then
  GODOT_SERVER_TOKEN="$(openssl rand -hex 32 2>/dev/null)" || GODOT_SERVER_TOKEN=""
fi
case "$GODOT_SERVER_TOKEN" in
  *[!0-9a-fA-F]*)
    TOKEN_OK=0
    ;;
esac
if [ "${#GODOT_SERVER_TOKEN}" -ne 64 ]; then
  TOKEN_OK=0
fi
if [ "$TOKEN_OK" -eq 1 ]; then
  export GODOT_SERVER_TOKEN
  echo "GODOT_SERVER_TOKEN: digenerate acak per run (32 byte hex) untuk stack, server per-instance, dan verifier ini; nilai tidak dicetak."
else
  echo "PRASYARAT: BLOCKED — GODOT_SERVER_TOKEN acak tidak dapat digenerate (dicoba python3 secrets lalu openssl)." >&2
  catat_kegagalan 2
  GODOT_SERVER_TOKEN=""
fi

echo "Konfigurasi uji: proyek=$COMPOSE_PROJECT_NAME layanan=postgres redis api; port host api=$API_PORT postgres=$POSTGRES_PORT redis=$REDIS_PORT; AUTH_SECRET memakai bawaan compose; direktori replay per-instance: $REPLAY_DIR."

# ---------------------------------------------------------------------------
# Tahap 1: GODOT_IMPORT — pola pencarian sama seperti harness lama.
# ---------------------------------------------------------------------------
echo "=== [GODOT_IMPORT] Mencari biner Godot dan mengimpor proyek game/ secara headless ==="
GODOT_BIN="${GODOT_BIN:-}"
if [ -z "$GODOT_BIN" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot)"
  elif command -v godot4 >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot4)"
  elif [ -x /tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64 ]; then
    GODOT_BIN=/tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64
  else
    echo "GODOT_IMPORT: BLOCKED — biner Godot tidak ditemukan." >&2
    echo "Pasang Godot 4.x (https://godotengine.org/download/) atau set GODOT_BIN." >&2
    GODOT_BIN=""
    catat_kegagalan 2
  fi
fi

IMPORT_OK=0
if [ -n "$GODOT_BIN" ]; then
  if [ ! -x "$GODOT_BIN" ]; then
    echo "GODOT_IMPORT: BLOCKED — biner Godot '$GODOT_BIN' tidak dapat dieksekusi." >&2
    catat_kegagalan 2
  else
    echo "GODOT_IMPORT: biner dipakai: $GODOT_BIN"
    IMPORT_LOG="$(mktemp /tmp/opencode/instance_import.XXXXXX.log)"
    if GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >"$IMPORT_LOG" 2>&1; then
      IMPORT_OK=1
      echo "GODOT_IMPORT: LULUS (import headless proyek game/ selesai)"
    else
      IMPORT_RC=$?
      echo "GODOT_IMPORT: GAGAL exit=$IMPORT_RC — import headless proyek game/ gagal; berikut output import apa adanya:" >&2
      cat "$IMPORT_LOG" >&2
      catat_kegagalan 2
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 2: API_STACK — compose up postgres redis api, tunggu /healthz.
# ---------------------------------------------------------------------------
echo "=== [API_STACK] Menaikkan postgres redis api dan menunggu GET /healthz == 200 (maks 90 detik) ==="
API_OK=0
if [ "$DOCKER_OK" -ne 1 ] || [ "$PYTHON_OK" -ne 1 ] || [ "$CURL_OK" -ne 1 ] || [ "$TOKEN_OK" -ne 1 ] || [ "$PORT_OK" -ne 1 ]; then
  echo "API_STACK: SKIPPED — prasyarat stack belum lengkap (docker=$DOCKER_OK python3=$PYTHON_OK curl=$CURL_OK token=$TOKEN_OK port=$PORT_OK)." >&2
else
  echo "API_STACK: menjalankan docker compose up -d --build postgres redis api (proyek $COMPOSE_PROJECT_NAME; GODOT_SERVER_TOKEN ter-generate per run dan tidak dicetak; AUTH_SECRET bawaan compose) ..."
  STACK_STARTED=1
  (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose up -d --build postgres redis api)
  UP_RC=$?
  if [ "$UP_RC" -ne 0 ]; then
    echo "API_STACK: GAGAL — docker compose up -d --build postgres redis api keluar dengan exit=$UP_RC." >&2
    catat_kegagalan "$UP_RC"
  else
    echo "API_STACK: menunggu GET http://127.0.0.1:$API_PORT/healthz membalas 200 (maks 90 detik) ..."
    KODE_HTTP=""
    for _ in $(seq 1 90); do
      KODE_HTTP="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$API_PORT/healthz" 2>/dev/null)" || KODE_HTTP=""
      if [ "$KODE_HTTP" = "200" ]; then
        break
      fi
      sleep 1
    done
    if [ "$KODE_HTTP" = "200" ]; then
      API_OK=1
      echo "API_STACK: LULUS (GET http://127.0.0.1:$API_PORT/healthz -> 200)"
      ISI_BALASAN="$(curl -s --max-time 2 "http://127.0.0.1:$API_PORT/healthz" 2>/dev/null)" || ISI_BALASAN=""
      if [ -n "$ISI_BALASAN" ]; then
        echo "API_STACK: isi balasan /healthz: $ISI_BALASAN"
      fi
    else
      echo "API_STACK: GAGAL — GET /healthz tidak membalas 200 dalam 90 detik (kode terakhir: '${KODE_HTTP:-tidak ada balasan}')." >&2
      (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose ps >&2) || true
      catat_kegagalan 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 3a: SETUP_MATCH — proof_setup.py setup (stdout hanya JSON ids).
# ---------------------------------------------------------------------------
echo "=== [SETUP_MATCH] Menyiapkan dua pemain dan match ranked lewat tools/proof_setup.py ==="
SETUP_OK=0
MATCH_ID=""
PLAYER_A_ID=""
PLAYER_B_ID=""
if [ "$API_OK" -ne 1 ]; then
  echo "SETUP_MATCH: SKIPPED — tahap API_STACK belum lulus, jadi match backend tidak dapat disiapkan." >&2
elif [ ! -f "$PROOF_SETUP" ]; then
  echo "SETUP_MATCH: BLOCKED — berkas $PROOF_SETUP tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "SETUP_MATCH: menjalankan python3 tools/proof_setup.py setup --base-url http://127.0.0.1:$API_PORT (diagnostik ke stderr; token tidak dicetak) ..."
  SETUP_JSON="$(python3 "$PROOF_SETUP" setup --base-url "http://127.0.0.1:$API_PORT" --tokens-file "$TOKENS_FILE")"
  SETUP_RC=$?
  if [ "$SETUP_RC" -ne 0 ]; then
    echo "SETUP_MATCH: GAGAL exit=$SETUP_RC (output setup ditampilkan apa adanya di atas)" >&2
    catat_kegagalan "$SETUP_RC"
  else
    echo "SETUP_MATCH: JSON diterima dari setup: $SETUP_JSON"
    PARSED_ID="$(printf '%s' "$SETUP_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s\t%s\t%s" % (d["match_id"], d["player_a_id"], d["player_b_id"]))' 2>/dev/null)" || PARSED_ID=""
    if [ -n "$PARSED_ID" ]; then
      MATCH_ID="$(printf '%s' "$PARSED_ID" | cut -f1)"
      PLAYER_A_ID="$(printf '%s' "$PARSED_ID" | cut -f2)"
      PLAYER_B_ID="$(printf '%s' "$PARSED_ID" | cut -f3)"
    fi
    case "$MATCH_ID" in
      ''|*[!0-9]*) MATCH_ID="" ;;
    esac
    case "$PLAYER_A_ID" in
      ''|*[!0-9]*) PLAYER_A_ID="" ;;
    esac
    case "$PLAYER_B_ID" in
      ''|*[!0-9]*) PLAYER_B_ID="" ;;
    esac
    if [ -z "$MATCH_ID" ] || [ -z "$PLAYER_A_ID" ] || [ -z "$PLAYER_B_ID" ]; then
      echo "SETUP_MATCH: GAGAL — JSON setup tidak berisi match_id/player_a_id/player_b_id numerik yang sah." >&2
      catat_kegagalan 1
    elif [ "$PLAYER_A_ID" = "$PLAYER_B_ID" ]; then
      echo "SETUP_MATCH: GAGAL — player_a_id dan player_b_id sama ($PLAYER_A_ID)." >&2
      catat_kegagalan 1
    elif [ ! -s "$TOKENS_FILE" ]; then
      echo "SETUP_MATCH: GAGAL — berkas token sementara $TOKENS_FILE tidak ada/kosong sesudah setup." >&2
      catat_kegagalan 1
    else
      SETUP_OK=1
      echo "SETUP_MATCH: LULUS (match_id=$MATCH_ID player_a_id=$PLAYER_A_ID player_b_id=$PLAYER_B_ID)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap DETEKSI_INSTANCE_PRASYARAT — deteksi statis prasyarat rantai
# per-instance pada kode yang sudah mendarat (grep server_main.gd
# dibaca apa adanya, bukan diasumsikan):
#   - assignment code (backend handler+route, server_main, klien
#     join_token) dan env OPENCUE_REPLAY_DIR: ketiadaan dicatat
#     BLOCKED (2) di sini (gerbang assignment-instance).
#   - OPENCUE_EXIT_AFTER_REPORT / OPENCUE_MATCH_DEADLINE_SEC:
#     hanya dilaporkan ada/tidaknya; tahap SERVER_ASSIGNMENT
#     menyesuaikan (exit-after hanya disetel bila dibaca server;
#     deadline selalu disetel 600, ketidakadaan pembacanya adalah
#     batas yang dinyatakan di output, bukan kegagalan).
#   - berkas verifier CLI dan route replay backend: hanya dilaporkan
#     di sini; BLOCKED-nya dicatat tahap pemiliknya (VERIFY_CLI /
#     VERIFY_BACKEND_REPLAY) sesuai urutan tahap.
#   - baris pemanggilan _persist_replay_server dicetak sebagai bukti
#     di mana persistensi terikat pada kode saat ini.
# ---------------------------------------------------------------------------
echo "=== [DETEKSI_INSTANCE_PRASYARAT] Memeriksa kode assignment/persistensi/verifier/route replay yang sudah mendarat ==="
ASSIGN_CODE_OK=0
ASSIGN_BACKEND_OK=0
ASSIGN_SERVER_CODE_OK=0
ASSIGN_CLIENT_OK=0
if grep -q "assignment" "$BACKEND_DIR/internal/matches/handler.go" 2>/dev/null \
    && grep -q "assignment" "$BACKEND_DIR/cmd/api/main.go" 2>/dev/null; then
  ASSIGN_BACKEND_OK=1
fi
if grep -qi "assignment" "$SERVER_MAIN" 2>/dev/null \
    && grep -q "SERVER_ASSIGNMENT_OK" "$SERVER_MAIN" 2>/dev/null; then
  ASSIGN_SERVER_CODE_OK=1
fi
if grep -q "join_token" "$ROOT/game/server/multiplayer_client.gd" 2>/dev/null; then
  ASSIGN_CLIENT_OK=1
fi
if [ "$ASSIGN_BACKEND_OK" -eq 1 ] && [ "$ASSIGN_SERVER_CODE_OK" -eq 1 ] \
    && [ "$ASSIGN_CLIENT_OK" -eq 1 ]; then
  ASSIGN_CODE_OK=1
  echo "DETEKSI_INSTANCE_PRASYARAT: kode assignment terdeteksi (backend handler+route=ada, server_main assignment+SERVER_ASSIGNMENT_OK=ada, klien join_token=ada)."
else
  echo "DETEKSI_INSTANCE_PRASYARAT: BLOCKED — kode assignment belum mendarat lengkap pada checkpoint ini (backend=$ASSIGN_BACKEND_OK server_main=$ASSIGN_SERVER_CODE_OK klien_join_token=$ASSIGN_CLIENT_OK). Bukti pemeriksaan:" >&2
  for berkas_deteksi in "$BACKEND_DIR/internal/matches/handler.go" "$BACKEND_DIR/cmd/api/main.go" "$SERVER_MAIN" "$ROOT/game/server/multiplayer_client.gd"; do
    if [ -f "$berkas_deteksi" ]; then
      echo "  $berkas_deteksi:" >&2
      grep -n "assignment\|join_token\|SERVER_ASSIGNMENT_OK" "$berkas_deteksi" 2>/dev/null | head -n 5 >&2 || true
      if ! grep -q "assignment\|join_token\|SERVER_ASSIGNMENT_OK" "$berkas_deteksi" 2>/dev/null; then
        echo "    (tidak ditemukan kata assignment/join_token/SERVER_ASSIGNMENT_OK)" >&2
      fi
    else
      echo "  $berkas_deteksi: BERKAS TIDAK ADA" >&2
    fi
  done
  catat_kegagalan 2
fi

REPLAY_DIR_CODE_OK=0
if grep -q "OPENCUE_REPLAY_DIR" "$SERVER_MAIN" 2>/dev/null; then
  REPLAY_DIR_CODE_OK=1
  echo "DETEKSI_INSTANCE_PRASYARAT: env OPENCUE_REPLAY_DIR dibaca server_main.gd (ada)."
else
  echo "DETEKSI_INSTANCE_PRASYARAT: BLOCKED — env OPENCUE_REPLAY_DIR tidak ditemukan di server_main.gd; persistensi replay per-instance via direktori yang ditentukan tugas belum mendarat." >&2
  grep -n "OPENCUE_REPLAY_DIR\|_persist_replay_server\|SERVER_REPLAY" "$SERVER_MAIN" 2>/dev/null | head -n 10 >&2 || true
  catat_kegagalan 2
fi

SUPPORTS_EXIT_AFTER_REPORT=0
if grep -q "OPENCUE_EXIT_AFTER_REPORT" "$SERVER_MAIN" 2>/dev/null; then
  SUPPORTS_EXIT_AFTER_REPORT=1
  echo "DETEKSI_INSTANCE_PRASYARAT: env OPENCUE_EXIT_AFTER_REPORT dibaca server_main.gd (ada) — tahap SERVER_ASSIGNMENT akan menyetelnya ke 1."
else
  echo "DETEKSI_INSTANCE_PRASYARAT: env OPENCUE_EXIT_AFTER_REPORT TIDAK ditemukan di server_main.gd — tahap SERVER_ASSIGNMENT tidak menyetelnya; harness membunuh server miliknya sesudah tahap PERSIST_REPLAY (adaptasi dinyatakan di output tahap itu)."
fi

SUPPORTS_MATCH_DEADLINE=0
if grep -q "OPENCUE_MATCH_DEADLINE_SEC" "$SERVER_MAIN" 2>/dev/null; then
  SUPPORTS_MATCH_DEADLINE=1
  echo "DETEKSI_INSTANCE_PRASYARAT: env OPENCUE_MATCH_DEADLINE_SEC dibaca server_main.gd (ada) — tahap SERVER_ASSIGNMENT menyetelnya ke 600."
else
  echo "DETEKSI_INSTANCE_PRASYARAT: env OPENCUE_MATCH_DEADLINE_SEC TIDAK ditemukan di server_main.gd — tahap SERVER_ASSIGNMENT tetap menyetelnya ke 600 sesuai spesifikasi run, tetapi server saat ini mengabaikannya (batas dinyatakan; bukan kegagalan tahap ini)."
fi

echo "DETEKSI_INSTANCE_PRASYARAT: baris persistensi replay pada server_main.gd (bukti di mana _persist_replay_server terikat):"
grep -n "_persist_replay_server\|SERVER_REPLAY_SAVED\|SERVER_REPLAY_GAGAL" "$SERVER_MAIN" 2>/dev/null || echo "  (tidak ditemukan pemanggilan persistensi replay)"

VERIFIER_CLI_FILE=""
if [ -f "$ROOT/tests/server/run_verifier_cli.gd" ]; then
  VERIFIER_CLI_FILE="$ROOT/tests/server/run_verifier_cli.gd"
elif [ -f "$ROOT/game/tests/server/run_verifier_cli.gd" ]; then
  VERIFIER_CLI_FILE="res://tests/server/run_verifier_cli.gd"
fi
if [ -n "$VERIFIER_CLI_FILE" ]; then
  echo "DETEKSI_INSTANCE_PRASYARAT: berkas verifier CLI ditemukan: $VERIFIER_CLI_FILE"
else
  echo "DETEKSI_INSTANCE_PRASYARAT: berkas verifier CLI (tests/server/run_verifier_cli.gd) TIDAK ditemukan pada checkpoint ini — tahap VERIFY_CLI akan menyatakan BLOCKED pada gilirannya."
fi

BACKEND_REPLAY_ROUTE_OK=0
if grep -q "replay" "$BACKEND_DIR/cmd/api/main.go" 2>/dev/null; then
  BACKEND_REPLAY_ROUTE_OK=1
  echo "DETEKSI_INSTANCE_PRASYARAT: kata replay ditemukan pada route backend cmd/api/main.go (detil dibuktikan tahap VERIFY_BACKEND_REPLAY dari balasan HTTP)."
else
  echo "DETEKSI_INSTANCE_PRASYARAT: route replay backend tidak ditemukan pada cmd/api/main.go saat deteksi statis — tahap VERIFY_BACKEND_REPLAY akan membedakan 404 routing dari error replay berdasarkan body balasan."
fi

# ---------------------------------------------------------------------------
# Tahap 3b: BUAT_ASSIGNMENT — assignment backend untuk match yang sama.
# Stdout subcommand assignment MEMUAT join_token sisi masing-masing,
# jadi stdout itu hanya ditangkap variabel runner dan TIDAK PERNAH
# di-echo.
# ---------------------------------------------------------------------------
echo "=== [BUAT_ASSIGNMENT] Membuat assignment backend lewat tools/proof_setup.py (token tidak dicetak) ==="
ASSIGN_OK=0
ASSIGN_P1_ID=""
ASSIGN_P2_ID=""
if [ "$ASSIGN_CODE_OK" -ne 1 ] || [ "$REPLAY_DIR_CODE_OK" -ne 1 ]; then
  echo "BUAT_ASSIGNMENT: SKIPPED — tahap DETEKSI_INSTANCE_PRASYARAT belum lulus (BLOCKED sudah tercatat)." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "BUAT_ASSIGNMENT: SKIPPED — tahap SETUP_MATCH belum lulus, jadi match_id belum tersedia." >&2
elif [ ! -f "$PROOF_SETUP" ]; then
  echo "BUAT_ASSIGNMENT: BLOCKED — berkas $PROOF_SETUP tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "BUAT_ASSIGNMENT: menjalankan proof_setup.py assignment sebagai A (stdout memuat join_token_a sehingga hanya ditangkap, tidak dicetak) ..."
  ASSIGN_A_JSON="$(python3 "$PROOF_SETUP" assignment --base-url "http://127.0.0.1:$API_PORT" --match-id "$MATCH_ID" --tokens-file "$TOKENS_FILE")"
  ASSIGN_A_RC=$?
  if [ "$ASSIGN_A_RC" -ne 0 ]; then
    echo "BUAT_ASSIGNMENT: GAGAL exit=$ASSIGN_A_RC pada assignment sebagai A (diagnostik proof_setup ditampilkan apa adanya di atas)." >&2
    catat_kegagalan "$ASSIGN_A_RC"
  else
    PARSED_ASSIGN_A="$(printf '%s' "$ASSIGN_A_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s\t%s\t%s" % (d["match_id"], d["player1_id"], d["player2_id"]))' 2>/dev/null)" || PARSED_ASSIGN_A=""
    unset ASSIGN_A_JSON
    ASSIGN_A_MATCH="$(printf '%s' "$PARSED_ASSIGN_A" | cut -f1)"
    ASSIGN_P1_ID="$(printf '%s' "$PARSED_ASSIGN_A" | cut -f2)"
    ASSIGN_P2_ID="$(printf '%s' "$PARSED_ASSIGN_A" | cut -f3)"
    JOIN_TOKEN_A="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); v=d.get("join_token_a", ""); print(v if isinstance(v, str) else "")' "$TOKENS_FILE" 2>/dev/null)" || JOIN_TOKEN_A=""
    if [ "$ASSIGN_A_MATCH" != "$MATCH_ID" ] || [ "$ASSIGN_P1_ID" != "$PLAYER_A_ID" ] || [ "$ASSIGN_P2_ID" != "$PLAYER_B_ID" ]; then
      echo "BUAT_ASSIGNMENT: GAGAL — assignment A tidak konsisten dengan match setup (assignment match=$ASSIGN_A_MATCH player1=$ASSIGN_P1_ID player2=$ASSIGN_P2_ID; setup match=$MATCH_ID player_a=$PLAYER_A_ID player_b=$PLAYER_B_ID)." >&2
      JOIN_TOKEN_A=""
      catat_kegagalan 1
    elif [ -z "$JOIN_TOKEN_A" ]; then
      echo "BUAT_ASSIGNMENT: GAGAL — join_token_a tidak terbaca dari berkas token sementara sesudah assignment sebagai A." >&2
      catat_kegagalan 1
    else
      echo "BUAT_ASSIGNMENT: assignment A diterima (match_id=$ASSIGN_A_MATCH player1_id=$ASSIGN_P1_ID player2_id=$ASSIGN_P2_ID panjang_join_token_a=${#JOIN_TOKEN_A})."
      echo "BUAT_ASSIGNMENT: menjalankan proof_setup.py assignment-b sebagai B (stdout memuat join_token_b sehingga hanya ditangkap, tidak dicetak) ..."
      ASSIGN_B_JSON="$(python3 "$PROOF_SETUP" assignment-b --base-url "http://127.0.0.1:$API_PORT" --match-id "$MATCH_ID" --tokens-file "$TOKENS_FILE")"
      ASSIGN_B_RC=$?
      if [ "$ASSIGN_B_RC" -ne 0 ]; then
        echo "BUAT_ASSIGNMENT: GAGAL exit=$ASSIGN_B_RC pada assignment-b sebagai B (diagnostik proof_setup ditampilkan apa adanya di atas)." >&2
        catat_kegagalan "$ASSIGN_B_RC"
      else
        PARSED_ASSIGN_B="$(printf '%s' "$ASSIGN_B_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s\t%s\t%s" % (d["match_id"], d["player1_id"], d["player2_id"]))' 2>/dev/null)" || PARSED_ASSIGN_B=""
        unset ASSIGN_B_JSON
        ASSIGN_B_MATCH="$(printf '%s' "$PARSED_ASSIGN_B" | cut -f1)"
        ASSIGN_B_P1="$(printf '%s' "$PARSED_ASSIGN_B" | cut -f2)"
        ASSIGN_B_P2="$(printf '%s' "$PARSED_ASSIGN_B" | cut -f3)"
        JOIN_TOKEN_B="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); v=d.get("join_token_b", ""); print(v if isinstance(v, str) else "")' "$TOKENS_FILE" 2>/dev/null)" || JOIN_TOKEN_B=""
        if [ "$ASSIGN_B_MATCH" != "$MATCH_ID" ] || [ "$ASSIGN_B_P1" != "$PLAYER_A_ID" ] || [ "$ASSIGN_B_P2" != "$PLAYER_B_ID" ]; then
          echo "BUAT_ASSIGNMENT: GAGAL — assignment B tidak konsisten dengan match setup (assignment match=$ASSIGN_B_MATCH player1=$ASSIGN_B_P1 player2=$ASSIGN_B_P2; setup match=$MATCH_ID player_a=$PLAYER_A_ID player_b=$PLAYER_B_ID)." >&2
          catat_kegagalan 1
        elif [ -z "$JOIN_TOKEN_B" ]; then
          echo "BUAT_ASSIGNMENT: GAGAL — join_token_b tidak terbaca dari berkas token sementara sesudah assignment-b sebagai B." >&2
          catat_kegagalan 1
        elif [ "$JOIN_TOKEN_A" = "$JOIN_TOKEN_B" ]; then
          echo "BUAT_ASSIGNMENT: GAGAL — join_token_a dan join_token_b sama; token assignment wajib berbeda per pemain." >&2
          catat_kegagalan 1
        else
          ASSIGN_OK=1
          echo "BUAT_ASSIGNMENT: LULUS (match_id=$MATCH_ID player1_id=$ASSIGN_P1_ID player2_id=$ASSIGN_P2_ID; panjang_join_token_a=${#JOIN_TOKEN_A} panjang_join_token_b=${#JOIN_TOKEN_B}; nilai token tidak dicetak)"
        fi
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 4: SERVER_ASSIGNMENT — dedicated server per-instance mode
# assignment. Env OPENCUE_EXIT_AFTER_REPORT hanya disetel bila
# server_main.gd membacanya (hasil deteksi). Port game: bebas mulai
# 17002, atau OPENCUE_PORT pemanggil bila sah dan bebas; bila
# terpakai runner BLOCKED dan tidak memulai server kedua.
# ---------------------------------------------------------------------------
echo "=== [SERVER_ASSIGNMENT] Menjalankan dedicated server per-instance mode assignment ==="
INSTANCE_SERVER_OK=0
GAME_PORT_INSTANCE=""
if [ "$ASSIGN_CODE_OK" -ne 1 ] || [ "$REPLAY_DIR_CODE_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap DETEKSI_INSTANCE_PRASYARAT belum lulus (BLOCKED sudah tercatat); dedicated server per-instance tidak dinaikkan." >&2
elif [ "$IMPORT_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap GODOT_IMPORT belum lulus." >&2
elif [ "$API_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap API_STACK belum lulus." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap SETUP_MATCH belum lulus." >&2
elif [ "$ASSIGN_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap BUAT_ASSIGNMENT belum lulus, jadi join_token belum tersedia." >&2
else
  # Pilih port game bebas mulai 17002 (pola loopback lama); port
  # eksplisit pemanggil dihormati hanya bila bebas.
  if [ -n "${OPENCUE_PORT:-}" ]; then
    if port_valid "$OPENCUE_PORT"; then
      if port_terpakai "$OPENCUE_PORT"; then
        echo "SERVER_ASSIGNMENT: BLOCKED — OPENCUE_PORT pemanggil $OPENCUE_PORT sudah terpakai; runner tidak memulai proses server kedua pada port yang sama." >&2
        catat_kegagalan 2
      else
        GAME_PORT_INSTANCE="$OPENCUE_PORT"
        echo "SERVER_ASSIGNMENT: memakai OPENCUE_PORT eksplisit pemanggil: $GAME_PORT_INSTANCE."
      fi
    else
      echo "SERVER_ASSIGNMENT: BLOCKED — OPENCUE_PORT pemanggil tidak valid: '$OPENCUE_PORT'." >&2
      catat_kegagalan 2
    fi
  else
    GAME_PORT_INSTANCE="$(cari_port_bebas 17002)" || GAME_PORT_INSTANCE=""
    if [ -n "$GAME_PORT_INSTANCE" ]; then
      echo "SERVER_ASSIGNMENT: memilih port game bebas $GAME_PORT_INSTANCE (mulai pencarian 17002)."
    else
      echo "SERVER_ASSIGNMENT: BLOCKED — tidak ditemukan port game bebas pada rentang 17002-17101." >&2
      catat_kegagalan 2
    fi
  fi

  PROBE_SCENE=""
  if [ -f "$ROOT/game/tests/server/probe_client.tscn" ]; then
    PROBE_SCENE="res://tests/server/probe_client.tscn"
  elif [ -f "$ROOT/tests/server/probe_client.tscn" ]; then
    PROBE_SCENE="$ROOT/tests/server/probe_client.tscn"
  fi
  if [ -z "$GAME_PORT_INSTANCE" ]; then
    echo "SERVER_ASSIGNMENT: SKIPPED — port game tidak tersedia (BLOCKED sudah tercatat di atas)." >&2
  elif [ ! -f "$ROOT/game/server/server_main.tscn" ]; then
    echo "SERVER_ASSIGNMENT: BLOCKED — scene server_main.tscn tidak ditemukan di game/server/." >&2
    catat_kegagalan 2
  elif [ -z "$PROBE_SCENE" ]; then
    echo "SERVER_ASSIGNMENT: BLOCKED — scene probe_client.tscn tidak ditemukan di tests/server/ root repo maupun game/tests/server/." >&2
    catat_kegagalan 2
  else
    # Tunggu sebentar port benar-benar bebas sebelum launch (pola
    # loopback lama: jangan pernah server kedua pada port sama).
    PORT_BEBAS=""
    for _ in $(seq 1 25); do
      if ! port_terpakai "$GAME_PORT_INSTANCE"; then
        PORT_BEBAS="ya"
        break
      fi
      sleep 0.2
    done
    if [ -z "$PORT_BEBAS" ]; then
      echo "SERVER_ASSIGNMENT: BLOCKED — port game $GAME_PORT_INSTANCE tetap terpakai sesudah menunggu ~5 detik; server tidak dimulai." >&2
      catat_kegagalan 2
    else
      # Bersihkan direktori replay per-instance HANYA pada path
      # persis yang ditentukan tugas.
      if [ "$REPLAY_DIR" = "/tmp/opencode/instance-replays" ]; then
        rm -rf "/tmp/opencode/instance-replays"
        mkdir -p "$REPLAY_DIR"
        echo "SERVER_ASSIGNMENT: direktori replay $REPLAY_DIR dibersihkan dan dibuat segar."
      else
        echo "SERVER_ASSIGNMENT: BLOCKED — path direktori replay menyimpang dari literal tugas ('$REPLAY_DIR'); pembersihan dibatalkan." >&2
        catat_kegagalan 2
      fi
      SERVER_LOG="$(mktemp /tmp/opencode/instance_server.XXXXXX.log)"
      ENV_LIST_SERVER="OPENCUE_PORT=$GAME_PORT_INSTANCE OPENCUE_BACKEND_MATCH_ID=$MATCH_ID OPENCUE_BACKEND_URL=http://127.0.0.1:$API_PORT GODOT_SERVER_TOKEN=<token generate per run, tidak dicetak> OPENCUE_REPLAY_DIR=$REPLAY_DIR OPENCUE_MATCH_DEADLINE_SEC=600"
      if [ "$SUPPORTS_EXIT_AFTER_REPORT" -eq 1 ]; then
        ENV_LIST_SERVER="$ENV_LIST_SERVER OPENCUE_EXIT_AFTER_REPORT=1"
      fi
      echo "SERVER_ASSIGNMENT: menjalankan dedicated server per-instance dengan env $ENV_LIST_SERVER ..."
      if [ "$SUPPORTS_EXIT_AFTER_REPORT" -eq 1 ]; then
        OPENCUE_PORT="$GAME_PORT_INSTANCE" OPENCUE_BACKEND_MATCH_ID="$MATCH_ID" OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" GODOT_SERVER_TOKEN="$GODOT_SERVER_TOKEN" OPENCUE_REPLAY_DIR="$REPLAY_DIR" OPENCUE_MATCH_DEADLINE_SEC=600 OPENCUE_EXIT_AFTER_REPORT=1 "$GODOT_BIN" --headless --path "$ROOT/game" res://server/server_main.tscn >"$SERVER_LOG" 2>&1 &
      else
        echo "SERVER_ASSIGNMENT: BATAS — server_main.gd tidak membaca OPENCUE_EXIT_AFTER_REPORT pada checkpoint ini; env itu tidak disetel dan harness akan membunuh server miliknya sesudah tahap PERSIST_REPLAY."
        OPENCUE_PORT="$GAME_PORT_INSTANCE" OPENCUE_BACKEND_MATCH_ID="$MATCH_ID" OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" GODOT_SERVER_TOKEN="$GODOT_SERVER_TOKEN" OPENCUE_REPLAY_DIR="$REPLAY_DIR" OPENCUE_MATCH_DEADLINE_SEC=600 "$GODOT_BIN" --headless --path "$ROOT/game" res://server/server_main.tscn >"$SERVER_LOG" 2>&1 &
      fi
      SERVER_PID=$!
      echo "SERVER_ASSIGNMENT: pola tunggu tahap ini adalah polling log server menunggu penanda SERVER_ASSIGNMENT_OK (assignment internal termuat; SERVER_ASSIGNMENT_FETCH/SERVER_READY saja tidak cukup), maks ~45 detik; SERVER_ASSIGNMENT_GAGAL atau server mati mengakhiri tunggu."
      ASSIGN_MARKER=""
      for _ in $(seq 1 225); do
        if grep -q "SERVER_ASSIGNMENT_OK" "$SERVER_LOG" 2>/dev/null; then
          ASSIGN_MARKER="ya"
          break
        fi
        if grep -q "SERVER_ASSIGNMENT_GAGAL" "$SERVER_LOG" 2>/dev/null; then
          break
        fi
        if ! kill -0 "$SERVER_PID" 2>/dev/null; then
          break
        fi
        sleep 0.2
      done
      if [ -n "$ASSIGN_MARKER" ]; then
        INSTANCE_SERVER_OK=1
        echo "SERVER_ASSIGNMENT: LULUS (penanda SERVER_ASSIGNMENT_OK terdeteksi; bukti GET assignment internal startup terpakai; server PID=$SERVER_PID port=$GAME_PORT_INSTANCE)"
      else
        echo "SERVER_ASSIGNMENT: GAGAL — penanda SERVER_ASSIGNMENT_OK tidak muncul pada log server dalam ~45 detik (SERVER_ASSIGNMENT_FETCH/SERVER_READY saja tidak diakui; SERVER_ASSIGNMENT_GAGAL atau server mati juga berakhir di sini)." >&2
        tampilkan_log_tersembunyi "$SERVER_LOG" "Log dedicated server per-instance"
        catat_kegagalan 1
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 5: PROBE_INSTANCE — P1 (token A) break, P2 (token B) ilegal
# ditolak lalu reconnect tetap, bad bertoken salah ditolak. Mengikuti
# pola loopback/harness lama persis (berkas tanda + berkas rilis).
# ---------------------------------------------------------------------------
echo "=== [PROBE_INSTANCE] Menjalankan probe P1/P2 ber-token dan bad ber-token-salah ==="
PROBE_OK=0
P1_RC=""
P2_RC=""
BAD_RC=""
if [ "$INSTANCE_SERVER_OK" -ne 1 ]; then
  echo "PROBE_INSTANCE: SKIPPED — tahap SERVER_ASSIGNMENT belum lulus (server_ok=$INSTANCE_SERVER_OK), jadi probe tidak dijalankan." >&2
else
  P1_LOG="$(mktemp /tmp/opencode/instance_p1.XXXXXX.log)"
  P2_LOG="$(mktemp /tmp/opencode/instance_p2.XXXXXX.log)"
  BAD_LOG="$(mktemp /tmp/opencode/instance_bad.XXXXXX.log)"
  SIGNAL_FILE="$(mktemp /tmp/opencode/instance_signal.XXXXXX.flag)"
  RELEASE_FILE="$(mktemp /tmp/opencode/instance_release.XXXXXX.flag)"
  rm -f "$SIGNAL_FILE" "$RELEASE_FILE"
  echo "PROBE_INSTANCE: menjalankan P1 (OPENCUE_ROLE=p1 OPENCUE_JOIN_TOKEN=<token A dari berkas 0600, tidak dicetak>) ..."
  OPENCUE_PORT="$GAME_PORT_INSTANCE" OPENCUE_ROLE=p1 OPENCUE_JOIN_TOKEN="$JOIN_TOKEN_A" OPENCUE_PROBE_SIGNAL_FILE="$SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$P1_LOG" 2>&1 &
  P1_PID=$!
  P1_SLOT=""
  for _ in $(seq 1 150); do
    if grep -q "PROBE_SLOT_OK" "$P1_LOG" 2>/dev/null; then
      P1_SLOT="ya"
      break
    fi
    if ! kill -0 "$P1_PID" 2>/dev/null; then
      break
    fi
    sleep 0.2
  done
  if [ -z "$P1_SLOT" ]; then
    echo "PROBE_INSTANCE: GAGAL — probe P1 tidak mendapat slot_nya (slot 1) dengan token A." >&2
    kill "$P1_PID" 2>/dev/null || true
  else
    echo "PROBE_INSTANCE: P1 mendapat slot; menjalankan P2 (OPENCUE_ROLE=p2 OPENCUE_JOIN_TOKEN=<token B dari berkas 0600, tidak dicetak>) ..."
    OPENCUE_PORT="$GAME_PORT_INSTANCE" OPENCUE_ROLE=p2 OPENCUE_JOIN_TOKEN="$JOIN_TOKEN_B" OPENCUE_PROBE_SIGNAL_FILE="$SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$P2_LOG" 2>&1 &
    P2_PID=$!
    P2_SLOT=""
    for _ in $(seq 1 150); do
      if grep -q "PROBE_SLOT_OK" "$P2_LOG" 2>/dev/null; then
        P2_SLOT="ya"
        break
      fi
      if ! kill -0 "$P2_PID" 2>/dev/null; then
        break
      fi
      sleep 0.2
    done
    if [ -z "$P2_SLOT" ]; then
      echo "PROBE_INSTANCE: GAGAL — probe P2 tidak mendapat slot_nya (slot 2) dengan token B." >&2
      kill "$P2_PID" 2>/dev/null || true
    else
      echo "PROBE_INSTANCE: P2 mendapat slot; menjalankan bad foreground dengan OPENCUE_JOIN_TOKEN=salah secara eksplisit (wajib ditolak tanpa slot>0) ..."
      OPENCUE_PORT="$GAME_PORT_INSTANCE" OPENCUE_ROLE=bad OPENCUE_JOIN_TOKEN="salah" timeout 60 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$BAD_LOG" 2>&1
      BAD_RC=$?
      echo "PROBE_INSTANCE_BAD_EXIT=$BAD_RC"
    fi
  fi
  if [ -n "$P1_PID" ]; then
    wait "$P1_PID"
    P1_RC=$?
    P1_PID=""
  fi
  if [ -n "$P2_PID" ]; then
    wait "$P2_PID"
    P2_RC=$?
    P2_PID=""
  fi
  echo "PROBE_INSTANCE_EXIT p1=${P1_RC:-belum_jalan} p2=${P2_RC:-belum_jalan} bad=${BAD_RC:-belum_jalan}"
  tampilkan_log_tersembunyi "$P1_LOG" "Log probe instance P1"
  tampilkan_log_tersembunyi "$P2_LOG" "Log probe instance P2"
  if [ -n "$BAD_RC" ]; then
    tampilkan_log_tersembunyi "$BAD_LOG" "Log probe instance BAD token-salah"
  fi
  P1_OK=0
  P2_OK=0
  BAD_OK=0
  if [ "$P1_RC" = "0" ] && grep -q "PROBE_SLOT_OK" "$P1_LOG" 2>/dev/null && grep -q "PROBE_OK" "$P1_LOG" 2>/dev/null; then
    P1_OK=1
  fi
  if [ "$P2_RC" = "0" ] && grep -q "PROBE_SLOT_OK" "$P2_LOG" 2>/dev/null && grep -q "PROBE_OK" "$P2_LOG" 2>/dev/null; then
    P2_OK=1
  fi
  if [ "$BAD_RC" = "0" ] && grep -q "PROBE_BAD_OK alasan=token_assignment_ditolak" "$BAD_LOG" 2>/dev/null; then
    BAD_OK=1
  fi
  if [ "$P1_OK" -eq 1 ] && [ "$P2_OK" -eq 1 ] && [ "$BAD_OK" -eq 1 ]; then
    PROBE_OK=1
    echo "PROBE_INSTANCE: LULUS (P1 token A diterima slot 1 dan break termuat; P2 token B diterima slot 2, tembakan ilegal ditolak, reconnect tetap; bad token-salah ditolak tanpa slot>0)"
  else
    echo "PROBE_INSTANCE: GAGAL (p1_ok=$P1_OK p2_ok=$P2_OK bad_token_salah_ok=$BAD_OK; exit p1=${P1_RC:-belum_jalan} p2=${P2_RC:-belum_jalan} bad=${BAD_RC:-belum_jalan}; log ditampilkan apa adanya di atas selain penyembunyian rahasia)." >&2
    if [ "$P1_OK" -ne 1 ] && [ -n "$P1_RC" ] && [ "$P1_RC" != "0" ]; then
      catat_kegagalan "$P1_RC"
    elif [ "$P2_OK" -ne 1 ] && [ -n "$P2_RC" ] && [ "$P2_RC" != "0" ]; then
      catat_kegagalan "$P2_RC"
    elif [ "$BAD_OK" -ne 1 ] && [ -n "$BAD_RC" ] && [ "$BAD_RC" != "0" ]; then
      catat_kegagalan "$BAD_RC"
    else
      catat_kegagalan 1
    fi
  fi
  # Nilai join token tidak lagi diperlukan sesudah probe instance.
  JOIN_TOKEN_A=""
  JOIN_TOKEN_B=""
  unset JOIN_TOKEN_A JOIN_TOKEN_B || true
fi

# ---------------------------------------------------------------------------
# Tahap 6: PERSIST_REPLAY — sesudah break termuat (PROBE_INSTANCE
# lulus), polling maks 30 detik menunggu berkas persisten server
# match_<match_id>_*.json di OPENCUE_REPLAY_DIR. Server masih hidup
# selama polling; sesudahnya (muncul maupun timeout) server milik
# skrip ini dimatikan bila masih hidup.
# ---------------------------------------------------------------------------
echo "=== [PERSIST_REPLAY] Menunggu berkas replay persisten server sesudah break (polling maks 30 detik) ==="
PERSIST_OK=0
REPLAY_FILE=""
SIG_FILE_PATH=""
SIG_ADA=0
SIG_BERMAKNA=0
if [ "$PROBE_OK" -ne 1 ]; then
  echo "PERSIST_REPLAY: SKIPPED — tahap PROBE_INSTANCE belum lulus, jadi break belum terbukti termuat di server; polling tidak dilakukan." >&2
elif [ -z "$SERVER_PID" ]; then
  echo "PERSIST_REPLAY: SKIPPED — server per-instance sudah tidak tercatat hidup (PID kosong); berkas persisten tidak dapat ditunggu dari server yang mati." >&2
else
  echo "PERSIST_REPLAY: polling $REPLAY_DIR/match_${MATCH_ID}_*.json setiap 0,2 detik selama maks 30 detik (server masih hidup selama tahap ini) ..."
  for _ in $(seq 1 150); do
    CANDIDATE="$(ls "$REPLAY_DIR"/match_"${MATCH_ID}"_*.json 2>/dev/null | head -n 1)" || CANDIDATE=""
    if [ -n "$CANDIDATE" ] && [ -f "$CANDIDATE" ]; then
      REPLAY_FILE="$CANDIDATE"
      break
    fi
    sleep 0.2
  done
  if [ -n "$REPLAY_FILE" ]; then
    PERSIST_OK=1
    REPLAY_COUNT="$(ls "$REPLAY_DIR"/match_"${MATCH_ID}"_*.json 2>/dev/null | wc -l | tr -d ' ')"
    echo "PERSIST_REPLAY: LULUS (berkas replay persisten server ditemukan: $REPLAY_FILE; jumlah berkas match_${MATCH_ID}_*.json=$REPLAY_COUNT)"
    echo "PERSIST_REPLAY: baris SERVER_REPLAY pada log server:"
    grep "SERVER_REPLAY" "$SERVER_LOG" 2>/dev/null || echo "  (tidak ada baris SERVER_REPLAY pada log server)"
    SIG_FILE_PATH="${REPLAY_FILE%.json}.sig"
    if [ -f "$SIG_FILE_PATH" ] && grep -q '[^[:space:]]' "$SIG_FILE_PATH" 2>/dev/null; then
      SIG_ADA=1
      SIG_BERMAKNA=1
      echo "PERSIST_REPLAY: berkas .sig sibling ditemukan dan berisi: $SIG_FILE_PATH (isi tidak dicetak; diteruskan sebagai SIG_FILE ke verifier)"
    elif [ -f "$SIG_FILE_PATH" ]; then
      SIG_ADA=1
      echo "PERSIST_REPLAY: berkas .sig sibling ada tetapi kosong: $SIG_FILE_PATH — diteruskan sebagai SIG_FILE ke verifier (terbaca sebagai expected_signature kosong; batas dinyatakan di tahap VERIFY_CLI)."
    else
      echo "PERSIST_REPLAY: berkas .sig sibling TIDAK ditemukan untuk $REPLAY_FILE — tahap VERIFY_CLI berjalan tanpa expected signature (batas dinyatakan di sana)."
    fi
  else
    echo "PERSIST_REPLAY: GAGAL — berkas match_${MATCH_ID}_*.json tidak muncul di $REPLAY_DIR dalam 30 detik sesudah break termuat di server." >&2
    echo "PERSIST_REPLAY: isi direktori replay saat timeout:" >&2
    ls -la "$REPLAY_DIR" >&2 2>/dev/null || echo "  (direktori tidak terbaca)" >&2
    echo "PERSIST_REPLAY: baris SERVER_REPLAY pada log server:" >&2
    grep "SERVER_REPLAY" "$SERVER_LOG" 2>/dev/null || echo "  (tidak ada baris SERVER_REPLAY pada log server)" >&2
    echo "PERSIST_REPLAY: bukti statis titik panggil persistensi pada server_main.gd:" >&2
    grep -n "_persist_replay_server" "$SERVER_MAIN" 2>/dev/null >&2 || echo "  (tidak ditemukan)" >&2
    tampilkan_log_tersembunyi "$SERVER_LOG" "Log dedicated server per-instance (isi lengkap saat PERSIST_REPLAY timeout)"
    catat_kegagalan 1
  fi
fi

# Sesudah tahap 6 (muncul maupun timeout): matikan server milik
# skrip ini bila masih hidup. Bila server mendukung exit-after-report
# tetapi masih hidup (belum ada game over/laporan), batas itu
# dinyatakan; bila tidak mendukung, pembunuhan oleh harness adalah
# adaptasi yang dinyatakan.
if [ -n "$SERVER_PID" ]; then
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    if [ "$SUPPORTS_EXIT_AFTER_REPORT" -eq 1 ]; then
      echo "SERVER_ASSIGNMENT: server masih hidup sesudah tahap PERSIST_REPLAY (exit-after-report disetel, tetapi belum ada game over/laporan yang memicunya pada checkpoint ini); harness membunuh server miliknya sekarang."
    else
      echo "SERVER_ASSIGNMENT: BATAS — server tidak mendukung OPENCUE_EXIT_AFTER_REPORT pada checkpoint ini; harness membunuh server miliknya sesudah tahap PERSIST_REPLAY sesuai adaptasi spesifikasi."
    fi
    echo "SERVER_ASSIGNMENT: mematikan dedicated server per-instance milik skrip ini (PID $SERVER_PID) ..."
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
    echo "SERVER_ASSIGNMENT: server per-instance berhenti."
  else
    wait "$SERVER_PID" 2>/dev/null
    SERVER_EXIT_RC=$?
    echo "SERVER_ASSIGNMENT: server per-instance sudah berhenti sendiri sesudah tahap PERSIST_REPLAY (exit server=$SERVER_EXIT_RC saat di-wait harness)."
  fi
  SERVER_PID=""
  tampilkan_log_tersembunyi "$SERVER_LOG" "Log dedicated server per-instance (akhir)"
fi

# ---------------------------------------------------------------------------
# Tahap 7: VERIFY_CLI — verifier CLI atas berkas replay persisten.
# Wajib exit 0. SIG_FILE hanya bila .sig sibling ada dan berisi.
# ---------------------------------------------------------------------------
echo "=== [VERIFY_CLI] Menjalankan verifier CLI atas berkas replay persisten server ==="
VERIFY_CLI_OK=0
if [ "$PERSIST_OK" -ne 1 ]; then
  echo "VERIFY_CLI: SKIPPED — tahap PERSIST_REPLAY belum lulus, jadi berkas replay persisten tidak tersedia untuk diverifikasi." >&2
  if [ -z "$VERIFIER_CLI_FILE" ]; then
    echo "VERIFY_CLI: tambahan — berkas verifier CLI (tests/server/run_verifier_cli.gd) juga belum ditemukan pada checkpoint ini, jadi tahap ini tetap BLOCKED tersendiri sesudah persistensi tersedia (kegagalan pertama yang tercatat tidak diubah)." >&2
  fi
elif [ -z "$VERIFIER_CLI_FILE" ]; then
  echo "VERIFY_CLI: BLOCKED — berkas tests/server/run_verifier_cli.gd belum mendarat (dicari di tests/server/ root repo dan game/tests/server/); verifier tidak dapat dijalankan." >&2
  catat_kegagalan 2
elif [ "$IMPORT_OK" -ne 1 ]; then
  echo "VERIFY_CLI: SKIPPED — tahap GODOT_IMPORT belum lulus, jadi biner Godot tidak tersedia." >&2
else
  VERIFIER_LOG="$(mktemp /tmp/opencode/instance_verifier.XXXXXX.log)"
  if [ "$SIG_BERMAKNA" -eq 1 ]; then
    echo "VERIFY_CLI: menjalankan godot --headless --path game --script $VERIFIER_CLI_FILE dengan env REPLAY_FILE=$REPLAY_FILE VERIFY_KEY=<token server, tidak dicetak> VERIFY_MATCH_ID=$MATCH_ID SIG_FILE=$SIG_FILE_PATH ..."
    REPLAY_FILE="$REPLAY_FILE" VERIFY_KEY="$GODOT_SERVER_TOKEN" VERIFY_MATCH_ID="$MATCH_ID" VERIFY_WINNER_ID="$PLAYER_A_ID" VERIFY_ALLOW_IN_PROGRESS=1 SIG_FILE="$SIG_FILE_PATH" timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" --script "$VERIFIER_CLI_FILE" >"$VERIFIER_LOG" 2>&1
    VERIFIER_RC=$?
  elif [ "$SIG_ADA" -eq 1 ]; then
    echo "VERIFY_CLI: menjalankan godot --headless --path game --script $VERIFIER_CLI_FILE dengan env REPLAY_FILE=$REPLAY_FILE VERIFY_KEY=<token server, tidak dicetak> VERIFY_MATCH_ID=$MATCH_ID SIG_FILE=$SIG_FILE_PATH ..."
    echo "VERIFY_CLI: BATAS — .sig ditulis server tetapi kosong untuk berkas replay ini; verifier membaca expected_signature kosong sehingga pemeriksaan tanda tangan dilewati. Yang dinilai tahap ini hanya replay-ok internal verifier, bukan kecocokan tanda tangan server."
    REPLAY_FILE="$REPLAY_FILE" VERIFY_KEY="$GODOT_SERVER_TOKEN" VERIFY_MATCH_ID="$MATCH_ID" VERIFY_WINNER_ID="$PLAYER_A_ID" VERIFY_ALLOW_IN_PROGRESS=1 SIG_FILE="$SIG_FILE_PATH" timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" --script "$VERIFIER_CLI_FILE" >"$VERIFIER_LOG" 2>&1
    VERIFIER_RC=$?
  else
    echo "VERIFY_CLI: menjalankan godot --headless --path game --script $VERIFIER_CLI_FILE dengan env REPLAY_FILE=$REPLAY_FILE VERIFY_KEY=<token server, tidak dicetak> VERIFY_MATCH_ID=$MATCH_ID tanpa SIG_FILE (env SIG_FILE dicabut) ..."
    echo "VERIFY_CLI: BATAS — .sig tidak ada/kosong untuk berkas replay ini; verifier berjalan tanpa expected signature. Yang dibuktikan bukan kecocokan tanda tangan server, hanya replay-ok internal dari verifier (bila exit 0)."
    env -u SIG_FILE REPLAY_FILE="$REPLAY_FILE" VERIFY_KEY="$GODOT_SERVER_TOKEN" VERIFY_MATCH_ID="$MATCH_ID" VERIFY_WINNER_ID="$PLAYER_A_ID" VERIFY_ALLOW_IN_PROGRESS=1 timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" --script "$VERIFIER_CLI_FILE" >"$VERIFIER_LOG" 2>&1
    VERIFIER_RC=$?
  fi
  tampilkan_log_tersembunyi "$VERIFIER_LOG" "Log verifier CLI"
  echo "VERIFY_CLI_EXIT=$VERIFIER_RC"
  if [ "$VERIFIER_RC" -ne 0 ] || ! grep -q "^VERIFY_OK" "$VERIFIER_LOG" 2>/dev/null; then
    echo "VERIFY_CLI: GAGAL exit=$VERIFIER_RC (penanda VERIFY_OK pada log verifier: $(grep -c "^VERIFY_OK" "$VERIFIER_LOG" 2>/dev/null || true) baris; output verifier ditampilkan apa adanya di atas selain penyembunyian rahasia). Exit 0 tanpa penanda VERIFY_OK tidak diakui sebagai lulus." >&2
    if [ "$VERIFIER_RC" -ne 0 ]; then
      catat_kegagalan "$VERIFIER_RC"
    else
      catat_kegagalan 1
    fi
  else
    VERIFY_CLI_OK=1
    if [ "$SIG_BERMAKNA" -eq 1 ]; then
      echo "VERIFY_CLI: LULUS (verifier keluar exit 0 dengan SIG_FILE diteruskan; berkas replay terverifikasi termasuk tanda tangannya menurut kontrak verifier CLI)"
    else
      echo "VERIFY_CLI: LULUS TERBATAS — verifier keluar exit 0 TANPA expected signature (.sig tidak ada/kosong); batas ini dinyatakan eksplisit: replay-ok internal terverifikasi, kecocokan tanda tangan server BELUM terverifikasi oleh tahap ini."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 8: VERIFY_BACKEND_REPLAY — GET replay internal bertoken.
# Pada tahap ini (belum ada game over) kriteria yang diterima adalah
# 404 berbody error replay-spesifik. 404 routing -> BLOCKED; status
# lain -> GAGAL. Body hanya diklasifikasikan (kode/pesan).
# ---------------------------------------------------------------------------
echo "=== [VERIFY_BACKEND_REPLAY] Memeriksa GET /internal/matches/<match_id>/replay dengan token server (harap 404 error replay) ==="
VERIFY_BACKEND_REPLAY_OK=0
if [ "$API_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND_REPLAY: SKIPPED — tahap API_STACK belum lulus." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND_REPLAY: SKIPPED — tahap SETUP_MATCH belum lulus, jadi match_id belum tersedia." >&2
elif [ "$CURL_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND_REPLAY: BLOCKED — biner curl tidak ditemukan." >&2
  catat_kegagalan 2
else
  BACKEND_REPLAY_BODY="$(mktemp /tmp/opencode/instance_backend_replay.XXXXXX.json)"
  echo "VERIFY_BACKEND_REPLAY: mengirim GET http://127.0.0.1:$API_PORT/internal/matches/$MATCH_ID/replay dengan header X-Server-Token <token server, tidak dicetak> ..."
  KODE_BACKEND_REPLAY="$(curl -s -o "$BACKEND_REPLAY_BODY" -w '%{http_code}' --max-time 10 -H "X-Server-Token: $GODOT_SERVER_TOKEN" "http://127.0.0.1:$API_PORT/internal/matches/$MATCH_ID/replay" 2>/dev/null)" || KODE_BACKEND_REPLAY=""
  REPLAY_PARSED="$(python3 - "$BACKEND_REPLAY_BODY" <<'PYEOF_INNER'
import json
import sys

code = ""
message = ""
parse_ok = "tidak"
try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as berkas:
        data = json.load(berkas)
    if isinstance(data, dict):
        parse_ok = "ya"
        err = data.get("error")
        if isinstance(err, dict):
            code = str(err.get("code", ""))
            message = str(err.get("message", ""))
        elif isinstance(err, str):
            message = err
        else:
            code = str(data.get("code", ""))
            message = str(data.get("message", ""))
except Exception:
    pass
mentions = "ya" if "replay" in (code + " " + message).lower() else "tidak"
def bersih(teks):
    return teks.replace("\n", " ").replace("\r", " ")[:300]
print("parse_ok=" + parse_ok)
print("code=" + bersih(code))
print("message=" + bersih(message))
print("mentions_replay=" + mentions)
PYEOF_INNER
)"
  RB_PARSE=""
  RB_CODE=""
  RB_MESSAGE=""
  RB_MENTIONS=""
  while IFS='=' read -r kunci nilai; do
    case "$kunci" in
      parse_ok) RB_PARSE="$nilai" ;;
      code) RB_CODE="$nilai" ;;
      message) RB_MESSAGE="$nilai" ;;
      mentions_replay) RB_MENTIONS="$nilai" ;;
    esac
  done <<< "$REPLAY_PARSED"
  echo "VERIFY_BACKEND_REPLAY: status terbaca='${KODE_BACKEND_REPLAY:-tidak ada balasan}' parse_body=$RB_PARSE code_error='$RB_CODE' message_error='$RB_MESSAGE' menyebut_replay=$RB_MENTIONS"
  if [ "$KODE_BACKEND_REPLAY" = "404" ] && [ "$RB_MENTIONS" = "ya" ]; then
    VERIFY_BACKEND_REPLAY_OK=1
    echo "VERIFY_BACKEND_REPLAY: LULUS (HTTP 404 berbody error replay-spesifik pada tahap sebelum game over — bukti jalur replay backend belum terisi; klaim dibatasi persis pada itu)"
  elif [ "$KODE_BACKEND_REPLAY" = "404" ]; then
    echo "VERIFY_BACKEND_REPLAY: BLOCKED — HTTP 404 terbaca TETAPI body bukan error replay (body terklasifikasi di atas); ini 404 routing/umum, bukan bukti jalur replay backend yang ada namun belum terisi. Endpoint /internal/matches/<match_id>/replay belum terdaftar pada backend yang diuji (selaras deteksi statis main.go)." >&2
    echo "VERIFY_BACKEND_REPLAY: isi body (head 500 byte):" >&2
    head -c 500 "$BACKEND_REPLAY_BODY" >&2 2>/dev/null || true
    echo "" >&2
    catat_kegagalan 2
  else
    echo "VERIFY_BACKEND_REPLAY: GAGAL — GET replay internal membalas status '${KODE_BACKEND_REPLAY:-tidak ada balasan}', bukan 404 yang diharapkan pada tahap sebelum game over (replay backend belum seharusnya terisi; status lain dibaca apa adanya)." >&2
    echo "VERIFY_BACKEND_REPLAY: isi body (head 500 byte):" >&2
    head -c 500 "$BACKEND_REPLAY_BODY" >&2 2>/dev/null || true
    echo "" >&2
    catat_kegagalan 1
  fi
fi

# ---------------------------------------------------------------------------
# Ringkasan jujur + batas yang dinyatakan eksplisit. Exit akhir =
# kegagalan pertama yang tercatat di atas.
# ---------------------------------------------------------------------------
echo "=== Ringkasan tahap bukti per-instance ==="
echo "GODOT_IMPORT=$IMPORT_OK API_STACK=$API_OK SETUP_MATCH=$SETUP_OK DETEKSI_ASSIGNMENT_CODE=$ASSIGN_CODE_OK REPLAY_DIR_CODE=$REPLAY_DIR_CODE_OK BUAT_ASSIGNMENT=$ASSIGN_OK SERVER_ASSIGNMENT=$INSTANCE_SERVER_OK PROBE_INSTANCE=$PROBE_OK PERSIST_REPLAY=$PERSIST_OK VERIFY_CLI=$VERIFY_CLI_OK VERIFY_BACKEND_REPLAY=$VERIFY_BACKEND_REPLAY_OK"
echo "KETERBATASAN DAN ADAPTASI PADA RUN INI (dinyatakan eksplisit):"
if [ "$SUPPORTS_EXIT_AFTER_REPORT" -eq 1 ]; then
  echo "- OPENCUE_EXIT_AFTER_REPORT dibaca server_main.gd dan disetel ke 1 pada tahap SERVER_ASSIGNMENT."
else
  echo "- OPENCUE_EXIT_AFTER_REPORT TIDAK dibaca server_main.gd pada checkpoint ini; env itu tidak disetel dan harness membunuh server miliknya sesudah tahap PERSIST_REPLAY (adaptasi spesifikasi). Bukti jalur keluar-diri server sesudah laporan BELUM dicakup run ini."
fi
if [ "$SUPPORTS_MATCH_DEADLINE" -eq 1 ]; then
  echo "- OPENCUE_MATCH_DEADLINE_SEC dibaca server_main.gd dan disetel ke 600; penegakannya oleh server itu sendiri hanya terbukti sejauh perilaku server pada run ini."
else
  echo "- OPENCUE_MATCH_DEADLINE_SEC TIDAK dibaca server_main.gd pada checkpoint ini; env itu disetel ke 600 sesuai spesifikasi run tetapi diabaikan server. Penegakan deadline per-instance oleh server BELUM terbukti pada run ini."
fi
if [ -n "$VERIFIER_CLI_FILE" ]; then
  echo "- Berkas verifier CLI tersedia pada checkpoint ini ($VERIFIER_CLI_FILE); hasil tahap VERIFY_CLI di atas adalah bukti pada run ini."
else
  echo "- Berkas verifier CLI (tests/server/run_verifier_cli.gd) belum tersedia pada checkpoint ini; verifikasi CLI atas berkas replay persisten BELUM dicakup run ini selain pernyataan BLOCKED/SKIPPED pada tahap VERIFY_CLI."
fi
echo "- Tahap VERIFY_BACKEND_REPLAY hanya membuktikan status+klasifikasi body GET replay pada tahap sebelum game over ini; tahap ini tidak membuktikan pengiriman replay backend sesudah game over."
echo "- Break probe bukan game over; tahap PERSIST_REPLAY membuktikan keberadaan berkas dari tembakan sukses yang benar-benar terjadi pada run ini (bukti grep titik panggil persistensi ditampilkan pada tahap deteksi/PERSIST_REPLAY), dan tahap VERIFY_CLI dibaca apa adanya terhadap kontrak verifier CLI aktual pada checkpoint ini (termasuk syaratnya sendiri atas rekaman)."
echo "- Direktori replay $REPLAY_DIR ditinggalkan untuk pemeriksaan; token dan log sementara dihapus trap CLEANUP."

echo "=== Uji pembuktian rantai per-instance selesai (exit akhir = kegagalan pertama: $FINAL_EXIT) ==="
exit "$FINAL_EXIT"
