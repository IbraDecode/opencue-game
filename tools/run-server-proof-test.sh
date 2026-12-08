#!/usr/bin/env bash
# Uji pembuktian rantai server-ke-backend OpenCue secara nyata, per tahap:
#   1. GODOT_IMPORT    : pola pencarian biner sama seperti harness backend
#        (tools/run-backend-integration-test.sh), lalu import headless
#        proyek game/ (wajib sebelum probe GDScript).
#   2. API_STACK       : dari backend/, dengan
#        COMPOSE_PROJECT_NAME=opencue_proof jalankan
#        docker compose up -d --build postgres redis api.
#        GODOT_SERVER_TOKEN digenerate acak per run oleh skrip ini
#        (python3 secrets.token_hex(32); cadangan openssl rand -hex 32)
#        dan TIDAK PERNAH dicetak. Port host api: API_PORT pemanggil
#        dihormati; bila tidak diset, port bebas pertama mulai 18081.
#        Lalu tunggu GET /healthz membalas 200, maks 90 detik.
#   3. SETUP_MATCH     : tools/proof_setup.py setup (urllib stdlib):
#        register dua pemain unik, keduanya POST
#        /api/v1/matchmaking/queue ranked sampai matched; stdout hanya
#        JSON {match_id, player_a_id, player_b_id}; token disimpan ke
#        /tmp/opencode/proof_tokens.json (0600, tak dicetak).
#   4. DETEKSI_ASSIGNMENT: deteksi statis kode assignment yang
#        mendarat (handler+route backend, fetch internal di server,
#        var join_token di klien). Bila belum lengkap, tahap
#        assignment dinyatakan BLOCKED dengan bukti grep dan runner
#        MELANJUTKAN rantai lama (reporter) apa adanya; exit akhir
#        tetap BLOCKED (2), tidak pernah diklaim lulus.
#   4b. DETEKSI_ATESTASI: deteksi statis gerbang verifikasi dua fase
#        yang sudah mendarat (backend pending_verification +
#        verification_status + endpoint verify; probe/reporter
#        attest_verification_async + verify_replay_text lokal).
#        Bila belum lengkap, tahap ini BLOCKED dengan bukti grep,
#        rantai reporter tetap dijalankan apa adanya sebagai
#        regresi, dan exit akhir tetap BLOCKED (2) — tidak pernah
#        diklaim lulus untuk gerbang ini.
#   5. INTERNAL_NEGATIF: POST /internal/matches/<match_id>/result
#        TANPA header token apa pun; wajib HTTP 401 (token env memang
#        ter-set). Gagal membatalkan PROBE_REPORTER lama. BERNILAI
#        TETAP pada sprint gerbang verifikasi: tanpa token wajib
#        tetap 401 karena GODOT_SERVER_TOKEN memang ter-set pada
#        stack proof ini (bukan 503).
#   6. BUAT_ASSIGNMENT (hanya bila deteksi lulus): proof_setup.py
#        assignment (POST sebagai A, mundur GET hanya pada 404/405)
#        lalu assignment-b (GET sebagai B, mundur POST hanya pada
#        404/405). Join token A/B hanya hidup di berkas token
#        sementara 0600, tangkapan/variabel runner ini (tidak pernah
#        di-echo; stdout assignment yang memuat token TIDAK dicetak),
#        dan env proses probe anak. Pemetaan wajib player1=A/player2=B.
#   7. SERVER_ASSIGNMENT + PROBE_ASSIGNMENT (hanya bila deteksi
#        lulus): naikkan dedicated server sungguhan (server_main.tscn)
#        dengan env OPENCUE_BACKEND_MATCH_ID, GODOT_SERVER_TOKEN,
#        OPENCUE_BACKEND_URL, OPENCUE_PORT; tunggu penanda log server
#        bahwa assignment internal sudah terpakai/dimuat (bukan
#        hanya SERVER_READY). Lalu probe P1 ber-token-A (wajib slot
#        1), probe P2 ber-token-B (wajib slot 2; alur ilegal ditolak
#        + break + reconnect lama), dan probe bad dengan
#        OPENCUE_JOIN_TOKEN=salah secara eksplisit (wajib ditolak
#        tanpa slot>0). Server dimatikan hanya milik skrip ini.
#   8. VERIFY_ASSIGNMENT: (a) penanda assignment internal ada pada
#        log server; (b) GET daftar match pemain A membuktikan match
#        assignment TIDAK selesai oleh loopback ini (break bukan
#        game over: status bukan finished dan result_source bukan
#        dedicated_server). Verifikasi ini dijalankan SEBELUM
#        PROBE_REPORTER lama menyelesaikan match yang sama.
#   9. PROBE_REPORTER  : probe reporter dedicated server melaporkan
#        hasil ke endpoint internal bertoken untuk match yang sama
#        (OPENCUE_WINNER_ID=A), lalu kini juga melakukan ATESTASI:
#        verifikasi lokal replay-nya sendiri
#        (MatchRecorder.verify_replay_text) dan POST verify
#        (attest_verification_async) ke backend. Atestasi ini
#        self-attestation oleh proses producer yang sama (lihat
#        keterbatasan di akhir berkas).
#   10. VERIFY_BACKEND : GET match pemain A wajib kini berstatus
#        finished + verification_status verified (bukan lagi cukup
#        finished/dedicated_server dari fase laporan), ditambah
#        result_source="dedicated_server" dan replay_hash cocok/
#        berformat 64-hex terhadap log probe reporter.
#   11. CLEANUP        : trap EXIT menghapus berkas token/log/flag
#        sementara, mematikan dedicated server assignment bila
#        masih hidup, dan docker compose down -v hanya bila stack
#        dimulai skrip ini.
#
# Kriteria akhir: semua tahap lulus -> exit 0. Exit akhir adalah
# kegagalan pertama (prasyarat/BLOCKED bernilai 2; kegagalan perintah
# diteruskan apa adanya; kegagalan verifikasi bernilai 1).
# Semua pesan skrip berbahasa Indonesia. Token/rahasia tidak dicetak
# (log server/probe assignment ditampilkan lewat penyembunyi nilai
# rahasia yang dikenal skrip ini).
#
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
BACKEND_DIR="$ROOT/backend"
COMPOSE_FILE="$BACKEND_DIR/docker-compose.yml"
COMPOSE_PROJECT_NAME="opencue_proof"
export COMPOSE_PROJECT_NAME
TOKENS_FILE="/tmp/opencode/proof_tokens.json"
PROOF_SETUP="$ROOT/tools/proof_setup.py"

FINAL_EXIT=0
STACK_STARTED=0
IMPORT_LOG=""
PROBE_LOG=""
VERIFY_FILE=""
ASSIGN_SERVER_LOG=""
ASSIGN_P1_LOG=""
ASSIGN_P2_LOG=""
ASSIGN_BAD_LOG=""
ASSIGN_SIGNAL_FILE=""
ASSIGN_RELEASE_FILE=""
ASSIGN_VERIFY_FILE=""
ASSIGN_SERVER_PID=""
JOIN_TOKEN_A=""
JOIN_TOKEN_B=""

catat_kegagalan() {
  # Kegagalan pertama yang tercatat menjadi exit akhir; berikutnya tidak
  # menimpanya (pola harness backend).
  if [ "$FINAL_EXIT" -eq 0 ]; then
    FINAL_EXIT="$1"
  fi
}

