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
#        dan TIDAK PERNAH dicetak. AUTH_SECRET memakai contoh lokal
#        compose yang ada; DATABASE_URL bawaan compose (host internal
#        postgres:5432). Port host api: API_PORT pemanggil dihormati;
#        bila tidak diset, port bebas pertama mulai 18081. Port host
#        postgres/redis default compose dipakai bila bebas, selain itu
#        dicari bebas (konektivitas internal compose tidak berubah).
#        Lalu tunggu GET /healthz membalas 200, maks 90 detik.
#   3. SETUP_MATCH     : tools/proof_setup.py setup (urllib stdlib):
#        register dua pemain unik (suffix secrets.token_hex(4)), keduanya
#        POST /api/v1/matchmaking/queue ranked sampai matched; stdout
#        hanya JSON {match_id, player_a_id, player_b_id}; token disimpan
#        setup ke /tmp/opencode/proof_tokens.json (0600, tak dicetak).
#   4. INTERNAL_NEGATIF: POST /internal/matches/<match_id nyata>/result
#        TANPA header token apa pun (tanpa X-Server-Token/Authorization).
#        Karena GODOT_SERVER_TOKEN memang ter-set pada api, tahap ini
#        LULUS hanya bila HTTP 401 (bukan 503). 200 GAGAL. Tahap gagal
#        membatalkan probe (gerbang keamanan didahulukan, pola harness
#        backend INTERNAL_AUTH).
#   5. PROBE_REPORTER  : timeout 120 godot --headless --path game
#        <tests/server/probe_reporter.tscn absolut> dengan env
#        OPENCUE_BACKEND_URL, GODOT_SERVER_TOKEN (sama dengan langkah 2),
#        OPENCUE_BACKEND_MATCH_ID, OPENCUE_WINNER_ID=player_a.
#        Wajib exit 0 dan memuat baris PROBE_REPORTER_OK.
#   6. VERIFY_BACKEND  : curl GET /api/v1/players/<A>/matches memakai
#        token A dari berkas sementara (tidak dicetak). Match terkait
#        wajib result_source="dedicated_server". replay_hash: bila log
#        probe memuat hash penuh 64-hex, wajib sama persis; bila probe
#        hanya mencetak prefiks, verifikasi TERBATAS pada format 64-hex
#        + result_source dan batas itu dinyatakan eksplisit di output.
#   7. CLEANUP         : trap EXIT selalu menghapus berkas token/log
#        sementara dan menurunkan stack proyek yang sama
#        (docker compose down -v) hanya bila stack dimulai skrip ini.
#
# Kriteria akhir: semua tahap lulus -> exit 0. Exit akhir adalah
# kegagalan pertama (prasyarat/BLOCKED bernilai 2; kegagalan perintah
# diteruskan apa adanya; kegagalan verifikasi bernilai 1).
# Semua pesan skrip berbahasa Indonesia. Token/rehasia tidak dicetak.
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

catat_kegagalan() {
  # Kegagalan pertama yang tercatat menjadi exit akhir; berikutnya tidak
  # menimpanya (pola harness backend).
  if [ "$FINAL_EXIT" -eq 0 ]; then
    FINAL_EXIT="$1"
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
  # Berkas token/log sementara selalu dihapus, termasuk bila stack gagal.
  rm -f "$TOKENS_FILE"
  for berkas_sementara in "$IMPORT_LOG" "$PROBE_LOG" "$VERIFY_FILE"; do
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
# Tahap 5: PROBE_REPORTER — probe GDScript dedicated server melaporkan
# hasil resmi ke backend lewat endpoint internal bertoken.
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
# A (dari berkas sementara; tidak dicetak), lalu cocokkan sumber hasil,
# pemenang, dan replay_hash terhadap log probe.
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
        for key in ("status", "winner_id", "result_source", "replay_hash"):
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
        while IFS='=' read -r kunci nilai; do
          case "$kunci" in
            found) V_FOUND="$nilai" ;;
            status) V_STATUS="$nilai" ;;
            winner_id) V_WINNER="$nilai" ;;
            result_source) V_SOURCE="$nilai" ;;
            replay_hash) V_REPLAY_HASH="$nilai" ;;
          esac
        done <<< "$VERIFY_PARSED"

        VERIFY_GAGAL=0
        if [ "$V_FOUND" != "1" ]; then
          echo "VERIFY_BACKEND: GAGAL — match_id $MATCH_ID tidak ditemukan pada daftar match pemain A." >&2
          VERIFY_GAGAL=1
        else
          echo "VERIFY_BACKEND: match tersimpan terbaca: status=$V_STATUS winner_id=$V_WINNER result_source=$V_SOURCE replay_hash=$V_REPLAY_HASH"
          if [ "$V_STATUS" != "finished" ]; then
            echo "VERIFY_BACKEND: GAGAL — status match '$V_STATUS' bukan 'finished'." >&2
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
            echo "VERIFY_BACKEND: LULUS TERBATAS — result_source=dedicated_server dan replay_hash tersimpan berformat 64-hex; karena probe hanya mencetak prefiks hash ($HASH_PREFIX...), kesamaan penuh dengan hash probe BELUM terverifikasi (batas ini disengaja dinyatakan)."
          else
            echo "VERIFY_BACKEND: LULUS (result_source=dedicated_server; replay_hash tersimpan sama persis dengan hash penuh 64-hex pada baris PROBE_REPORTER_OK)"
          fi
        else
          catat_kegagalan 1
        fi
      fi
    fi
  fi
fi

echo "KETERBATASAN UJI INI (disengaja, dinyatakan eksplisit):"
echo "- match_id lewat env OPENCUE_BACKEND_MATCH_ID adalah binding prototype uji ini, bukan bukti pengikatan sesi dedicated server produksi ke match backend."
echo "- probe reporter memproduksi hash dari rekaman sesi lokalnya sendiri (mensimulasikan produksi hash dedicated server); rantai server_main -> backend pada game_over sungguhan BELUM dicakup uji ini."
echo "- backend menyimpan replay_hash apa adanya dan tidak memverifikasi isi replay (lihat handler matches); uji ini membuktikan rantai tersimpan, bukan kebenaran isi replay."

echo "=== Uji pembuktian rantai server selesai (exit akhir = kegagalan pertama: $FINAL_EXIT) ==="
exit "$FINAL_EXIT"