## Tampilkan satu berkas log dengan nilai rahasia yang dikenal
## skrip ini (semua nilai string berkas token sementara 0600 dan
## GODOT_SERVER_TOKEN) diganti penanda. Log probe dengan sendirinya
## tidak mencetak token, tetapi log server ditampilkan apa adanya
## selain penyembunyian nilai-nilai persis ini.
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
  if [ -n "${ASSIGN_SERVER_PID:-}" ]; then
    echo "Menurunkan dedicated server assignment milik skrip ini (PID $ASSIGN_SERVER_PID) ..."
    kill "$ASSIGN_SERVER_PID" 2>/dev/null || true
    wait "$ASSIGN_SERVER_PID" 2>/dev/null || true
    ASSIGN_SERVER_PID=""
  fi
  # Berkas token/log sementara selalu dihapus, termasuk bila stack gagal.
  rm -f "$TOKENS_FILE"
  for berkas_sementara in "$IMPORT_LOG" "$PROBE_LOG" "$VERIFY_FILE" "$ASSIGN_SERVER_LOG" "$ASSIGN_P1_LOG" "$ASSIGN_P2_LOG" "$ASSIGN_BAD_LOG" "$ASSIGN_SIGNAL_FILE" "$ASSIGN_RELEASE_FILE" "$ASSIGN_VERIFY_FILE"; do
    if [ -n "$berkas_sementara" ]; then
      rm -f "$berkas_sementara"
    fi
  done
  exit "$rc"
}
trap cleanup EXIT

mkdir -p /tmp/opencode
rm -f "$TOKENS_FILE"

echo "=== Uji pembuktian rantai server ke backend OpenCue (proyek compose $COMPOSE_PROJECT_NAME) ==="

# ---------------------------------------------------------------------------
# Prasyarat umum: docker/compose, python3 (setup+token), curl (healthz,
# negatif, verifikasi). GODOT_IMPORT diperiksa sendiri pada tahapnya.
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
  echo "PRASYARAT: BLOCKED — biner curl tidak ditemukan; healthz, uji negatif internal, dan verifikasi akhir tidak dapat dijalankan." >&2
  CURL_OK=0
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Port host: API_PORT pemanggil dihormati; bila tidak diset, port bebas
# pertama mulai 18081 (pola harness backend). Postgres/redis: default
# compose bila bebas, selain itu port bebas cadangan (hanya pemetaan
# host; DATABASE_URL internal compose tidak berubah).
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
# ini dan env proses anak; nilai TIDAK PERNAH dicetak ke log. Tidak ada
# token yang di-hardcode di repo.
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
  echo "GODOT_SERVER_TOKEN: digenerate acak per run (32 byte hex) untuk stack dan probe ini; nilai tidak dicetak."
else
  echo "PRASYARAT: BLOCKED — GODOT_SERVER_TOKEN acak tidak dapat digenerate (dicoba python3 secrets lalu openssl)." >&2
  catat_kegagalan 2
  GODOT_SERVER_TOKEN=""
fi

echo "Konfigurasi uji: proyek=$COMPOSE_PROJECT_NAME layanan=postgres redis api; port host api=$API_PORT postgres=$POSTGRES_PORT redis=$REDIS_PORT; AUTH_SECRET memakai contoh lokal compose; DATABASE_URL bawaan compose."

# ---------------------------------------------------------------------------
# Tahap 1: GODOT_IMPORT — pola pencarian sama seperti harness backend.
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
    IMPORT_LOG="$(mktemp /tmp/opencode/proof_import.XXXXXX.log)"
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
  echo "API_STACK: menjalankan docker compose up -d --build postgres redis api (proyek $COMPOSE_PROJECT_NAME; GODOT_SERVER_TOKEN ter-generate per run dan tidak dicetak) ..."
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
# Tahap 3: SETUP_MATCH — proof_setup.py setup (stdout hanya JSON ids).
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
      echo "SETUP_MATCH: GAGAL — berkas token sementara $TOKENS_FILE tidak ada/kosong sesudah setup; verifikasi akhir tidak dapat dilakukan." >&2
      catat_kegagalan 1
    else
      SETUP_OK=1
      echo "SETUP_MATCH: LULUS (match_id=$MATCH_ID player_a_id=$PLAYER_A_ID player_b_id=$PLAYER_B_ID)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap DETEKSI_ASSIGNMENT — deteksi statis kode assignment yang
# sudah mendarat. Ini gerbang kejujuran tahap assignment: bila kode
# backend/server/klien mana pun belum ada, tahap assignment
# dinyatakan BLOCKED dengan bukti grep, rantai assignment dilewati,
# dan rantai lama (INTERNAL_NEGATIF -> PROBE_REPORTER ->
# VERIFY_BACKEND) tetap dijalankan apa adanya. BLOCKED tercatat
# sebagai kegagalan pertama (exit akhir 2) agar tidak pernah lulus
# tersamar.
# ---------------------------------------------------------------------------
echo "=== [DETEKSI_ASSIGNMENT] Memeriksa kode assignment backend/server/klien yang sudah mendarat ==="
ASSIGN_CODE_OK=0
ASSIGN_BACKEND_OK=0
ASSIGN_SERVER_CODE_OK=0
ASSIGN_CLIENT_OK=0
if grep -q "assignment" "$BACKEND_DIR/internal/matches/handler.go" 2>/dev/null \
    && grep -q "assignment" "$BACKEND_DIR/cmd/api/main.go" 2>/dev/null; then
  ASSIGN_BACKEND_OK=1
fi
if grep -qi "assignment" "$ROOT/game/server/server_main.gd" 2>/dev/null; then
  ASSIGN_SERVER_CODE_OK=1
fi
if grep -q "join_token" "$ROOT/game/server/multiplayer_client.gd" 2>/dev/null; then
  ASSIGN_CLIENT_OK=1
fi
if [ "$ASSIGN_BACKEND_OK" -eq 1 ] && [ "$ASSIGN_SERVER_CODE_OK" -eq 1 ] \
    && [ "$ASSIGN_CLIENT_OK" -eq 1 ]; then
  ASSIGN_CODE_OK=1
  echo "DETEKSI_ASSIGNMENT: LULUS deteksi statis (backend handler+route assignment=ada, server_main assignment=ada, klien join_token=ada); tahap assignment runtime dijalankan di tahap berikutnya."
else
  echo "DETEKSI_ASSIGNMENT: BLOCKED — rantai assignment belum mendarat lengkap pada checkpoint ini (backend=$ASSIGN_BACKEND_OK server_main=$ASSIGN_SERVER_CODE_OK klien_join_token=$ASSIGN_CLIENT_OK). Bukti pemeriksaan:" >&2
  for berkas_deteksi in "$BACKEND_DIR/internal/matches/handler.go" "$BACKEND_DIR/cmd/api/main.go" "$ROOT/game/server/server_main.gd" "$ROOT/game/server/multiplayer_client.gd"; do
    if [ -f "$berkas_deteksi" ]; then
      echo "  $berkas_deteksi:" >&2
      grep -n "assignment\|join_token" "$berkas_deteksi" 2>/dev/null | head -n 5 >&2 || true
      if ! grep -q "assignment\|join_token" "$berkas_deteksi" 2>/dev/null; then
        echo "    (tidak ditemukan kata assignment/join_token)" >&2
      fi
    else
      echo "  $berkas_deteksi: BERKAS TIDAK ADA" >&2
    fi
  done
  echo "DETEKSI_ASSIGNMENT: tahap BUAT_ASSIGNMENT/SERVER_ASSIGNMENT/PROBE_ASSIGNMENT/VERIFY_ASSIGNMENT akan SKIPPED (bukan lulus); rantai lama reporter tetap dijalankan sebagai regresi." >&2
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Tahap DETEKSI_ATESTASI — deteksi statis gerbang verifikasi dua
# fase yang sudah mendarat: backend (status pending_verification,
# field verification_status, endpoint verify) dan atestasi pada
# probe reporter/reporter (attest_verification_async untuk POST
# verify + verify_replay_text untuk verifikasi lokal). Bila belum
# lengkap, tahap ini BLOCKED dengan bukti grep dan tercatat
# sebagai kegagalan pertama (exit akhir 2) agar tidak pernah
# diklaim lulus tersamar; rantai reporter tetap dijalankan apa
# adanya sebagai regresi dan VERIFY_BACKEND tetap memakai
# kriteria baru finished+verified.
# ---------------------------------------------------------------------------
echo "=== [DETEKSI_ATESTASI] Memeriksa kode gerbang verifikasi dua fase dan atestasi probe yang sudah mendarat ==="
ATTEST_BACKEND_OK=0
ATTEST_PROBE_OK=0
ATTEST_CODE_OK=0
if grep -rq "pending_verification" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null \
    && grep -rq "verification_status" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null \
    && grep -rqE "InternalVerify|/verify" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null; then
  ATTEST_BACKEND_OK=1
fi
if grep -qE "attest_verification_async|verify_replay_text" "$ROOT/tests/server/probe_reporter.gd" 2>/dev/null \
    || grep -qE "attest_verification_async" "$ROOT/game/server/backend_reporter.gd" 2>/dev/null; then
  ATTEST_PROBE_OK=1
fi
echo "DETEKSI_ATESTASI: deteksi statis — gerbang_backend=$ATTEST_BACKEND_OK atestasi_probe=$ATTEST_PROBE_OK."
echo "DETEKSI_ATESTASI: bukti grep backend (pending_verification):"
grep -rn "pending_verification" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || true
if ! grep -rq "pending_verification" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null; then
  echo "  (pending_verification tidak ditemukan pada kode backend)" >&2
fi
echo "DETEKSI_ATESTASI: bukti grep backend (verification_status):"
grep -rn "verification_status" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || true
if ! grep -rq "verification_status" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null; then
  echo "  (verification_status tidak ditemukan pada kode backend)" >&2
fi
echo "DETEKSI_ATESTASI: bukti grep backend (endpoint verify):"
grep -rnE "InternalVerify|/verify" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || true
if ! grep -rqE "InternalVerify|/verify" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null; then
  echo "  (endpoint verify tidak ditemukan pada kode backend)" >&2
fi
echo "DETEKSI_ATESTASI: bukti grep atestasi pada probe reporter (attest_verification_async/verify_replay_text):"
grep -nE "attest_verification_async|verify_replay_text" "$ROOT/tests/server/probe_reporter.gd" 2>/dev/null | head -n 10 || true
if ! grep -qE "attest_verification_async|verify_replay_text" "$ROOT/tests/server/probe_reporter.gd" 2>/dev/null; then
  echo "  (atestasi tidak ditemukan pada tests/server/probe_reporter.gd)" >&2
fi
echo "DETEKSI_ATESTASI: bukti grep atestasi pada BackendReporter (attest_verification_async):"
grep -nE "attest_verification_async" "$ROOT/game/server/backend_reporter.gd" 2>/dev/null | head -n 5 || true
if ! grep -qE "attest_verification_async" "$ROOT/game/server/backend_reporter.gd" 2>/dev/null; then
  echo "  (attest_verification_async tidak ditemukan pada game/server/backend_reporter.gd)" >&2
fi
if [ "$ATTEST_BACKEND_OK" -eq 1 ] && [ "$ATTEST_PROBE_OK" -eq 1 ]; then
  ATTEST_CODE_OK=1
  echo "DETEKSI_ATESTASI: LULUS deteksi statis (gerbang backend dua fase terdeteksi pada kode aktual dan atestasi probe/reporter terdeteksi); VERIFY_BACKEND memakai kriteria baru finished + verification_status verified."
else
  echo "DETEKSI_ATESTASI: BLOCKED — gerbang verifikasi dua fase dan/atau atestasi probe belum mendarat lengkap pada checkpoint ini (gerbang_backend=$ATTEST_BACKEND_OK atestasi_probe=$ATTEST_PROBE_OK), dengan bukti grep di atas. Rantai reporter tetap dijalankan apa adanya sebagai regresi; kriteria VERIFY_BACKEND tetap finished+verified sehingga ketiadaan atestasi terlihat apa adanya. Tahap ini tidak diklaim lulus." >&2
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Tahap 4: INTERNAL_NEGATIF — POST internal tanpa token ke match nyata
# sebelum probe sukses. Token env memang ter-set, jadi balasan yang
# benar adalah 401 (bukan 503). Isi balasan dibuang.
# ---------------------------------------------------------------------------
echo "=== [INTERNAL_NEGATIF] POST internal tanpa header token ke match yang sama (harap 401) ==="
NEGATIF_OK=0
if [ "$SETUP_OK" -ne 1 ]; then
  echo "INTERNAL_NEGATIF: SKIPPED — tahap SETUP_MATCH belum lulus, jadi match_id nyata belum tersedia." >&2
elif [ "$CURL_OK" -ne 1 ]; then
  echo "INTERNAL_NEGATIF: BLOCKED — biner curl tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "INTERNAL_NEGATIF: mengirim POST http://127.0.0.1:$API_PORT/internal/matches/$MATCH_ID/result tanpa header token apa pun ..."
  KODE_NEGATIF="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' --data '{}' "http://127.0.0.1:$API_PORT/internal/matches/$MATCH_ID/result" 2>/dev/null)" || KODE_NEGATIF=""
  case "$KODE_NEGATIF" in
    401)
      NEGATIF_OK=1
      echo "INTERNAL_NEGATIF: LULUS (POST tanpa token ditolak dengan status HTTP 401, sesuai harapan karena GODOT_SERVER_TOKEN memang ter-set)"
      ;;
    200)
      echo "INTERNAL_NEGATIF: GAGAL — POST /internal/matches/$MATCH_ID/result tanpa token membalas 200; endpoint internal dapat ditembus tanpa autentikasi server." >&2
      catat_kegagalan 1
      ;;
    503)
      echo "INTERNAL_NEGATIF: GAGAL — POST tanpa token membalas 503; padahal GODOT_SERVER_TOKEN digenerate skrip ini dan seharusnya ter-set pada layanan api (rantai token putus)." >&2
      catat_kegagalan 1
      ;;
    *)
      echo "INTERNAL_NEGATIF: GAGAL — POST tanpa token membalas status '${KODE_NEGATIF:-tidak ada balasan}', bukan 401 yang diharapkan." >&2
      catat_kegagalan 1
      ;;
  esac
fi

# ---------------------------------------------------------------------------
# Tahap BUAT_ASSIGNMENT — assignment backend untuk match yang sama:
# POST sebagai A lalu GET sebagai B lewat proof_setup.py. Stdout
# kedua subcommand MEMUAT join_token sisi masing-masing, jadi stdout
# itu hanya ditangkap variabel runner dan TIDAK PERNAH di-echo; yang
# dicetak runner hanya match/player id dan panjang token. Nilai token
# diambil runner dari berkas token sementara 0600 untuk env probe.
# ---------------------------------------------------------------------------
echo "=== [BUAT_ASSIGNMENT] Membuat assignment backend lewat tools/proof_setup.py (token tidak dicetak) ==="
ASSIGN_OK=0
ASSIGN_P1_ID=""
ASSIGN_P2_ID=""
if [ "$ASSIGN_CODE_OK" -ne 1 ]; then
  echo "BUAT_ASSIGNMENT: SKIPPED — tahap DETEKSI_ASSIGNMENT belum lulus (BLOCKED sudah tercatat); assignment tidak dibuat." >&2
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
      echo "BUAT_ASSIGNMENT: GAGAL — assignment A tidak konsisten dengan match setup (assignment match=$ASSIGN_A_MATCH player1=$ASSIGN_P1_ID player2=$ASSIGN_P2_ID; setup match=$MATCH_ID player_a=$PLAYER_A_ID player_b=$PLAYER_B_ID). Pemetaan token ke slot tidak dapat diasumsikan." >&2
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
# Tahap SERVER_ASSIGNMENT + PROBE_ASSIGNMENT — dedicated server
# sungguhan mode assignment: server mengambil assignment internal
# saat startup (env OPENCUE_BACKEND_MATCH_ID + GODOT_SERVER_TOKEN +
# OPENCUE_BACKEND_URL), lalu P1/P2 ber-token diterima pada slot yang
# ditentukan tokennya, dan bad ber-token-salah ditolak. Penanda
# log yang ditunggu adalah penanda assignment server, BUKAN hanya
# SERVER_READY (yang boleh tercetak sebelum fetch assignment).
# ---------------------------------------------------------------------------
echo "=== [SERVER_ASSIGNMENT] Menjalankan dedicated server mode assignment dan probe ber-token ==="
ASSIGN_SERVER_OK=0
ASSIGN_PROBE_OK=0
ASSIGN_P1_RC=""
ASSIGN_P2_RC=""
ASSIGN_BAD_RC=""
ASSIGN_P1_PID=""
ASSIGN_P2_PID=""
if [ "$ASSIGN_CODE_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap DETEKSI_ASSIGNMENT belum lulus (BLOCKED sudah tercatat); dedicated server assignment tidak dinaikkan." >&2
elif [ "$IMPORT_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap GODOT_IMPORT belum lulus." >&2
elif [ "$API_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap API_STACK belum lulus." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap SETUP_MATCH belum lulus." >&2
elif [ "$ASSIGN_OK" -ne 1 ]; then
  echo "SERVER_ASSIGNMENT: SKIPPED — tahap BUAT_ASSIGNMENT belum lulus, jadi join_token belum tersedia." >&2
else
  GAME_PORT_ASSIGN="${OPENCUE_PORT:-}"
  if [ -z "$GAME_PORT_ASSIGN" ]; then
    GAME_PORT_ASSIGN="$(cari_port_bebas 17000)" || GAME_PORT_ASSIGN=""
  fi
  ASSIGN_PROBE_SCENE=""
  if [ -f "$ROOT/game/tests/server/probe_client.tscn" ]; then
    ASSIGN_PROBE_SCENE="res://tests/server/probe_client.tscn"
  elif [ -f "$ROOT/tests/server/probe_client.tscn" ]; then
    ASSIGN_PROBE_SCENE="$ROOT/tests/server/probe_client.tscn"
  fi
  if ! port_valid "${GAME_PORT_ASSIGN:-}"; then
    echo "SERVER_ASSIGNMENT: BLOCKED — port game assignment tidak sah/kosong (OPENCUE_PORT pemanggil atau pencarian mulai 17000 gagal)." >&2
    catat_kegagalan 2
  elif [ -z "$ASSIGN_PROBE_SCENE" ]; then
    echo "SERVER_ASSIGNMENT: BLOCKED — scene probe_client.tscn tidak ditemukan di tests/server/ root repo maupun game/tests/server/." >&2
    catat_kegagalan 2
  else
    ASSIGN_SERVER_LOG="$(mktemp /tmp/opencode/proof_assign_server.XXXXXX.log)"
    ASSIGN_SIGNAL_FILE="$(mktemp /tmp/opencode/proof_assign_signal.XXXXXX.flag)"
    ASSIGN_RELEASE_FILE="$(mktemp /tmp/opencode/proof_assign_release.XXXXXX.flag)"
    rm -f "$ASSIGN_SIGNAL_FILE" "$ASSIGN_RELEASE_FILE"
    echo "SERVER_ASSIGNMENT: menjalankan dedicated server dengan env OPENCUE_BACKEND_MATCH_ID=$MATCH_ID GODOT_SERVER_TOKEN=<token generate per run, tidak dicetak> OPENCUE_BACKEND_URL=http://127.0.0.1:$API_PORT OPENCUE_PORT=$GAME_PORT_ASSIGN ..."
    OPENCUE_PORT="$GAME_PORT_ASSIGN" OPENCUE_BACKEND_MATCH_ID="$MATCH_ID" OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" GODOT_SERVER_TOKEN="$GODOT_SERVER_TOKEN" "$GODOT_BIN" --headless --path "$ROOT/game" res://server/server_main.tscn >"$ASSIGN_SERVER_LOG" 2>&1 &
    ASSIGN_SERVER_PID=$!
    echo "SERVER_ASSIGNMENT: menunggu penanda log SERVER_ASSIGNMENT_OK pada log server (maks ~45 detik; SERVER_ASSIGNMENT_FETCH/SERVER_READY saja tidak cukup) ..."
    ASSIGN_MARKER=""
    for _ in $(seq 1 225); do
      if grep -q "SERVER_ASSIGNMENT_OK" "$ASSIGN_SERVER_LOG" 2>/dev/null; then
        ASSIGN_MARKER="ya"
        break
      fi
      if grep -q "SERVER_ASSIGNMENT_GAGAL" "$ASSIGN_SERVER_LOG" 2>/dev/null; then
        break
      fi
      if ! kill -0 "$ASSIGN_SERVER_PID" 2>/dev/null; then
        break
      fi
      sleep 0.2
    done
    if [ -n "$ASSIGN_MARKER" ]; then
      ASSIGN_SERVER_OK=1
      echo "SERVER_ASSIGNMENT: LULUS (penanda SERVER_ASSIGNMENT_OK terdeteksi pada log server, bukti GET assignment internal startup terpakai; server PID=$ASSIGN_SERVER_PID)"
    else
      echo "SERVER_ASSIGNMENT: GAGAL — penanda SERVER_ASSIGNMENT_OK tidak muncul pada log server dalam ~45 detik (SERVER_ASSIGNMENT_FETCH/SERVER_READY saja tidak diakui; SERVER_ASSIGNMENT_GAGAL atau server mati juga berakhir di sini)." >&2
      tampilkan_log_tersembunyi "$ASSIGN_SERVER_LOG" "Log dedicated server assignment"
      catat_kegagalan 1
    fi

    if [ "$ASSIGN_SERVER_OK" -eq 1 ]; then
      echo "=== [PROBE_ASSIGNMENT] Menjalankan probe P1/P2 ber-token dan bad ber-token-salah ==="
      ASSIGN_P1_LOG="$(mktemp /tmp/opencode/proof_assign_p1.XXXXXX.log)"
      ASSIGN_P2_LOG="$(mktemp /tmp/opencode/proof_assign_p2.XXXXXX.log)"
      ASSIGN_BAD_LOG="$(mktemp /tmp/opencode/proof_assign_bad.XXXXXX.log)"
      echo "PROBE_ASSIGNMENT: menjalankan P1 (OPENCUE_ROLE=p1 OPENCUE_JOIN_TOKEN=<token A dari berkas 0600, tidak dicetak>) ..."
      OPENCUE_PORT="$GAME_PORT_ASSIGN" OPENCUE_ROLE=p1 OPENCUE_JOIN_TOKEN="$JOIN_TOKEN_A" OPENCUE_PROBE_SIGNAL_FILE="$ASSIGN_SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$ASSIGN_RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$ASSIGN_PROBE_SCENE" >"$ASSIGN_P1_LOG" 2>&1 &
      ASSIGN_P1_PID=$!
      ASSIGN_P1_SLOT=""
      for _ in $(seq 1 150); do
        if grep -q "PROBE_SLOT_OK" "$ASSIGN_P1_LOG" 2>/dev/null; then
          ASSIGN_P1_SLOT="ya"
          break
        fi
        if ! kill -0 "$ASSIGN_P1_PID" 2>/dev/null; then
          break
        fi
        sleep 0.2
      done
      if [ -z "$ASSIGN_P1_SLOT" ]; then
        echo "PROBE_ASSIGNMENT: GAGAL — probe P1 tidak mendapat slot_nya (slot 1) dengan token A." >&2
        kill "$ASSIGN_P1_PID" 2>/dev/null || true
      else
        echo "PROBE_ASSIGNMENT: P1 mendapat slot (menunggu log lengkapnya); menjalankan P2 (OPENCUE_ROLE=p2 OPENCUE_JOIN_TOKEN=<token B dari berkas 0600, tidak dicetak>) ..."
        OPENCUE_PORT="$GAME_PORT_ASSIGN" OPENCUE_ROLE=p2 OPENCUE_JOIN_TOKEN="$JOIN_TOKEN_B" OPENCUE_PROBE_SIGNAL_FILE="$ASSIGN_SIGNAL_FILE" OPENCUE_PROBE_RELEASE_FILE="$ASSIGN_RELEASE_FILE" timeout 150 "$GODOT_BIN" --headless --path "$ROOT/game" "$ASSIGN_PROBE_SCENE" >"$ASSIGN_P2_LOG" 2>&1 &
        ASSIGN_P2_PID=$!
        ASSIGN_P2_SLOT=""
        for _ in $(seq 1 150); do
          if grep -q "PROBE_SLOT_OK" "$ASSIGN_P2_LOG" 2>/dev/null; then
            ASSIGN_P2_SLOT="ya"
            break
          fi
          if ! kill -0 "$ASSIGN_P2_PID" 2>/dev/null; then
            break
          fi
          sleep 0.2
        done
        if [ -z "$ASSIGN_P2_SLOT" ]; then
          echo "PROBE_ASSIGNMENT: GAGAL — probe P2 tidak mendapat slot_nya (slot 2) dengan token B." >&2
          kill "$ASSIGN_P2_PID" 2>/dev/null || true
        else
          echo "PROBE_ASSIGNMENT: P2 mendapat slot; menjalankan bad foreground dengan OPENCUE_JOIN_TOKEN=salah secara eksplisit (wajib ditolak tanpa slot>0) ..."
          OPENCUE_PORT="$GAME_PORT_ASSIGN" OPENCUE_ROLE=bad OPENCUE_JOIN_TOKEN="salah" timeout 60 "$GODOT_BIN" --headless --path "$ROOT/game" "$ASSIGN_PROBE_SCENE" >"$ASSIGN_BAD_LOG" 2>&1
          ASSIGN_BAD_RC=$?
          echo "PROBE_ASSIGNMENT_BAD_EXIT=$ASSIGN_BAD_RC"
        fi
      fi
      if [ -n "$ASSIGN_P1_PID" ]; then
        wait "$ASSIGN_P1_PID"
        ASSIGN_P1_RC=$?
      fi
      if [ -n "$ASSIGN_P2_PID" ]; then
        wait "$ASSIGN_P2_PID"
        ASSIGN_P2_RC=$?
      fi
      echo "PROBE_ASSIGNMENT_EXIT p1=${ASSIGN_P1_RC:-belum_jalan} p2=${ASSIGN_P2_RC:-belum_jalan} bad=${ASSIGN_BAD_RC:-belum_jalan}"
      tampilkan_log_tersembunyi "$ASSIGN_P1_LOG" "Log probe assignment P1"
      tampilkan_log_tersembunyi "$ASSIGN_P2_LOG" "Log probe assignment P2"
      if [ -n "$ASSIGN_BAD_RC" ]; then
        tampilkan_log_tersembunyi "$ASSIGN_BAD_LOG" "Log probe assignment BAD token-salah"
      fi
      ASSIGN_P1_OK=0
      ASSIGN_P2_OK=0
      ASSIGN_BAD_OK=0
      if [ "$ASSIGN_P1_RC" = "0" ] && grep -q "PROBE_SLOT_OK" "$ASSIGN_P1_LOG" 2>/dev/null && grep -q "PROBE_OK" "$ASSIGN_P1_LOG" 2>/dev/null; then
        ASSIGN_P1_OK=1
      fi
      if [ "$ASSIGN_P2_RC" = "0" ] && grep -q "PROBE_SLOT_OK" "$ASSIGN_P2_LOG" 2>/dev/null && grep -q "PROBE_OK" "$ASSIGN_P2_LOG" 2>/dev/null; then
        ASSIGN_P2_OK=1
      fi
      if [ "$ASSIGN_BAD_RC" = "0" ] && grep -q "PROBE_BAD_OK alasan=token_assignment_ditolak" "$ASSIGN_BAD_LOG" 2>/dev/null; then
        ASSIGN_BAD_OK=1
      fi
      if [ "$ASSIGN_P1_OK" -eq 1 ] && [ "$ASSIGN_P2_OK" -eq 1 ] && [ "$ASSIGN_BAD_OK" -eq 1 ]; then
        ASSIGN_PROBE_OK=1
        echo "PROBE_ASSIGNMENT: LULUS (P1 token A diterima slot benar, P2 token B diterima slot benar, bad token-salah ditolak tanpa slot>0)"
      else
        echo "PROBE_ASSIGNMENT: GAGAL (p1_ok=$ASSIGN_P1_OK p2_ok=$ASSIGN_P2_OK bad_token_salah_ok=$ASSIGN_BAD_OK; exit p1=${ASSIGN_P1_RC:-belum_jalan} p2=${ASSIGN_P2_RC:-belum_jalan} bad=${ASSIGN_BAD_RC:-belum_jalan}; log ditampilkan apa adanya di atas selain penyembunyian rahasia)." >&2
        if [ "$ASSIGN_P1_OK" -ne 1 ] && [ -n "$ASSIGN_P1_RC" ] && [ "$ASSIGN_P1_RC" != "0" ]; then
          catat_kegagalan "$ASSIGN_P1_RC"
        elif [ "$ASSIGN_P2_OK" -ne 1 ] && [ -n "$ASSIGN_P2_RC" ] && [ "$ASSIGN_P2_RC" != "0" ]; then
          catat_kegagalan "$ASSIGN_P2_RC"
        elif [ "$ASSIGN_BAD_OK" -ne 1 ] && [ -n "$ASSIGN_BAD_RC" ] && [ "$ASSIGN_BAD_RC" != "0" ]; then
          catat_kegagalan "$ASSIGN_BAD_RC"
        else
          catat_kegagalan 1
        fi
      fi
    fi

    if [ -n "$ASSIGN_SERVER_PID" ]; then
      echo "SERVER_ASSIGNMENT: mematikan dedicated server milik skrip ini (PID $ASSIGN_SERVER_PID) ..."
      kill "$ASSIGN_SERVER_PID" 2>/dev/null || true
      wait "$ASSIGN_SERVER_PID" 2>/dev/null || true
      ASSIGN_SERVER_PID=""
    fi
    tampilkan_log_tersembunyi "$ASSIGN_SERVER_LOG" "Log dedicated server assignment (akhir)"
  fi
  # Nilai join token tidak lagi diperlukan sesudah probe assignment.
  JOIN_TOKEN_A=""
  JOIN_TOKEN_B=""
  unset JOIN_TOKEN_A JOIN_TOKEN_B
fi

# ---------------------------------------------------------------------------
# Tahap VERIFY_ASSIGNMENT — dua bukti penutup rantai assignment:
# (a) penanda assignment internal pada log dedicated server, dan
# (b) match assignment TIDAK selesai oleh loopback assignment ini
# (break probe bukan game over): status bukan finished dan
# result_source bukan dedicated_server pada bacaan backend memakai
# token A. Tahap ini sengaja SEBELUM PROBE_REPORTER lama, yang
# kemudian menyelesaikan match yang sama untuk VERIFY_BACKEND.
# ---------------------------------------------------------------------------
echo "=== [VERIFY_ASSIGNMENT] Memverifikasi bukti assignment internal dan match belum selesai oleh loopback ==="
VERIFY_ASSIGN_OK=0
if [ "$ASSIGN_CODE_OK" -ne 1 ]; then
  echo "VERIFY_ASSIGNMENT: SKIPPED — tahap DETEKSI_ASSIGNMENT belum lulus (BLOCKED sudah tercatat)." >&2
elif [ "$ASSIGN_SERVER_OK" -ne 1 ] || [ "$ASSIGN_PROBE_OK" -ne 1 ]; then
  echo "VERIFY_ASSIGNMENT: SKIPPED — tahap SERVER_ASSIGNMENT/PROBE_ASSIGNMENT belum lulus (server_ok=$ASSIGN_SERVER_OK probe_ok=$ASSIGN_PROBE_OK), jadi tidak ada bukti assignment yang dapat diverifikasi." >&2
else
  VERIFY_ASSIGN_LOG_OK=0
  if grep -q "SERVER_ASSIGNMENT_OK" "$ASSIGN_SERVER_LOG" 2>/dev/null; then
    VERIFY_ASSIGN_LOG_OK=1
    echo "VERIFY_ASSIGNMENT: bukti log server ditemukan (penanda assignment internal)."
  else
    echo "VERIFY_ASSIGNMENT: GAGAL — penanda assignment internal tidak ditemukan pada log server sesudah probe; klaim GET assignment internal terpakai tidak diakui tanpa bukti log itu." >&2
  fi
  VERIFY_ASSIGN_BACKEND_OK=0
  if [ ! -s "$TOKENS_FILE" ]; then
    echo "VERIFY_ASSIGNMENT: GAGAL — berkas token sementara $TOKENS_FILE tidak ada/kosong; token A untuk verifikasi tidak tersedia." >&2
  else
    TOKEN_A_ASSIGN="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); v=d.get("player_a_token", ""); print(v if isinstance(v, str) else "")' "$TOKENS_FILE" 2>/dev/null)" || TOKEN_A_ASSIGN=""
    if [ -z "$TOKEN_A_ASSIGN" ]; then
      echo "VERIFY_ASSIGNMENT: GAGAL — player_a_token tidak terbaca dari berkas token sementara." >&2
    else
      ASSIGN_VERIFY_FILE="$(mktemp /tmp/opencode/proof_assign_verify.XXXXXX.json)"
      KODE_VERIFY_ASSIGN="$(curl -s -o "$ASSIGN_VERIFY_FILE" -w '%{http_code}' --max-time 10 -H "Authorization: Bearer $TOKEN_A_ASSIGN" "http://127.0.0.1:$API_PORT/api/v1/players/$PLAYER_A_ID/matches" 2>/dev/null)" || KODE_VERIFY_ASSIGN=""
      unset TOKEN_A_ASSIGN
      if [ "$KODE_VERIFY_ASSIGN" != "200" ]; then
        echo "VERIFY_ASSIGNMENT: GAGAL — GET daftar match pemain A membalas HTTP '${KODE_VERIFY_ASSIGN:-tidak ada balasan}', bukan 200." >&2
      else
        VERIFY_ASSIGN_PARSED="$(python3 - "$ASSIGN_VERIFY_FILE" "$MATCH_ID" <<'PYEOF_INNER'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as berkas:
        data = json.load(berkas)
except Exception:
    data = {}
matches = data.get("matches", []) if isinstance(data, dict) else []
target = sys.argv[2]
lines = ["found=0"]
for match in matches:
    if isinstance(match, dict) and str(match.get("id")) == target:
        lines = ["found=1"]
        for key in ("status", "winner_id", "result_source"):
            value = match.get(key)
            lines.append(key + "=" + ("" if value is None else str(value)))
        break
print("\n".join(lines))
PYEOF_INNER
)"
        VA_FOUND=""
        VA_STATUS=""
        VA_WINNER=""
        VA_SOURCE=""
        while IFS='=' read -r kunci nilai; do
          case "$kunci" in
            found) VA_FOUND="$nilai" ;;
            status) VA_STATUS="$nilai" ;;
            winner_id) VA_WINNER="$nilai" ;;
            result_source) VA_SOURCE="$nilai" ;;
          esac
        done <<< "$VERIFY_ASSIGN_PARSED"
        if [ "$VA_FOUND" != "1" ]; then
          echo "VERIFY_ASSIGNMENT: GAGAL — match_id $MATCH_ID tidak ditemukan pada daftar match pemain A." >&2
        else
          echo "VERIFY_ASSIGNMENT: match terbaca dari backend: status=$VA_STATUS winner_id=$VA_WINNER result_source=$VA_SOURCE"
          if [ "$VA_STATUS" = "finished" ]; then
            echo "VERIFY_ASSIGNMENT: GAGAL — match sudah finished oleh loopback assignment, padahal break probe bukan game over; match assignment tidak boleh selesai otomatis pada tahap ini." >&2
          elif [ "$VA_SOURCE" = "dedicated_server" ]; then
            echo "VERIFY_ASSIGNMENT: GAGAL — result_source sudah dedicated_server oleh loopback assignment; match assignment seharusnya belum selesai pada tahap ini." >&2
          else
            VERIFY_ASSIGN_BACKEND_OK=1
            echo "VERIFY_ASSIGNMENT: bukti backend ditemukan (match belum selesai oleh loopback assignment)."
          fi
        fi
      fi
    fi
  fi
  if [ "$VERIFY_ASSIGN_LOG_OK" -eq 1 ] && [ "$VERIFY_ASSIGN_BACKEND_OK" -eq 1 ]; then
    VERIFY_ASSIGN_OK=1
    echo "VERIFY_ASSIGNMENT: LULUS (assignment internal terbukti dari log server; match assignment belum selesai oleh loopback — break bukan game over)"
  else
    catat_kegagalan 1
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 5: PROBE_REPORTER — probe GDScript dedicated server melaporkan
# hasil resmi ke backend lewat endpoint internal bertoken, lalu
# melakukan atestasi (verifikasi lokal replay-nya sendiri + POST
# verify) sesuai gerbang dua fase sprint ini.
# ---------------------------------------------------------------------------
echo "=== [PROBE_REPORTER] Menjalankan probe reporter dedicated server ==="
PROBE_OK=0
if [ "$IMPORT_OK" -ne 1 ]; then
  echo "PROBE_REPORTER: SKIPPED — tahap GODOT_IMPORT belum lulus (biner/import Godot tidak tersedia)." >&2
elif [ "$API_OK" -ne 1 ]; then
  echo "PROBE_REPORTER: SKIPPED — tahap API_STACK belum lulus." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "PROBE_REPORTER: SKIPPED — tahap SETUP_MATCH belum lulus, jadi env match/winner belum tersedia." >&2
elif [ "$NEGATIF_OK" -ne 1 ]; then
  echo "PROBE_REPORTER: SKIPPED — tahap INTERNAL_NEGATIF belum lulus (harap 401 tanpa token), jadi probe tidak diteruskan (gerbang keamanan)." >&2
else
  PROBE_SCENE=""
  if [ -f "$ROOT/tests/server/probe_reporter.tscn" ]; then
    PROBE_SCENE="$ROOT/tests/server/probe_reporter.tscn"
  elif [ -f "$ROOT/game/tests/server/probe_reporter.tscn" ]; then
    PROBE_SCENE="res://tests/server/probe_reporter.tscn"
  fi
  if [ -z "$PROBE_SCENE" ]; then
    echo "PROBE_REPORTER: BLOCKED — scene probe_reporter.tscn belum ditemukan (dicari di tests/server/ root repo dan game/tests/server/). Probe tidak dijalankan; ini bukan kegagalan probe." >&2
    if [ -f "$ROOT/tests/server/probe_reporter.gd" ]; then
      echo "PROBE_REPORTER: BLOCKED — berkas probe_reporter.gd ada di tests/server/, tetapi scene .tscn-nya belum ada sehingga probe belum dapat dijalankan." >&2
    fi
    catat_kegagalan 2
  else
    PROBE_LOG="$(mktemp /tmp/opencode/proof_probe.XXXXXX.log)"
    echo "PROBE_REPORTER: menjalankan env OPENCUE_BACKEND_URL=http://127.0.0.1:$API_PORT GODOT_SERVER_TOKEN=<token generate per run, tidak dicetak> OPENCUE_BACKEND_MATCH_ID=$MATCH_ID OPENCUE_WINNER_ID=$PLAYER_A_ID timeout 120 godot --headless --path game $PROBE_SCENE ..."
    OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" GODOT_SERVER_TOKEN="$GODOT_SERVER_TOKEN" OPENCUE_BACKEND_MATCH_ID="$MATCH_ID" OPENCUE_WINNER_ID="$PLAYER_A_ID" timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE" >"$PROBE_LOG" 2>&1
    PROBE_RC=$?
    echo "--- Log probe reporter (apa adanya) ---"
    cat "$PROBE_LOG"
    echo "PROBE_REPORTER_EXIT=$PROBE_RC"
    if [ "$PROBE_RC" -ne 0 ]; then
      echo "PROBE_REPORTER: GAGAL exit=$PROBE_RC (output probe ditampilkan apa adanya di atas)" >&2
      catat_kegagalan "$PROBE_RC"
    elif ! grep -q "PROBE_REPORTER_OK" "$PROBE_LOG" 2>/dev/null; then
      echo "PROBE_REPORTER: GAGAL — probe keluar 0 tetapi baris PROBE_REPORTER_OK tidak ditemukan pada log; keberhasilan probe tidak diakui tanpa penanda itu." >&2
      catat_kegagalan 1
    else
      PROBE_OK=1
      echo "PROBE_REPORTER: LULUS (probe keluar dengan exit 0 dan mencetak PROBE_REPORTER_OK)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 6: VERIFY_BACKEND — baca ulang match dari backend memakai token
# A (dari berkas sementara; tidak dicetak), lalu cocokkan status
# finished, verification_status verified (gerbang dua fase sprint
# ini), sumber hasil, pemenang, dan replay_hash terhadap log probe.
# ---------------------------------------------------------------------------
echo "=== [VERIFY_BACKEND] Memverifikasi hasil tersimpan di backend ==="
VERIFY_OK=0
if [ "$PROBE_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND: SKIPPED — tahap PROBE_REPORTER belum lulus, jadi tidak ada hasil server yang dapat diverifikasi." >&2
else
  # Ekstraksi hash dari log probe: utamakan baris PROBE_REPORTER_OK.
  HASH_MODE="tidak_terbaca"
  EXPECTED_HASH=""
  HASH_PREFIX=""
  OK_LINE="$(grep "PROBE_REPORTER_OK" "$PROBE_LOG" 2>/dev/null | tail -n 1)" || OK_LINE=""
  CANDIDATE_HASH="$(printf '%s\n' "$OK_LINE" | grep -Eo '[0-9a-fA-F]{64}' 2>/dev/null | head -n 1)" || CANDIDATE_HASH=""
  if [ -n "$CANDIDATE_HASH" ]; then
    HASH_MODE="penuh64"
    EXPECTED_HASH="$CANDIDATE_HASH"
  else
    CANDIDATE_HASH="$(grep -i -E 'replay|hash' "$PROBE_LOG" 2>/dev/null | grep -Eo '[0-9a-fA-F]{64}' 2>/dev/null | head -n 1)" || CANDIDATE_HASH=""
    if [ -n "$CANDIDATE_HASH" ]; then
      HASH_MODE="penuh64"
      EXPECTED_HASH="$CANDIDATE_HASH"
    else
      HASH_PREFIX="$(printf '%s\n' "$OK_LINE" | sed -nE 's/.*(hash_prefix|replay_hash_prefix|prefix)=([0-9a-fA-F]{8,63}).*/\2/p' 2>/dev/null | head -n 1)" || HASH_PREFIX=""
      if [ -z "$HASH_PREFIX" ]; then
        HASH_PREFIX="$(grep -Eo '(hash_prefix|replay_hash_prefix|prefix)=[0-9a-fA-F]{8,63}' "$PROBE_LOG" 2>/dev/null | tail -n 1 | sed 's/.*=//')" || HASH_PREFIX=""
      fi
      if [ -z "$HASH_PREFIX" ]; then
        HASH_PREFIX="$(grep -Eo 'replay_hash=[0-9a-fA-F]{8,63}' "$PROBE_LOG" 2>/dev/null | tail -n 1 | sed 's/.*=//')" || HASH_PREFIX=""
      fi
      if [ -n "$HASH_PREFIX" ]; then
        HASH_MODE="prefiks"
      fi
    fi
  fi

  if [ ! -s "$TOKENS_FILE" ]; then
    echo "VERIFY_BACKEND: GAGAL — berkas token sementara $TOKENS_FILE tidak ada/kosong; token A untuk verifikasi tidak tersedia." >&2
    catat_kegagalan 1
  else
    TOKEN_A="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); v=d.get("player_a_token", ""); print(v if isinstance(v, str) else "")' "$TOKENS_FILE" 2>/dev/null)" || TOKEN_A=""
    if [ -z "$TOKEN_A" ]; then
      echo "VERIFY_BACKEND: GAGAL — player_a_token tidak terbaca dari berkas token sementara." >&2
      catat_kegagalan 1
    else
      VERIFY_FILE="$(mktemp /tmp/opencode/proof_verify.XXXXXX.json)"
      echo "VERIFY_BACKEND: mengambil GET http://127.0.0.1:$API_PORT/api/v1/players/$PLAYER_A_ID/matches memakai token A dari berkas sementara (token tidak dicetak; mode hash probe: $HASH_MODE) ..."
      KODE_VERIFY="$(curl -s -o "$VERIFY_FILE" -w '%{http_code}' --max-time 10 -H "Authorization: Bearer $TOKEN_A" "http://127.0.0.1:$API_PORT/api/v1/players/$PLAYER_A_ID/matches" 2>/dev/null)" || KODE_VERIFY=""
      unset TOKEN_A
      if [ "$KODE_VERIFY" != "200" ]; then
        echo "VERIFY_BACKEND: GAGAL — GET daftar match pemain A membalas HTTP '${KODE_VERIFY:-tidak ada balasan}', bukan 200. Isi balasan (head):" >&2
        head -c 500 "$VERIFY_FILE" >&2 2>/dev/null || true
        echo "" >&2
        catat_kegagalan 1
      else
        VERIFY_PARSED="$(python3 - "$VERIFY_FILE" "$MATCH_ID" <<'PYEOF_INNER'
import json
import sys

found = "found=0"
try:
    with open(sys.argv[1], encoding="utf-8") as berkas:
        data = json.load(berkas)
except Exception:
    data = {}
matches = data.get("matches", []) if isinstance(data, dict) else []
target = sys.argv[2]
lines = []
for match in matches:
    if isinstance(match, dict) and str(match.get("id")) == target:
        lines.append("found=1")
        for key in ("status", "winner_id", "result_source", "replay_hash", "verification_status"):
            value = match.get(key)
            lines.append(key + "=" + ("" if value is None else str(value)))
        break
print("\n".join(lines) if lines else found)
PYEOF_INNER
)"
        V_FOUND=""
        V_STATUS=""
        V_WINNER=""
        V_SOURCE=""
        V_REPLAY_HASH=""
        V_VERIFICATION=""
        while IFS='=' read -r kunci nilai; do
          case "$kunci" in
            found) V_FOUND="$nilai" ;;
            status) V_STATUS="$nilai" ;;
            winner_id) V_WINNER="$nilai" ;;
            result_source) V_SOURCE="$nilai" ;;
            replay_hash) V_REPLAY_HASH="$nilai" ;;
            verification_status) V_VERIFICATION="$nilai" ;;
          esac
        done <<< "$VERIFY_PARSED"

        VERIFY_GAGAL=0
        if [ "$V_FOUND" != "1" ]; then
          echo "VERIFY_BACKEND: GAGAL — match_id $MATCH_ID tidak ditemukan pada daftar match pemain A." >&2
          VERIFY_GAGAL=1
        else
          echo "VERIFY_BACKEND: match tersimpan terbaca: status=$V_STATUS verification_status=$V_VERIFICATION winner_id=$V_WINNER result_source=$V_SOURCE replay_hash=$V_REPLAY_HASH"
          if [ "$V_STATUS" != "finished" ]; then
            echo "VERIFY_BACKEND: GAGAL — status match '$V_STATUS' bukan 'finished'." >&2
            VERIFY_GAGAL=1
          fi
          if [ "$V_VERIFICATION" != "verified" ]; then
            echo "VERIFY_BACKEND: GAGAL — verification_status match '$V_VERIFICATION' bukan 'verified'; gerbang verifikasi dua fase belum lolos (atestasi POST verify probe belum terjadi/berhasil, mis. match masih pending_verification)." >&2
            VERIFY_GAGAL=1
          fi
          if [ "$V_WINNER" != "$PLAYER_A_ID" ]; then
            echo "VERIFY_BACKEND: GAGAL — winner_id tersimpan '$V_WINNER' bukan player_a ($PLAYER_A_ID) seperti OPENCUE_WINNER_ID probe." >&2
            VERIFY_GAGAL=1
          fi
          if [ "$V_SOURCE" != "dedicated_server" ]; then
            echo "VERIFY_BACKEND: GAGAL — result_source tersimpan '$V_SOURCE' bukan 'dedicated_server'." >&2
            VERIFY_GAGAL=1
          fi
          if [ -z "$V_REPLAY_HASH" ]; then
            echo "VERIFY_BACKEND: GAGAL — replay_hash tersimpan kosong/null." >&2
            VERIFY_GAGAL=1
          fi
          case "$HASH_MODE" in
            penuh64)
              HASH_TERSIMPAN="$(printf '%s' "$V_REPLAY_HASH" | tr 'A-Z' 'a-z')"
              HASH_TER_HARAP="$(printf '%s' "$EXPECTED_HASH" | tr 'A-Z' 'a-z')"
              if [ "$HASH_TERSIMPAN" != "$HASH_TER_HARAP" ]; then
                echo "VERIFY_BACKEND: GAGAL — replay_hash tersimpan tidak sama persis dengan hash penuh 64-hex pada log probe." >&2
                VERIFY_GAGAL=1
              fi
              ;;
            prefiks)
              case "$V_REPLAY_HASH" in
                *[!0-9a-fA-F]*)
                  echo "VERIFY_BACKEND: GAGAL — replay_hash tersimpan bukan 64-hex (mode probe hanya prefiks; format 64-hex tetap wajib)." >&2
                  VERIFY_GAGAL=1
                  ;;
              esac
              if [ "${#V_REPLAY_HASH}" -ne 64 ]; then
                echo "VERIFY_BACKEND: GAGAL — replay_hash tersimpan bukan 64-hex (mode probe hanya prefiks; panjang terbaca ${#V_REPLAY_HASH})." >&2
                VERIFY_GAGAL=1
              fi
              ;;
            *)
              echo "VERIFY_BACKEND: GAGAL — hash penuh maupun prefiks hash tidak terbaca dari baris PROBE_REPORTER_OK/log probe; kesamaan replay_hash tidak dapat diverifikasi." >&2
              VERIFY_GAGAL=1
              ;;
          esac
        fi

        if [ "$VERIFY_GAGAL" -eq 0 ]; then
          VERIFY_OK=1
          if [ "$HASH_MODE" = "prefiks" ]; then
            echo "VERIFY_BACKEND: LULUS TERBATAS — status=finished verification_status=verified result_source=dedicated_server dan replay_hash tersimpan berformat 64-hex; karena probe hanya mencetak prefiks hash ($HASH_PREFIX...), kesamaan penuh dengan hash probe BELUM terverifikasi (batas ini disengaja dinyatakan)."
          else
            echo "VERIFY_BACKEND: LULUS (status=finished verification_status=verified result_source=dedicated_server; replay_hash tersimpan sama persis dengan hash penuh 64-hex pada baris PROBE_REPORTER_OK)"
          fi
        else
          catat_kegagalan 1
        fi
      fi
    fi
  fi
fi

echo "KETERBATASAN UJI INI (disengaja, dinyatakan eksplisit):"
echo "- Rantai assignment pada harness ini berhenti pada verifikasi slot/kebenaran token dan match belum selesai (break bukan game over). Tahap reporter-to-backend pada game over sungguhan dari sesi dedicated server assignment TETAP di luar harness assignment ini; penyelesaian match yang sama sesudahnya oleh PROBE_REPORTER adalah rantai lama (probe reporter), bukan bukti game-over sesi assignment."
echo "- match_id lewat env OPENCUE_BACKEND_MATCH_ID adalah binding prototype uji ini, bukan bukti pengikatan sesi dedicated server produksi ke match backend."
echo "- probe reporter memproduksi hash dari rekaman sesi lokalnya sendiri (mensimulasikan produksi hash dedicated server); rantai server_main -> backend pada game_over sungguhan BELUM dicakup uji ini."
echo "- backend menyimpan replay_hash apa adanya dan tidak memverifikasi isi replay (lihat handler matches); uji ini membuktikan rantai tersimpan, bukan kebenaran isi replay."
echo "- Atestasi probe pada sprint ini adalah self-attestation oleh proses producer yang sama: probe yang melaporkan hasil juga memverifikasi replay lokalnya sendiri lalu mengatestasikan verdict ke backend. VERIFY_BACKEND membuktikan backend hanya menyelesaikan match sesudah atestasi itu (finished + verification_status verified), bukan verifikasi independen oleh proses/pihak ketiga yang terpisah."
echo "- Tahap INTERNAL_NEGATIF tetap dipertahankan apa adanya: POST internal hasil tanpa token wajib tetap ditolak 401 karena GODOT_SERVER_TOKEN memang ter-set pada stack proof ini."

echo "=== Uji pembuktian rantai server selesai (exit akhir = kegagalan pertama: $FINAL_EXIT) ==="
exit "$FINAL_EXIT"
