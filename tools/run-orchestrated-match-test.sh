#!/usr/bin/env bash
# Uji bukti ujung-ke-ujung satu pertandingan OpenCue secara nyata,
# per tahap:
#   1. GODOT_IMPORT    : pola pencarian biner Godot sama seperti harness
#        lama (tools/run-instance-proof-test.sh), lalu import headless
#        proyek game/ (wajib sebelum probe GDScript apa pun).
#   2. API_STACK       : dari backend/, dengan
#        COMPOSE_PROJECT_NAME=opencue_orch jalankan
#        docker compose up -d --build postgres redis api.
#        GODOT_SERVER_TOKEN digenerate acak per run oleh skrip ini
#        (python3 secrets.token_hex(32); cadangan openssl rand -hex 32)
#        dan TIDAK PERNAH dicetak. Port host api: API_PORT pemanggil
#        dihormati; bila tidak diset, port bebas pertama mulai 18082.
#        AUTH_SECRET: runner dengan sengaja TIDAK menyetelnya, sehingga
#        compose memakai bawaan docker-compose.yml. Lalu tunggu
#        GET /healthz membalas 200, maks 90 detik.
#   3. SETUP_MATCH     : tools/proof_setup.py setup (register dua pemain
#        unik, keduanya POST /api/v1/matchmaking/queue ranked sampai
#        matched; stdout hanya JSON {match_id, player_a_id,
#        player_b_id}). Token auth A/B hanya hidup di berkas token
#        sementara 0600 unik per run dan env proses anak; tidak dicetak.
#      BUAT_ASSIGNMENT: tools/proof_setup.py assignment sebagai A
#        (subcommand yang sudah ada). Record assignment wajib ADA agar
#        server dapat me-fetch-nya; join_token A/B tidak dipakai proses
#        anak mana pun di mode selfplay, jadi stdout subcommand yang
#        memuat join_token_a hanya ditangkap variabel runner, diurai
#        ids-nya (match_id/player1_id/player2_id wajib sama dengan
#        setup: player1=A, player2=B), lalu dibuang tanpa pernah
#        di-echo. Nilai join_token tidak dibaca runner sama sekali.
#   4.+5. ORCHESTRATE_SERVER: deteksi statis dulu pada kode yang sudah
#        mendarat di game/server/server_main.gd (grep dibaca apa
#        adanya, bukan diasumsikan): env OPENCUE_SELFPLAY,
#        OPENCUE_EXIT_AFTER_REPORT, OPENCUE_MATCH_DEADLINE_SEC,
#        OPENCUE_REPLAY_DIR, dan penanda SERVER_REPORT_DONE. Bila
#        OPENCUE_SELFPLAY (atau env/penanda lain yang dibutuhkan
#        kontrak tahap ini) belum dibaca server pada checkpoint ini,
#        tahap ini dinyatakan BLOCKED dengan bukti grep dan server
#        SENGAJA tidak diluncurkan — meluncurkan server tanpa
#        selfplay hanya akan menggantung sampai deadline 900 detik
#        tanpa memainkan pertandingan apa pun. Bila lengkap, launch
#        dedicated server per-instance sungguhan (scene
#        server/server_main.tscn) dengan env:
#          OPENCUE_PORT=<bebas mulai 17003; OPENCUE_PORT pemanggil
#            dihormati hanya bila sah dan bebas — bila terpakai,
#            BLOCKED dan server kedua tidak pernah dimulai>,
#          OPENCUE_BACKEND_MATCH_ID=<match_id setup>,
#          OPENCUE_BACKEND_URL=http://127.0.0.1:<port-api>,
#          GODOT_SERVER_TOKEN=<sama dengan stack, tidak dicetak>,
#          OPENCUE_REPLAY_DIR=/tmp/opencode/orch-replays-<run unik>
#            (dibersihkan tepat sebelum launch; TIDAK dihapus di
#            cleanup agar dapat diperiksa sesudah run),
#          OPENCUE_EXIT_AFTER_REPORT=1,
#          OPENCUE_VERIFY_AFTER_REPORT=1,
#          OPENCUE_INSTANCE_ID=orchestrator-1 HANYA bila kode
#            server_main aktual membacanya (deteksi grep pada tahap
#            ORCHESTRATE_SERVER; bila env itu belum ada di kode,
#            env tidak disuntikkan, identitas instance tidak
#            diklaim, dan untuk OPENCUE_VERIFY_AFTER_REPORT tahap
#            terkait dinyatakan BLOCKED — tidak pernah diasumsikan),
#          OPENCUE_MATCH_DEADLINE_SEC=900,
#          OPENCUE_SELFPLAY=1.
#        Log server ditulis ke berkas temp runner. Tunggu selesai
#        memakai poll Python maks 900 detik (poller membaca
#        /proc/<pid>/stat agar zombie tidak terbaca hidup). Lulus
#        hanya bila proses keluar 0 alami (jalur exit-after-report,
#        sesudah atestasi bila OPENCUE_VERIFY_AFTER_REPORT aktif)
#        DAN log memuat penanda selesai (SERVER_REPORT_DONE pada
#        jalur lama, atau SERVER_ATTESTATION_OK pada jalur
#        verify-after-report); timeout poll (124), exit kode lain,
#        atau exit 0 tanpa penanda selesai = GAGAL dengan tail log.
#   6. FIND_REPLAY     : berkas *.json terbaru (mtime) di
#        OPENCUE_REPLAY_DIR. Pola nama aktual dari kode server saat
#        ini (fungsi _persist_replay_server): base_name =
#        "match_<id backend atau 'loopback'>_<shot_index>_<pid>"
#        lalu ".json" (dan ".sig" sibling). Nama terpilih diperiksa
#        terhadap pola match_<match_id>_<shot>_<pid>.json itu dan
#        hasilnya dilaporkan; bila pola pada run nyata berbeda,
#        penyimpangan itu dinyatakan eksplisit di tahap ini dan
#        berkas terbaru tetap diteruskan — penentu akhirnya tetap
#        hash backend + verifier CLI di tahap berikutnya.
#      BACA_HASIL_BACKEND: winner dibaca LEBIH DULU dari backend
#        sebelum verifier dijalankan — tools/proof_setup.py
#        match-result membaca GET /api/v1/players/{A}/matches dengan
#        token A dari berkas token sementara (token tidak lewat
#        argumen CLI/env runner dan tidak dicetak; stdout subcommand
#        yang memuat replay_hash penuh hanya ditangkap, diurai, lalu
#        dibuang). Syarat: entri match itu finished DAN
#        verification_status verified (gerbang dua fase: status
#        pending_verification sesudah laporan fase satu tidak
#        pernah diakui lulus di sini), result_source
#        dedicated_server, winner_id numerik > 0 milik A atau B, dan
#        replay_hash hex 64 karakter. Hanya prefiks hash yang dicetak.
#      VERIFY_CLI     : godot --headless --path game --script
#        tests/server/run_verifier_cli.gd dengan env
#        REPLAY_FILE=<berkas>, VERIFY_KEY=<token server, tidak
#        dicetak>, VERIFY_MATCH_ID=<match_id>,
#        VERIFY_WINNER_ID=<winner backend dari tahap di atas>,
#        SIG_FILE=<.sig sibling bila berkasnya ada> (bila .sig tidak
#        ada, env SIG_FILE dicabut sama sekali). VERIFY_ALLOW_IN_PROGRESS
#        dengan sengaja dicabut: pertandingan orkestrasi harus game
#        over dari recorder, bukan rekaman in-progress. Verifier wajib
#        exit 0 DAN mencetak VERIFY_OK; prefiks hash pada VERIFY_OK
#        wajib sama dengan prefiks replay_hash tersimpan backend, dan
#        slot winner pada VERIFY_OK wajib sesuai pemetaan backend
#        (A=slot 1, B=slot 2). Bila .sig ada tetapi kosong/tidak ada,
#        batas dinyatakan eksplisit (replay-ok internal saja, bukan
#        kecocokan tanda tangan).
#      VERIFY_BACKEND : bacaan AKHIR backend sesudah VERIFY_CLI
#        (proof_setup.py match-result sekali lagi): GET match pemain
#        A wajib status finished + verification_status verified
#        (bukan pending_verification), result_source
#        dedicated_server, winner_id sama dengan tahap
#        BACA_HASIL_BACKEND, replay_hash sama dengan hash tersimpan
#        tahap itu DAN prefiksnya sama dengan hash berkas replay
#        persisten server yang diverifikasi VERIFY_CLI pada tahap
#        sebelumnya; serta server terbukti sudah keluar 0 alami
#        lewat jalur exit-after-report pada ORCHESTRATE_SERVER
#        (bukan dibunuh harness — kill hanya pada timeout poll).
#   7. CLEANUP         : trap EXIT selalu membunuh hanya PID server
#        milik skrip ini bila masih hidup, menjalankan compose down
#        -v proyek opencue_orch hanya bila stack dimulai skrip ini,
#        dan menghapus berkas token/log sementara. Direktori replay
#        per-run ditinggalkan apa adanya; path-nya dicetak di awal
#        run, di tahap FIND_REPLAY, dan di cleanup.
#
# Kriteria akhir: semua tahap lulus -> exit 0. Exit akhir adalah
# kegagalan pertama (BLOCKED prasyarat selfplay/env bernilai 2;
# kegagalan perintah diteruskan apa adanya; kegagalan verifikasi
# bernilai 1). Semua pesan skrip berbahasa Indonesia. Token/rahasia
# tidak dicetak (log yang ditampilkan melewati penyembunyi nilai
# rahasia yang dikenal skrip ini).
#
# Keterbatasan yang dinyatakan sejak kepala berkas: mode selfplay
# memainkan KEDUA sisi oleh planner yang sama di SATU proses server —
# ini bukan pertandingan dua klien jaringan, tidak membuktikan jalur
# join token/RPC klien, dan tidak membuktikan apa pun soal dua proses
# klien sungguhan. Backend juga tetap tidak memverifikasi isi replay
# terhadap berkasnya (hanya format hash + HMAC tuple hasil); pemeriksaan
# isi replay pada run ini dilakukan verifier CLI sebagai tahap terpisah.
# Atestasi gerbang verifikasi (verify-after-report) pada sprint ini
# dilakukan oleh PROSES PRODUCER YANG SAMA yang melaporkan hasil
# (self-attestation oleh proses server itu sendiri sesudah verifikasi
# lokal replay-nya): run ini membuktikan backend hanya menyelesaikan
# match sesudah atestasi POST verify itu (finished+verified), bukan
# verifikasi independen oleh proses/pihak ketiga yang terpisah.
#
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
BACKEND_DIR="$ROOT/backend"
COMPOSE_FILE="$BACKEND_DIR/docker-compose.yml"
COMPOSE_PROJECT_NAME="opencue_orch"
export COMPOSE_PROJECT_NAME
PROOF_SETUP="$ROOT/tools/proof_setup.py"
SERVER_MAIN="$ROOT/game/server/server_main.gd"
SERVER_SCENE="$ROOT/game/server/server_main.tscn"
# ID unik per run: timestamp + PID shell + acakan bash. Path replay
# diturunkan darinya sehingga dua run paralel tidak saling menimpa dan
# pembersihan hanya pernah menyentuh direktori milik run ini.
RUN_ID="$(date +%Y%m%d%H%M%S)-$$-${RANDOM}"
RUN_START_EPOCH="$(date +%s)"
RUN_START_LABEL="$(date '+%Y-%m-%d %H:%M:%S %Z')"
TOKENS_FILE="/tmp/opencode/orch_proof_tokens_${RUN_ID}.json"
REPLAY_DIR="/tmp/opencode/orch-replays-${RUN_ID}"

FINAL_EXIT=0
STACK_STARTED=0
IMPORT_LOG=""
SERVER_LOG=""
VERIFIER_LOG=""
SERVER_PID=""
GODOT_BIN="${GODOT_BIN:-}"

# State deteksi statis server (diisi tahap ORCHESTRATE_SERVER).
SELFPLAY_OK=0
EXIT_AFTER_REPORT_OK=0
MATCH_DEADLINE_OK=0
REPLAY_DIR_CODE_OK=0
REPORT_DONE_CODE_OK=0
VERIFY_AFTER_REPORT_OK=0
INSTANCE_ID_OK=0
BACKEND_VERIFY_GATE_OK=0

catat_kegagalan() {
  # Kegagalan pertama yang tercatat menjadi exit akhir; berikutnya
  # tidak menimpanya (pola harness lama).
  if [ "$FINAL_EXIT" -eq 0 ]; then
    FINAL_EXIT="$1"
  fi
}

durasi_sejak() {
  # Detik sejak epoch $1 sampai sekarang (minimal 0).
  local mulai="$1" sekarang durasi
  sekarang="$(date +%s)"
  durasi=$((sekarang - mulai))
  if [ "$durasi" -lt 0 ]; then
    durasi=0
  fi
  printf '%s' "$durasi"
}

## Tampilkan satu berkas log dengan nilai rahasia yang dikenal skrip
## ini (semua nilai string berkas token sementara 0600 dan
## GODOT_SERVER_TOKEN) diganti penanda. Argumen ketiga opsional:
## jumlah baris terakhir yang ditampilkan (0 = semua).
tampilkan_log_tersembunyi() {
  local berkas="$1"
  local label="${2:-log}"
  local batas="${3:-0}"
  echo "--- $label (nilai rahasia tersembunyi) ---"
  if [ -f "$berkas" ] && command -v python3 >/dev/null 2>&1; then
    python3 - "$berkas" "$TOKENS_FILE" "$batas" <<'PYEOF_SCRUB'
import json
import os
import sys

try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as berkas:
        baris = berkas.readlines()
except OSError:
    baris = []
batas = int(sys.argv[3]) if len(sys.argv) > 3 else 0
if batas > 0:
    baris = baris[-batas:]
teks = "".join(baris)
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
    if [ "$batas" -gt 0 ]; then
      tail -n "$batas" "$berkas"
    else
      cat "$berkas"
    fi
  else
    echo "(berkas log tidak ada: $berkas)"
  fi
}

cleanup() {
  local rc=$?
  trap - EXIT
  echo "=== [CLEANUP] ==="
  # Hanya PID server anak yang dimulai skrip ini yang boleh dibunuh.
  if [ -n "$SERVER_PID" ]; then
    echo "Memmatikan proses server anak milik skrip ini (PID $SERVER_PID) ..."
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
    SERVER_PID=""
  fi
  if [ "$STACK_STARTED" -eq 1 ]; then
    echo "Menurunkan stack yang dimulai skrip ini: docker compose down -v (proyek $COMPOSE_PROJECT_NAME) ..."
    (cd "$BACKEND_DIR" && env -u AUTH_SECRET COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose down -v)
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
  for berkas_sementara in "$IMPORT_LOG" "$SERVER_LOG" "$VERIFIER_LOG"; do
    if [ -n "$berkas_sementara" ]; then
      rm -f "$berkas_sementara"
    fi
  done
  # Direktori replay SENGAJA ditinggalkan untuk pemeriksaan.
  echo "CLEANUP: direktori replay $REPLAY_DIR ditinggalkan untuk pemeriksaan."
  if [ -d "$REPLAY_DIR" ]; then
    echo "CLEANUP: isi $REPLAY_DIR saat cleanup:"
    ls -la "$REPLAY_DIR" 2>/dev/null || true
  fi
  exit "$rc"
}
trap cleanup EXIT

mkdir -p /tmp/opencode
rm -f "$TOKENS_FILE"
mkdir -p "$REPLAY_DIR"

echo "=== Uji bukti orkestrasi satu pertandingan OpenCue (proyek compose $COMPOSE_PROJECT_NAME) ==="
echo "Mulai run: $RUN_START_LABEL (run_id=$RUN_ID)"
echo "Direktori replay run ini: $REPLAY_DIR (dibiarkan untuk pemeriksaan; dibersihkan hanya dari path unik run ini tepat sebelum launch server)."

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
  echo "PRASYARAT: BLOCKED — biner python3 tidak ditemukan; proof_setup.py, poll server, pembuatan GODOT_SERVER_TOKEN, dan pembacaan hasil backend tidak dapat dijalankan." >&2
  PYTHON_OK=0
  catat_kegagalan 2
fi

CURL_OK=1
if ! command -v curl >/dev/null 2>&1; then
  echo "PRASYARAT: BLOCKED — biner curl tidak ditemukan; healthz tidak dapat ditunggu." >&2
  CURL_OK=0
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Port host: API_PORT pemanggil dihormati; bila tidak diset, port bebas
# pertama mulai 18082. Postgres/redis: default compose bila bebas,
# selain itu port bebas cadangan (pola harness instance).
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
    API_PORT=18082
  fi
else
  API_PORT_PILIHAN="$(cari_port_bebas 18082)" || API_PORT_PILIHAN=""
  if [ -n "$API_PORT_PILIHAN" ]; then
    API_PORT="$API_PORT_PILIHAN"
    echo "API_PORT: memakai port host bebas $API_PORT (mulai pencarian 18082; variabel lingkungan API_PORT untuk interpolasi compose)."
  else
    echo "PRASYARAT: BLOCKED — tidak ditemukan port host bebas pada rentang 18082-18181." >&2
    PORT_OK=0
    catat_kegagalan 2
    API_PORT=18082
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
  echo "GODOT_SERVER_TOKEN: digenerate acak per run (32 byte hex) untuk stack, server orkestrasi, dan verifier ini; nilai tidak dicetak."
else
  echo "PRASYARAT: BLOCKED — GODOT_SERVER_TOKEN acak tidak dapat digenerate (dicoba python3 secrets lalu openssl)." >&2
  catat_kegagalan 2
  GODOT_SERVER_TOKEN=""
fi

echo "Konfigurasi uji: proyek=$COMPOSE_PROJECT_NAME layanan=postgres redis api; port host api=$API_PORT postgres=$POSTGRES_PORT redis=$REDIS_PORT; AUTH_SECRET tidak disetel runner (bawaan compose); direktori replay run ini: $REPLAY_DIR."

# ---------------------------------------------------------------------------
# Tahap 1: GODOT_IMPORT — pola pencarian sama seperti harness lama.
# ---------------------------------------------------------------------------
TAHAP_MULAI="$(date +%s)"
echo "=== [GODOT_IMPORT] Mencari biner Godot dan mengimpor proyek game/ secara headless ==="
IMPORT_OK=0
if [ -z "$GODOT_BIN" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot)"
  elif command -v godot4 >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot4)"
  elif [ -x /tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64 ]; then
    GODOT_BIN=/tmp/opencode/godot/Godot_v4.7.2-stable_linux.x86_64
  elif [ -x /tmp/godot/Godot_v4.7.2-stable_linux.x86_64 ]; then
    GODOT_BIN=/tmp/godot/Godot_v4.7.2-stable_linux.x86_64
  else
    echo "GODOT_IMPORT: BLOCKED — biner Godot tidak ditemukan." >&2
    echo "Pasang Godot 4.x (https://godotengine.org/download/) atau set GODOT_BIN." >&2
    GODOT_BIN=""
    catat_kegagalan 2
  fi
fi

if [ -n "$GODOT_BIN" ]; then
  if [ ! -x "$GODOT_BIN" ]; then
    echo "GODOT_IMPORT: BLOCKED — biner Godot '$GODOT_BIN' tidak dapat dieksekusi." >&2
    catat_kegagalan 2
  else
    echo "GODOT_IMPORT: biner dipakai: $GODOT_BIN"
    IMPORT_LOG="$(mktemp /tmp/opencode/orch_import.XXXXXX.log)"
    if GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >"$IMPORT_LOG" 2>&1; then
      IMPORT_OK=1
      echo "GODOT_IMPORT: LULUS (import headless proyek game/ selesai; durasi tahap $(durasi_sejak "$TAHAP_MULAI") detik)"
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
# AUTH_SECRET dicabut dari env compose up agar bawaan compose terpakai.
# ---------------------------------------------------------------------------
TAHAP_MULAI="$(date +%s)"
echo "=== [API_STACK] Menaikkan postgres redis api dan menunggu GET /healthz == 200 (maks 90 detik) ==="
API_OK=0
if [ "$DOCKER_OK" -ne 1 ] || [ "$PYTHON_OK" -ne 1 ] || [ "$CURL_OK" -ne 1 ] || [ "$TOKEN_OK" -ne 1 ] || [ "$PORT_OK" -ne 1 ]; then
  echo "API_STACK: SKIPPED — prasyarat stack belum lengkap (docker=$DOCKER_OK python3=$PYTHON_OK curl=$CURL_OK token=$TOKEN_OK port=$PORT_OK)." >&2
else
  echo "API_STACK: menjalankan docker compose up -d --build postgres redis api (proyek $COMPOSE_PROJECT_NAME; GODOT_SERVER_TOKEN ter-generate per run dan tidak dicetak; AUTH_SECRET bawaan compose karena env AUTH_SECRET dicabut untuk perintah ini) ..."
  STACK_STARTED=1
  (cd "$BACKEND_DIR" && env -u AUTH_SECRET COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose up -d --build postgres redis api)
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
      echo "API_STACK: LULUS (GET http://127.0.0.1:$API_PORT/healthz -> 200; durasi tahap $(durasi_sejak "$TAHAP_MULAI") detik)"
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
TAHAP_MULAI="$(date +%s)"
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
      echo "SETUP_MATCH: LULUS (match_id=$MATCH_ID player_a_id=$PLAYER_A_ID player_b_id=$PLAYER_B_ID; durasi tahap $(durasi_sejak "$TAHAP_MULAI") detik)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 3b: BUAT_ASSIGNMENT — record assignment backend untuk match
# yang sama lewat subcommand assignment yang sudah ada (sebagai A).
# Stdout subcommand MEMUAT join_token_a, jadi stdout itu hanya
# ditangkap variabel runner, diurai ids-nya, lalu dibuang; nilai
# join_token tidak dibaca runner dan tidak disuplain ke proses mana pun
# (mode selfplay tidak memakainya). Pemetaan wajib player1=A/player2=B.
# ---------------------------------------------------------------------------
TAHAP_MULAI="$(date +%s)"
echo "=== [BUAT_ASSIGNMENT] Membuat record assignment backend lewat tools/proof_setup.py assignment (token tidak dicetak) ==="
ASSIGN_OK=0
if [ "$SETUP_OK" -ne 1 ]; then
  echo "BUAT_ASSIGNMENT: SKIPPED — tahap SETUP_MATCH belum lulus, jadi match_id belum tersedia." >&2
elif [ ! -f "$PROOF_SETUP" ]; then
  echo "BUAT_ASSIGNMENT: BLOCKED — berkas $PROOF_SETUP tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "BUAT_ASSIGNMENT: menjalankan proof_setup.py assignment sebagai A (record wajib ada agar server dapat fetch; stdout memuat join_token_a sehingga hanya ditangkap lalu dibuang, tidak pernah di-echo) ..."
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
    # Hanya PANJANG join_token_a yang dilihat runner (dari berkas
    # token sementara 0600); nilainya tidak dibaca ke variabel mana pun.
    JOIN_LEN_A="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); v=d.get("join_token_a", ""); print(len(v) if isinstance(v, str) else 0)' "$TOKENS_FILE" 2>/dev/null)" || JOIN_LEN_A="0"
    if [ "$ASSIGN_A_MATCH" != "$MATCH_ID" ] || [ "$ASSIGN_P1_ID" != "$PLAYER_A_ID" ] || [ "$ASSIGN_P2_ID" != "$PLAYER_B_ID" ]; then
      echo "BUAT_ASSIGNMENT: GAGAL — assignment A tidak konsisten dengan match setup (assignment match=$ASSIGN_A_MATCH player1=$ASSIGN_P1_ID player2=$ASSIGN_P2_ID; setup match=$MATCH_ID player_a=$PLAYER_A_ID player_b=$PLAYER_B_ID)." >&2
      catat_kegagalan 1
    elif [ -z "$JOIN_LEN_A" ] || [ "$JOIN_LEN_A" -lt 8 ]; then
      echo "BUAT_ASSIGNMENT: GAGAL — join_token_a pada berkas token sementara tidak ada/terlalu pendek sesudah assignment sebagai A (panjang terbaca: ${JOIN_LEN_A:-0})." >&2
      catat_kegagalan 1
    else
      ASSIGN_OK=1
      echo "BUAT_ASSIGNMENT: LULUS (record assignment ada match_id=$ASSIGN_A_MATCH player1_id=$ASSIGN_P1_ID player2_id=$ASSIGN_P2_ID panjang_join_token_a=$JOIN_LEN_A; nilai token tidak dicetak dan tidak dipakai proses anak run ini; durasi tahap $(durasi_sejak "$TAHAP_MULAI") detik)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 4+5: ORCHESTRATE_SERVER — deteksi statis kontrak selfplay pada
# server_main.gd yang sudah mendarat, lalu (hanya bila lengkap)
# launch server per-instance dan poll Python maks 900 detik sampai
# proses keluar 0 dengan SERVER_REPORT_DONE pada log.
# ---------------------------------------------------------------------------
TAHAP_MULAI="$(date +%s)"
echo "=== [ORCHESTRATE_SERVER] Deteksi kontrak selfplay, lalu launch dedicated server per-instance mode selfplay ==="
ORCH_OK=0
ORCH_BLOCKED=0
GAME_PORT_ORCH=""

# Deteksi dibaca dari berkas aktual; hasil grep dicetak sebagai bukti.
if grep -q "OPENCUE_SELFPLAY" "$SERVER_MAIN" 2>/dev/null; then
  SELFPLAY_OK=1
fi
if grep -q "OPENCUE_EXIT_AFTER_REPORT" "$SERVER_MAIN" 2>/dev/null; then
  EXIT_AFTER_REPORT_OK=1
fi
if grep -q "OPENCUE_MATCH_DEADLINE_SEC" "$SERVER_MAIN" 2>/dev/null; then
  MATCH_DEADLINE_OK=1
fi
if grep -q "OPENCUE_REPLAY_DIR" "$SERVER_MAIN" 2>/dev/null; then
  REPLAY_DIR_CODE_OK=1
fi
if grep -qE "SERVER_REPORT_DONE|SERVER_VERIFY_DONE|SERVER_VERIFY_OK|SERVER_ATTESTATION_OK|SERVER_ATTEST_OK|SERVER_ATTEST_DONE|SERVER_VERIFIED|SERVER_VERIFICATION_OK" "$SERVER_MAIN" 2>/dev/null; then
  REPORT_DONE_CODE_OK=1
fi
if grep -q "OPENCUE_VERIFY_AFTER_REPORT" "$SERVER_MAIN" 2>/dev/null; then
  VERIFY_AFTER_REPORT_OK=1
fi
if grep -q "OPENCUE_INSTANCE_ID" "$SERVER_MAIN" 2>/dev/null; then
  INSTANCE_ID_OK=1
fi
# Gerbang backend dua fase: kedua string kontrak wajib ada pada
# kode backend aktual (handler/store/cmd), bukan diasumsikan.
if grep -rq "pending_verification" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null \
    && grep -rq "verification_status" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null \
    && grep -rqE "InternalVerify|/verify" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null; then
  BACKEND_VERIFY_GATE_OK=1
fi
echo "ORCHESTRATE_SERVER: deteksi statis pada $SERVER_MAIN — OPENCUE_SELFPLAY=$SELFPLAY_OK OPENCUE_EXIT_AFTER_REPORT=$EXIT_AFTER_REPORT_OK OPENCUE_MATCH_DEADLINE_SEC=$MATCH_DEADLINE_OK OPENCUE_REPLAY_DIR=$REPLAY_DIR_CODE_OK SERVER_REPORT_DONE=$REPORT_DONE_CODE_OK OPENCUE_VERIFY_AFTER_REPORT=$VERIFY_AFTER_REPORT_OK OPENCUE_INSTANCE_ID=$INSTANCE_ID_OK GERBANG_VERIFY_BACKEND=$BACKEND_VERIFY_GATE_OK."
echo "ORCHESTRATE_SERVER: bukti grep OPENCUE_VERIFY_AFTER_REPORT pada server_main.gd:"
if grep -n "OPENCUE_VERIFY_AFTER_REPORT" "$SERVER_MAIN" 2>/dev/null; then
  :
else
  echo "  (tidak ditemukan kata OPENCUE_VERIFY_AFTER_REPORT pada server_main.gd)" >&2
fi
echo "ORCHESTRATE_SERVER: bukti grep OPENCUE_INSTANCE_ID pada server_main.gd:"
if grep -n "OPENCUE_INSTANCE_ID" "$SERVER_MAIN" 2>/dev/null; then
  :
else
  echo "  (tidak ditemukan kata OPENCUE_INSTANCE_ID pada server_main.gd; env instance tidak disuntikkan)"
fi
echo "ORCHESTRATE_SERVER: bukti grep gerbang backend (pending_verification/verification_status/verify pada backend/internal dan backend/cmd):"
grep -rn "pending_verification" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || echo "  (pending_verification tidak ditemukan pada kode backend)"
grep -rn "verification_status" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || echo "  (verification_status tidak ditemukan pada kode backend)"
grep -rnE "InternalVerify|/verify" "$BACKEND_DIR/internal" "$BACKEND_DIR/cmd" 2>/dev/null | head -n 5 || echo "  (endpoint verify tidak ditemukan pada kode backend)"
echo "ORCHESTRATE_SERVER: bukti grep OPENCUE_SELFPLAY pada server_main.gd:"
if grep -n "OPENCUE_SELFPLAY" "$SERVER_MAIN" 2>/dev/null; then
  :
else
  echo "  (tidak ditemukan kata OPENCUE_SELFPLAY pada server_main.gd)" >&2
fi
echo "ORCHESTRATE_SERVER: pola nama replay persisten dari _persist_replay_server pada kode aktual:"
grep -n "base_name :=" "$SERVER_MAIN" 2>/dev/null || echo "  (baris base_name _persist_replay_server tidak ditemukan)"

if [ "$SELFPLAY_OK" -ne 1 ] || [ "$EXIT_AFTER_REPORT_OK" -ne 1 ] \
    || [ "$MATCH_DEADLINE_OK" -ne 1 ] || [ "$REPLAY_DIR_CODE_OK" -ne 1 ] \
    || [ "$REPORT_DONE_CODE_OK" -ne 1 ] || [ "$VERIFY_AFTER_REPORT_OK" -ne 1 ] \
    || [ "$BACKEND_VERIFY_GATE_OK" -ne 1 ]; then
  ORCH_BLOCKED=1
  echo "ORCHESTRATE_SERVER: BLOCKED — kontrak selfplay per-instance dan/atau gerbang verify-after-report belum mendarat lengkap pada checkpoint ini (OPENCUE_SELFPLAY=$SELFPLAY_OK OPENCUE_EXIT_AFTER_REPORT=$EXIT_AFTER_REPORT_OK OPENCUE_MATCH_DEADLINE_SEC=$MATCH_DEADLINE_OK OPENCUE_REPLAY_DIR=$REPLAY_DIR_CODE_OK SERVER_REPORT_DONE=$REPORT_DONE_CODE_OK OPENCUE_VERIFY_AFTER_REPORT=$VERIFY_AFTER_REPORT_OK GERBANG_VERIFY_BACKEND=$BACKEND_VERIFY_GATE_OK), dengan bukti grep di atas. Server SENGAJA tidak diluncurkan: tanpa selfplay proses server hanya akan menunggu klien sampai deadline, dan tanpa verify-after-report/gerbang backend dua fase kriteria finished+verified tidak dapat dibuktikan — tahap terkait dinyatakan BLOCKED, bukan diasumsikan. Tahap ini tidak diklaim lulus." >&2
  catat_kegagalan 2
elif [ "$IMPORT_OK" -ne 1 ]; then
  echo "ORCHESTRATE_SERVER: SKIPPED — tahap GODOT_IMPORT belum lulus." >&2
elif [ "$API_OK" -ne 1 ]; then
  echo "ORCHESTRATE_SERVER: SKIPPED — tahap API_STACK belum lulus." >&2
elif [ "$SETUP_OK" -ne 1 ]; then
  echo "ORCHESTRATE_SERVER: SKIPPED — tahap SETUP_MATCH belum lulus." >&2
elif [ "$ASSIGN_OK" -ne 1 ]; then
  echo "ORCHESTRATE_SERVER: SKIPPED — tahap BUAT_ASSIGNMENT belum lulus, jadi record assignment untuk fetch server belum tersedia." >&2
else
  # Pilih port game bebas mulai 17003; port eksplisit pemanggil
  # dihormati hanya bila sah dan bebas (pola harness instance: tidak
  # pernah memulai server kedua pada port yang sama).
  if [ -n "${OPENCUE_PORT:-}" ]; then
    if port_valid "$OPENCUE_PORT"; then
      if port_terpakai "$OPENCUE_PORT"; then
        echo "ORCHESTRATE_SERVER: BLOCKED — OPENCUE_PORT pemanggil $OPENCUE_PORT sudah terpakai; runner tidak memulai proses server kedua pada port yang sama." >&2
        ORCH_BLOCKED=1
        catat_kegagalan 2
      else
        GAME_PORT_ORCH="$OPENCUE_PORT"
        echo "ORCHESTRATE_SERVER: memakai OPENCUE_PORT eksplisit pemanggil: $GAME_PORT_ORCH."
      fi
    else
      echo "ORCHESTRATE_SERVER: BLOCKED — OPENCUE_PORT pemanggil tidak valid: '$OPENCUE_PORT'." >&2
      ORCH_BLOCKED=1
      catat_kegagalan 2
    fi
  else
    GAME_PORT_ORCH="$(cari_port_bebas 17003)" || GAME_PORT_ORCH=""
    if [ -n "$GAME_PORT_ORCH" ]; then
      echo "ORCHESTRATE_SERVER: memilih port game bebas $GAME_PORT_ORCH (mulai pencarian 17003)."
    else
      echo "ORCHESTRATE_SERVER: BLOCKED — tidak ditemukan port game bebas pada rentang 17003-17102." >&2
      ORCH_BLOCKED=1
      catat_kegagalan 2
    fi
  fi

  if [ -n "$GAME_PORT_ORCH" ] && [ ! -f "$SERVER_SCENE" ]; then
    echo "ORCHESTRATE_SERVER: BLOCKED — scene server_main.tscn tidak ditemukan di game/server/." >&2
    ORCH_BLOCKED=1
    catat_kegagalan 2
    GAME_PORT_ORCH=""
  fi

  if [ -n "$GAME_PORT_ORCH" ]; then
    # Tunggu sebentar port benar-benar bebas sebelum launch.
    PORT_BEBAS=""
    for _ in $(seq 1 25); do
      if ! port_terpakai "$GAME_PORT_ORCH"; then
        PORT_BEBAS="ya"
        break
      fi
      sleep 0.2
    done
    if [ -z "$PORT_BEBAS" ]; then
      echo "ORCHESTRATE_SERVER: BLOCKED — port game $GAME_PORT_ORCH tetap terpakai sesudah menunggu ~5 detik; server tidak dimulai." >&2
      ORCH_BLOCKED=1
      catat_kegagalan 2
    else
      # Bersihkan direktori replay run ini tepat sebelum launch. Path
      # wajib persis hasil generate runner sendiri dengan prefiks
      # literal /tmp/opencode/orch-replays-; selain itu batal.
      case "$REPLAY_DIR" in
        /tmp/opencode/orch-replays-*)
          rm -rf "$REPLAY_DIR"
          mkdir -p "$REPLAY_DIR"
          echo "ORCHESTRATE_SERVER: direktori replay $REPLAY_DIR dibersihkan dan dibuat segar untuk launch ini (tidak akan dihapus cleanup)."
          ;;
        *)
          echo "ORCHESTRATE_SERVER: BLOCKED — path direktori replay menyimpang dari pola literal runner ('$REPLAY_DIR'); pembersihan dibatalkan." >&2
          ORCH_BLOCKED=1
          catat_kegagalan 2
          ;;
      esac
    fi
  fi

  if [ "$ORCH_BLOCKED" -ne 1 ] && [ -n "$GAME_PORT_ORCH" ]; then
    # OPENCUE_INSTANCE_ID hanya disuntikkan bila kode server aktual
    # membacanya (deteksi grep di atas); selain itu env dicabut agar
    # nilai warisan pemanggil tidak pernah diklaim sebagai identitas
    # instance atestasi run ini.
    if [ "$INSTANCE_ID_OK" -eq 1 ]; then
      export OPENCUE_INSTANCE_ID="orchestrator-1"
      echo "ORCHESTRATE_SERVER: OPENCUE_INSTANCE_ID dibaca server_main.gd (deteksi=1); disetel orchestrator-1 untuk atestasi verify-after-report server ini."
    else
      unset OPENCUE_INSTANCE_ID
      echo "ORCHESTRATE_SERVER: OPENCUE_INSTANCE_ID TIDAK dibaca server_main.gd pada checkpoint ini (deteksi=0); env tidak disuntikkan dan identitas instance atestasi tidak diklaim dari run ini."
    fi
    SERVER_LOG="$(mktemp /tmp/opencode/orch_server.XXXXXX.log)"
    echo "ORCHESTRATE_SERVER: menjalankan dedicated server mode selfplay dengan env OPENCUE_PORT=$GAME_PORT_ORCH OPENCUE_BACKEND_MATCH_ID=$MATCH_ID OPENCUE_BACKEND_URL=http://127.0.0.1:$API_PORT GODOT_SERVER_TOKEN=<token generate per run, tidak dicetak> OPENCUE_REPLAY_DIR=$REPLAY_DIR OPENCUE_EXIT_AFTER_REPORT=1 OPENCUE_VERIFY_AFTER_REPORT=1 OPENCUE_INSTANCE_ID=${OPENCUE_INSTANCE_ID:-<tidak disuntikkan>} OPENCUE_MATCH_DEADLINE_SEC=900 OPENCUE_SELFPLAY=1 ..."
    OPENCUE_PORT="$GAME_PORT_ORCH" OPENCUE_BACKEND_MATCH_ID="$MATCH_ID" OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" GODOT_SERVER_TOKEN="$GODOT_SERVER_TOKEN" OPENCUE_REPLAY_DIR="$REPLAY_DIR" OPENCUE_EXIT_AFTER_REPORT=1 OPENCUE_VERIFY_AFTER_REPORT=1 OPENCUE_MATCH_DEADLINE_SEC=900 OPENCUE_SELFPLAY=1 "$GODOT_BIN" --headless --path "$ROOT/game" res://server/server_main.tscn >"$SERVER_LOG" 2>&1 &
    SERVER_PID=$!
    echo "ORCHESTRATE_SERVER: server PID=$SERVER_PID; polling Python maks 900 detik menunggu proses keluar (status dibaca dari /proc agar zombie tidak terbaca hidup); kriteria lulus: exit 0 alami jalur exit-after-report DAN log memuat penanda selesai (SERVER_REPORT_DONE atau SERVER_ATTESTATION_OK/penanda verify-atestasi lain)."
    if [ "$PYTHON_OK" -eq 1 ]; then
      python3 - "$SERVER_PID" "$SERVER_LOG" 900 <<'PYEOF_POLL'
import os
import sys
import time

pid = int(sys.argv[1])
maks_detik = int(sys.argv[3])
mulai = time.time()
terakhir_lapor = -1.0

def proses_hidup(target):
    # Zombie adalah anak yang sudah keluar dan menunggu di-wait
    # runner; kill(pid, 0) pada zombie tetap berhasil, jadi status
    # dibaca dari /proc/<pid>/stat bila tersedia.
    try:
        with open("/proc/%d/stat" % target, encoding="utf-8") as berkas:
            data = berkas.read()
        state = data.rsplit(")", 1)[1].split()[0]
        return state != "Z"
    except FileNotFoundError:
        return False
    except Exception:
        try:
            os.kill(target, 0)
            return True
        except OSError:
            return False

while proses_hidup(pid):
    elapsed = time.time() - mulai
    if elapsed >= maks_detik:
        print("ORCHESTRATE_SERVER: timeout poll Python sesudah %d detik; proses masih hidup" % int(elapsed), file=sys.stderr, flush=True)
        sys.exit(124)
    if elapsed - terakhir_lapor >= 60:
        terakhir_lapor = elapsed
        print("ORCHESTRATE_SERVER: menunggu server selfplay selesai ... elapsed=%d detik" % int(elapsed), flush=True)
    time.sleep(1)
print("ORCHESTRATE_SERVER: proses server selesai sesudah %d detik menurut poll Python" % int(time.time() - mulai), flush=True)
PYEOF_POLL
      POLL_RC=$?
    else
      echo "ORCHESTRATE_SERVER: BLOCKED — python3 tidak tersedia untuk poll Python padahal launch sudah terlanjur dimulai; server milik skrip ini dimatikan." >&2
      POLL_RC=2
    fi

    if [ "$POLL_RC" -eq 124 ]; then
      echo "ORCHESTRATE_SERVER: GAGAL — timeout poll Python 900 detik (exit poll=124); mematikan hanya server milik skrip ini (PID $SERVER_PID) lalu menampilkan tail log." >&2
      lines_done="$(grep -cE "SERVER_REPORT_DONE|SERVER_VERIFY_DONE|SERVER_VERIFY_OK|SERVER_ATTESTATION_OK|SERVER_ATTEST_OK|SERVER_ATTEST_DONE" "$SERVER_LOG" 2>/dev/null)" || lines_done="0"
      echo "ORCHESTRATE_SERVER: jumlah baris penanda selesai (SERVER_REPORT_DONE/SERVER_VERIFY_*/SERVER_ATTEST_*) pada log saat timeout: $lines_done" >&2
      kill "$SERVER_PID" 2>/dev/null || true
      wait "$SERVER_PID" 2>/dev/null || true
      SERVER_PID=""
      tampilkan_log_tersembunyi "$SERVER_LOG" "Tail log dedicated server selfplay (timeout)" 120
      catat_kegagalan 1
    else
      wait "$SERVER_PID"
      SERVER_RC=$?
      SERVER_PID=""
      echo "ORCHESTRATE_SERVER_EXIT=$SERVER_RC poll_python_exit=$POLL_RC"
      echo "ORCHESTRATE_SERVER: baris laporan pada log server:"
      grep "SERVER_REPORT_DONE\|SERVER_REPORT_OK\|SERVER_REPORT_GAGAL\|SERVER_VERIFY\|SERVER_ATTEST" "$SERVER_LOG" 2>/dev/null || echo "  (tidak ada baris SERVER_REPORT_*/SERVER_VERIFY_*/SERVER_ATTEST_* pada log server)" >&2
      SERVER_DONE_MARKER=""
      if grep -q "SERVER_REPORT_DONE" "$SERVER_LOG" 2>/dev/null; then
        SERVER_DONE_MARKER="SERVER_REPORT_DONE"
      elif grep -qE "SERVER_VERIFY_DONE|SERVER_VERIFY_OK|SERVER_ATTESTATION_OK|SERVER_ATTEST_OK|SERVER_ATTEST_DONE|SERVER_VERIFIED|SERVER_VERIFICATION_OK" "$SERVER_LOG" 2>/dev/null; then
        SERVER_DONE_MARKER="$(grep -oE "SERVER_VERIFY_DONE|SERVER_VERIFY_OK|SERVER_ATTESTATION_OK|SERVER_ATTEST_OK|SERVER_ATTEST_DONE|SERVER_VERIFIED|SERVER_VERIFICATION_OK" "$SERVER_LOG" 2>/dev/null | head -n 1)"
      fi
      if [ "$POLL_RC" -ne 0 ]; then
        echo "ORCHESTRATE_SERVER: GAGAL — poll Python keluar non-nol (exit=$POLL_RC) padahal proses server sudah berhenti (exit server=$SERVER_RC); kegagalan poller tidak disamarkan sebagai lulus." >&2
        tampilkan_log_tersembunyi "$SERVER_LOG" "Tail log dedicated server selfplay (poller gagal)" 120
        catat_kegagalan "$POLL_RC"
      elif [ "$SERVER_RC" -ne 0 ]; then
        echo "ORCHESTRATE_SERVER: GAGAL — dedicated server keluar dengan exit=$SERVER_RC (lulus mensyaratkan exit 0 alami lewat jalur exit-after-report/verify-after-report DAN penanda selesai pada log)." >&2
        tampilkan_log_tersembunyi "$SERVER_LOG" "Tail log dedicated server selfplay (exit non-nol)" 120
        catat_kegagalan 1
      elif [ -z "$SERVER_DONE_MARKER" ]; then
        echo "ORCHESTRATE_SERVER: GAGAL — dedicated server keluar 0 TETAPI log tidak memuat penanda selesai (SERVER_REPORT_DONE atau SERVER_VERIFY_*/SERVER_ATTEST_*); laporan+atestasi sukses ke backend tidak terbukti pada run ini." >&2
        tampilkan_log_tersembunyi "$SERVER_LOG" "Tail log dedicated server selfplay (tanpa penanda selesai)" 120
        catat_kegagalan 1
      else
        ORCH_OK=1
        echo "ORCHESTRATE_SERVER: LULUS (server keluar 0 alami lewat jalur exit-after-report dan log memuat penanda $SERVER_DONE_MARKER; harness tidak membunuh proses ini pada jalur sukses, kill hanya pada timeout poll; durasi tahap $(durasi_sejak "$TAHAP_MULAI") detik)"
        tampilkan_log_tersembunyi "$SERVER_LOG" "Log dedicated server selfplay (akhir)" 120
      fi
    fi
  elif [ "$ORCH_BLOCKED" -eq 1 ]; then
    echo "ORCHESTRATE_SERVER: SKIPPED — launch dibatalkan BLOCKED pada pemeriksaan port/scene/path di atas; server tidak dimulai." >&2
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 6a: FIND_REPLAY — berkas *.json terbaru di OPENCUE_REPLAY_DIR.
# Pola aktual kode: match_<backend_id>_<shot_index>_<pid>.json (+ .sig).
# ---------------------------------------------------------------------------
echo "=== [FIND_REPLAY] Mencari berkas replay *.json terbaru di direktori replay run ini ==="
REPLAY_OK=0
REPLAY_FILE=""
SIG_FILE_PATH=""
SIG_ADA=0
SIG_BERMAKNA=0
if [ "$ORCH_OK" -ne 1 ]; then
  echo "FIND_REPLAY: SKIPPED — tahap ORCHESTRATE_SERVER belum lulus (orch_ok=$ORCH_OK blocked=$ORCH_BLOCKED), jadi replay final tidak dicari." >&2
else
  JUMLAH_REPLAY="$(find "$REPLAY_DIR" -maxdepth 1 -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
  REPLAY_FILE="$(ls -t "$REPLAY_DIR"/*.json 2>/dev/null | head -n 1)" || REPLAY_FILE=""
  if [ -z "$REPLAY_FILE" ] || [ ! -f "$REPLAY_FILE" ]; then
    echo "FIND_REPLAY: GAGAL — tidak ada berkas *.json di $REPLAY_DIR sesudah server lapor sukses (jumlah terbaca: ${JUMLAH_REPLAY:-0})." >&2
    ls -la "$REPLAY_DIR" >&2 2>/dev/null || echo "  (direktori tidak terbaca)" >&2
    echo "FIND_REPLAY: baris SERVER_REPLAY pada log server:" >&2
    grep "SERVER_REPLAY" "$SERVER_LOG" 2>/dev/null | tail -n 10 >&2 || echo "  (tidak ada baris SERVER_REPLAY pada log server)" >&2
    catat_kegagalan 1
  else
    REPLAY_OK=1
    BASE_REPLAY="$(basename "$REPLAY_FILE")"
    echo "FIND_REPLAY: LULUS (berkas *.json terbaru: $REPLAY_FILE; jumlah berkas *.json=$JUMLAH_REPLAY)"
    if [[ "$BASE_REPLAY" =~ ^match_${MATCH_ID}_[0-9]+_[0-9]+\.json$ ]]; then
      echo "FIND_REPLAY: pola nama cocok dengan kode aktual _persist_replay_server: match_<match_id>_<shot_index>_<pid>.json (base_name=\"match_%s_%d_%d\" + \".json\")."
    else
      echo "FIND_REPLAY: PERINGATAN — pola nama berkas terbaru berbeda dari pola kode aktual match_<match_id>_<shot_index>_<pid>.json; pola yang ditemukan pada run ini: $BASE_REPLAY. Berkas tetap diteruskan; penentu akhirnya hash tersimpan backend dan verifier CLI."
    fi
    echo "FIND_REPLAY: baris SERVER_REPLAY_SAVED terakhir pada log server:"
    grep "SERVER_REPLAY_SAVED" "$SERVER_LOG" 2>/dev/null | tail -n 3 || echo "  (tidak ada baris SERVER_REPLAY_SAVED pada log server)"
    SIG_FILE_PATH="${REPLAY_FILE%.json}.sig"
    if [ -f "$SIG_FILE_PATH" ] && grep -q '[^[:space:]]' "$SIG_FILE_PATH" 2>/dev/null; then
      SIG_ADA=1
      SIG_BERMAKNA=1
      echo "FIND_REPLAY: berkas .sig sibling ditemukan dan berisi: $SIG_FILE_PATH (isi tidak dicetak; diteruskan sebagai SIG_FILE ke verifier)"
    elif [ -f "$SIG_FILE_PATH" ]; then
      SIG_ADA=1
      echo "FIND_REPLAY: berkas .sig sibling ada tetapi kosong: $SIG_FILE_PATH — diteruskan sebagai SIG_FILE ke verifier (terbaca sebagai expected_signature kosong; batas dinyatakan di tahap VERIFY_CLI)."
    else
      echo "FIND_REPLAY: berkas .sig sibling TIDAK ditemukan untuk $REPLAY_FILE — tahap VERIFY_CLI berjalan tanpa SIG_FILE (batas dinyatakan di sana)."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 6b: BACA_HASIL_BACKEND — winner + replay_hash dibaca LEBIH
# DULU dari backend (GET /players/{A}/matches, token A dari berkas
# token) sebelum verifier dijalankan. Stdout subcommand memuat
# replay_hash penuh: hanya ditangkap, diurai, dibuang tanpa di-echo.
# ---------------------------------------------------------------------------
echo "=== [BACA_HASIL_BACKEND] Membaca winner_id dan replay_hash tersimpan dari backend (GET /players/{A}/matches) ==="
BACKEND_RESULT_OK=0
BACKEND_WINNER_ID=""
BACKEND_REPLAY_HASH=""
BACKEND_STATUS=""
BACKEND_SOURCE=""
BACKEND_VERIFICATION=""
if [ "$REPLAY_OK" -ne 1 ]; then
  echo "BACA_HASIL_BACKEND: SKIPPED — tahap FIND_REPLAY belum lulus, jadi tidak ada berkas replay untuk dicocokkan dengan hasil backend." >&2
elif [ "$PYTHON_OK" -ne 1 ]; then
  echo "BACA_HASIL_BACKEND: BLOCKED — python3 tidak tersedia; proof_setup.py match-result tidak dapat dijalankan." >&2
  catat_kegagalan 2
elif [ ! -f "$PROOF_SETUP" ]; then
  echo "BACA_HASIL_BACKEND: BLOCKED — berkas $PROOF_SETUP tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "BACA_HASIL_BACKEND: menjalankan python3 tools/proof_setup.py match-result (token A dibaca skrip itu dari berkas token sementara 0600, tidak lewat argumen CLI/env runner dan tidak dicetak) ..."
  MATCH_RESULT_JSON="$(python3 "$PROOF_SETUP" match-result --base-url "http://127.0.0.1:$API_PORT" --match-id "$MATCH_ID" --tokens-file "$TOKENS_FILE")"
  MATCH_RESULT_RC=$?
  if [ "$MATCH_RESULT_RC" -ne 0 ]; then
    echo "BACA_HASIL_BACKEND: GAGAL exit=$MATCH_RESULT_RC pada pembacaan hasil backend (diagnostik proof_setup ditampilkan apa adanya di atas)." >&2
    catat_kegagalan "$MATCH_RESULT_RC"
  else
    PARSED_RESULT="$(printf '%s' "$MATCH_RESULT_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); w=d.get("winner_id"); print("%s\t%s\t%s\t%s\t%s" % ("" if w is None else w, d.get("replay_hash") or "", d.get("status") or "", d.get("result_source") or "", d.get("verification_status") or ""))' 2>/dev/null)" || PARSED_RESULT=""
    unset MATCH_RESULT_JSON
    BACKEND_WINNER_ID="$(printf '%s' "$PARSED_RESULT" | cut -f1)"
    BACKEND_REPLAY_HASH="$(printf '%s' "$PARSED_RESULT" | cut -f2)"
    BACKEND_STATUS="$(printf '%s' "$PARSED_RESULT" | cut -f3)"
    BACKEND_SOURCE="$(printf '%s' "$PARSED_RESULT" | cut -f4)"
    BACKEND_VERIFICATION="$(printf '%s' "$PARSED_RESULT" | cut -f5)"
    case "$BACKEND_WINNER_ID" in
      ''|*[!0-9]*) BACKEND_WINNER_ID="" ;;
    esac
    BACKEND_REPLAY_HASH="${BACKEND_REPLAY_HASH,,}"
    HASH_VALID=1
    case "$BACKEND_REPLAY_HASH" in
      ''|*[!0-9a-f]*) HASH_VALID=0 ;;
    esac
    if [ "${#BACKEND_REPLAY_HASH}" -ne 64 ]; then
      HASH_VALID=0
    fi
    if [ -z "$BACKEND_WINNER_ID" ] || [ "$BACKEND_WINNER_ID" -eq 0 ]; then
      echo "BACA_HASIL_BACKEND: GAGAL — winner_id backend untuk match $MATCH_ID kosong/0 (status='$BACKEND_STATUS' result_source='$BACKEND_SOURCE'); verifier membutuhkan pemenang game-over dari backend." >&2
      BACKEND_WINNER_ID=""
      catat_kegagalan 1
    elif [ "$BACKEND_WINNER_ID" != "$PLAYER_A_ID" ] && [ "$BACKEND_WINNER_ID" != "$PLAYER_B_ID" ]; then
      echo "BACA_HASIL_BACKEND: GAGAL — winner_id backend $BACKEND_WINNER_ID bukan peserta match ini (A=$PLAYER_A_ID B=$PLAYER_B_ID)." >&2
      catat_kegagalan 1
    elif [ "$BACKEND_STATUS" != "finished" ] || [ "$BACKEND_SOURCE" != "dedicated_server" ]; then
      echo "BACA_HASIL_BACKEND: GAGAL — hasil backend belum berupa hasil dedicated server yang selesai (status='$BACKEND_STATUS' result_source='$BACKEND_SOURCE' verification_status='$BACKEND_VERIFICATION'; diharapkan finished/dedicated_server/verified)." >&2
      catat_kegagalan 1
    elif [ "$BACKEND_VERIFICATION" != "verified" ]; then
      echo "BACA_HASIL_BACKEND: GAGAL — verification_status backend '$BACKEND_VERIFICATION' bukan 'verified' (status='$BACKEND_STATUS'); gerbang verifikasi dua fase belum lolos (match masih pending_verification atau atestasi POST verify belum terjadi/berhasil)." >&2
      catat_kegagalan 1
    elif [ "$HASH_VALID" -ne 1 ]; then
      echo "BACA_HASIL_BACKEND: GAGAL — replay_hash tersimpan backend tidak berformat hex 64 karakter (panjang terbaca: ${#BACKEND_REPLAY_HASH})." >&2
      catat_kegagalan 1
    else
      BACKEND_RESULT_OK=1
      echo "BACA_HASIL_BACKEND: LULUS (match_id=$MATCH_ID status=$BACKEND_STATUS verification_status=$BACKEND_VERIFICATION result_source=$BACKEND_SOURCE winner_id=$BACKEND_WINNER_ID replay_hash_prefix=${BACKEND_REPLAY_HASH:0:12} panjang_replay_hash=${#BACKEND_REPLAY_HASH}; replay_hash penuh tidak dicetak)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 6c: VERIFY_CLI — verifier CLI atas berkas replay persisten
# dengan winner backend dari tahap sebelumnya. Wajib exit 0 VERIFY_OK.
# ---------------------------------------------------------------------------
echo "=== [VERIFY_CLI] Menjalankan verifier CLI atas berkas replay persisten server ==="
VERIFY_CLI_OK=0
VERIFY_HASH_PREFIX=""
VERIFIER_CLI_FILE=""
if [ -f "$ROOT/tests/server/run_verifier_cli.gd" ]; then
  VERIFIER_CLI_FILE="$ROOT/tests/server/run_verifier_cli.gd"
fi
if [ "$BACKEND_RESULT_OK" -ne 1 ]; then
  echo "VERIFY_CLI: SKIPPED — tahap BACA_HASIL_BACKEND belum lulus, jadi VERIFY_WINNER_ID belum tersedia dari backend." >&2
elif [ -z "$VERIFIER_CLI_FILE" ]; then
  echo "VERIFY_CLI: BLOCKED — berkas tests/server/run_verifier_cli.gd belum mendarat (dicari di tests/server/ root repo); verifier tidak dapat dijalankan." >&2
  catat_kegagalan 2
elif [ "$IMPORT_OK" -ne 1 ]; then
  echo "VERIFY_CLI: SKIPPED — tahap GODOT_IMPORT belum lulus, jadi biner Godot tidak tersedia." >&2
elif [ -z "$GODOT_SERVER_TOKEN" ]; then
  echo "VERIFY_CLI: BLOCKED — GODOT_SERVER_TOKEN generate per run tidak tersedia sebagai VERIFY_KEY." >&2
  catat_kegagalan 2
else
  VERIFIER_LOG="$(mktemp /tmp/opencode/orch_verifier.XXXXXX.log)"
  echo "VERIFY_CLI: VERIFY_ALLOW_IN_PROGRESS dicabut dari env — pertandingan orkestrasi harus selesai game over, bukan in-progress."
  if [ "$SIG_ADA" -eq 1 ]; then
    echo "VERIFY_CLI: menjalankan godot --headless --path game --script $VERIFIER_CLI_FILE dengan env REPLAY_FILE=$REPLAY_FILE SIG_FILE=$SIG_FILE_PATH VERIFY_KEY=<token server, tidak dicetak> VERIFY_MATCH_ID=$MATCH_ID VERIFY_WINNER_ID=$BACKEND_WINNER_ID ..."
    env -u VERIFY_ALLOW_IN_PROGRESS REPLAY_FILE="$REPLAY_FILE" SIG_FILE="$SIG_FILE_PATH" VERIFY_KEY="$GODOT_SERVER_TOKEN" VERIFY_MATCH_ID="$MATCH_ID" VERIFY_WINNER_ID="$BACKEND_WINNER_ID" timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" --script "$VERIFIER_CLI_FILE" >"$VERIFIER_LOG" 2>&1
    VERIFIER_RC=$?
  else
    echo "VERIFY_CLI: menjalankan godot --headless --path game --script $VERIFIER_CLI_FILE dengan env REPLAY_FILE=$REPLAY_FILE VERIFY_KEY=<token server, tidak dicetak> VERIFY_MATCH_ID=$MATCH_ID VERIFY_WINNER_ID=$BACKEND_WINNER_ID tanpa SIG_FILE (env SIG_FILE dicabut) ..."
    echo "VERIFY_CLI: BATAS — .sig tidak ditemukan untuk berkas replay ini; verifier berjalan tanpa expected signature sehingga kecocokan tanda tangan server tidak terverifikasi oleh tahap ini."
    env -u SIG_FILE -u VERIFY_ALLOW_IN_PROGRESS REPLAY_FILE="$REPLAY_FILE" VERIFY_KEY="$GODOT_SERVER_TOKEN" VERIFY_MATCH_ID="$MATCH_ID" VERIFY_WINNER_ID="$BACKEND_WINNER_ID" timeout 120 "$GODOT_BIN" --headless --path "$ROOT/game" --script "$VERIFIER_CLI_FILE" >"$VERIFIER_LOG" 2>&1
    VERIFIER_RC=$?
  fi
  tampilkan_log_tersembunyi "$VERIFIER_LOG" "Log verifier CLI"
  echo "VERIFY_CLI_EXIT=$VERIFIER_RC"
  BARIS_VERIFY_OK="$(grep "^VERIFY_OK" "$VERIFIER_LOG" 2>/dev/null | head -n 1)" || BARIS_VERIFY_OK=""
  VERIFY_HASH_PREFIX="$(printf '%s' "$BARIS_VERIFY_OK" | sed -n 's/.*hash_prefix=\([0-9a-fA-F]*\).*/\1/p')"
  VERIFY_HASH_PREFIX="${VERIFY_HASH_PREFIX,,}"
  VERIFY_WINNER_SLOT="$(printf '%s' "$BARIS_VERIFY_OK" | sed -n 's/.*winner=\([0-9]*\).*/\1/p')"
  if [ "$BACKEND_WINNER_ID" = "$PLAYER_A_ID" ]; then
    SLOT_DIHARAPKAN="1"
  else
    SLOT_DIHARAPKAN="2"
  fi
  if [ "$VERIFIER_RC" -ne 0 ] || [ -z "$BARIS_VERIFY_OK" ]; then
    echo "VERIFY_CLI: GAGAL exit=$VERIFIER_RC (penanda VERIFY_OK pada log verifier: $(grep -c "^VERIFY_OK" "$VERIFIER_LOG" 2>/dev/null || true) baris; output verifier ditampilkan apa adanya di atas selain penyembunyian rahasia). Exit 0 tanpa penanda VERIFY_OK tidak diakui sebagai lulus." >&2
    if [ "$VERIFIER_RC" -ne 0 ]; then
      catat_kegagalan "$VERIFIER_RC"
    else
      catat_kegagalan 1
    fi
  elif [ -z "$VERIFY_HASH_PREFIX" ] || [ "$VERIFY_HASH_PREFIX" != "${BACKEND_REPLAY_HASH:0:12}" ]; then
    echo "VERIFY_CLI: GAGAL — prefiks hash pada VERIFY_OK ('${VERIFY_HASH_PREFIX:-kosong}') tidak sama dengan prefiks replay_hash tersimpan backend ('${BACKEND_REPLAY_HASH:0:12}'); berkas replay yang diverifikasi bukan hasil yang tersimpan di backend." >&2
    catat_kegagalan 1
  elif [ -z "$VERIFY_WINNER_SLOT" ] || [ "$VERIFY_WINNER_SLOT" != "$SLOT_DIHARAPKAN" ]; then
    echo "VERIFY_CLI: GAGAL — slot winner pada VERIFY_OK ('${VERIFY_WINNER_SLOT:-kosong}') tidak sesuai pemetaan winner backend $BACKEND_WINNER_ID (diharapkan slot $SLOT_DIHARAPKAN)." >&2
    catat_kegagalan 1
  else
    VERIFY_CLI_OK=1
    if [ "$SIG_BERMAKNA" -eq 1 ]; then
      echo "VERIFY_CLI: LULUS (verifier keluar exit 0 VERIFY_OK dengan SIG_FILE berisi diteruskan; hash_prefix=$VERIFY_HASH_PREFIX cocok replay_hash backend; slot winner=$VERIFY_WINNER_SLOT sesuai winner backend $BACKEND_WINNER_ID)"
    else
      echo "VERIFY_CLI: LULUS TERBATAS — verifier keluar exit 0 VERIFY_OK TANPA expected signature (.sig tidak ada/kosong); batas ini dinyatakan eksplisit: replay-ok internal terverifikasi, kecocokan tanda tangan server BELUM terverifikasi oleh tahap ini. hash_prefix=$VERIFY_HASH_PREFIX cocok replay_hash backend; slot winner=$VERIFY_WINNER_SLOT sesuai winner backend $BACKEND_WINNER_ID."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 6d: VERIFY_BACKEND — gerbang verifikasi dua fase dibuktikan
# pada bacaan AKHIR backend sesudah VERIFY_CLI: GET match pemain A
# wajib finished + verification_status verified + result_source
# dedicated_server, winner_id dan replay_hash sama dengan tahap
# BACA_HASIL_BACKEND, prefiks replay_hash sama dengan hash berkas
# replay persisten server yang diverifikasi VERIFY_CLI pada tahap
# sebelumnya, dan server sudah keluar 0 alami lewat jalur
# exit-after-report pada ORCHESTRATE_SERVER (ORCH_OK; bukan dibunuh
# harness — kill hanya terjadi pada timeout poll di sana).
# ---------------------------------------------------------------------------
echo "=== [VERIFY_BACKEND] Memverifikasi gerbang backend finished+verified sesudah verifier CLI ==="
VERIFY_BACKEND_OK=0
if [ "$VERIFY_CLI_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND: SKIPPED — tahap VERIFY_CLI belum lulus, jadi hash berkas persisten belum terverifikasi untuk dicocokkan." >&2
elif [ "$ORCH_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND: SKIPPED — tahap ORCHESTRATE_SERVER belum lulus (server tidak keluar 0 alami lewat jalur exit-after-report), jadi gerbang backend tidak dinilai." >&2
elif [ "$PYTHON_OK" -ne 1 ]; then
  echo "VERIFY_BACKEND: BLOCKED — python3 tidak tersedia; proof_setup.py match-result tidak dapat dijalankan untuk bacaan akhir." >&2
  catat_kegagalan 2
elif [ ! -f "$PROOF_SETUP" ]; then
  echo "VERIFY_BACKEND: BLOCKED — berkas $PROOF_SETUP tidak ditemukan." >&2
  catat_kegagalan 2
else
  echo "VERIFY_BACKEND: menjalankan python3 tools/proof_setup.py match-result sekali lagi untuk bacaan akhir GET /players/{A}/matches (token A dari berkas token sementara 0600, tidak lewat argumen CLI/env runner dan tidak dicetak; replay_hash penuh hanya ditangkap lalu dibuang sesudah diurai) ..."
  VB_JSON="$(python3 "$PROOF_SETUP" match-result --base-url "http://127.0.0.1:$API_PORT" --match-id "$MATCH_ID" --tokens-file "$TOKENS_FILE")"
  VB_RC=$?
  if [ "$VB_RC" -ne 0 ]; then
    echo "VERIFY_BACKEND: GAGAL exit=$VB_RC pada bacaan akhir hasil backend (diagnostik proof_setup ditampilkan apa adanya di atas)." >&2
    catat_kegagalan "$VB_RC"
  else
    VB_PARSED="$(printf '%s' "$VB_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); w=d.get("winner_id"); print("%s\t%s\t%s\t%s\t%s" % ("" if w is None else w, d.get("replay_hash") or "", d.get("status") or "", d.get("result_source") or "", d.get("verification_status") or ""))' 2>/dev/null)" || VB_PARSED=""
    unset VB_JSON
    VB_WINNER="$(printf '%s' "$VB_PARSED" | cut -f1)"
    VB_HASH="$(printf '%s' "$VB_PARSED" | cut -f2)"
    VB_STATUS="$(printf '%s' "$VB_PARSED" | cut -f3)"
    VB_SOURCE="$(printf '%s' "$VB_PARSED" | cut -f4)"
    VB_VERIFIKASI="$(printf '%s' "$VB_PARSED" | cut -f5)"
    VB_HASH="${VB_HASH,,}"
    if [ "$VB_STATUS" != "finished" ]; then
      echo "VERIFY_BACKEND: GAGAL — status akhir '$VB_STATUS' bukan 'finished' (verification_status='$VB_VERIFIKASI'); match belum lolos gerbang verifikasi dua fase." >&2
      catat_kegagalan 1
    elif [ "$VB_VERIFIKASI" != "verified" ]; then
      echo "VERIFY_BACKEND: GAGAL — verification_status akhir '$VB_VERIFIKASI' bukan 'verified'; atestasi verify oleh server (verify-after-report) belum terjadi/berhasil pada run ini." >&2
      catat_kegagalan 1
    elif [ "$VB_SOURCE" != "dedicated_server" ]; then
      echo "VERIFY_BACKEND: GAGAL — result_source akhir '$VB_SOURCE' bukan 'dedicated_server'." >&2
      catat_kegagalan 1
    elif [ -z "$VB_WINNER" ] || [ "$VB_WINNER" != "$BACKEND_WINNER_ID" ]; then
      echo "VERIFY_BACKEND: GAGAL — winner_id bacaan akhir ('$VB_WINNER') tidak sama dengan winner backend tahap BACA_HASIL_BACKEND ('$BACKEND_WINNER_ID')." >&2
      catat_kegagalan 1
    elif [ "$VB_HASH" != "$BACKEND_REPLAY_HASH" ]; then
      echo "VERIFY_BACKEND: GAGAL — replay_hash bacaan akhir (prefiks ${VB_HASH:0:12}) tidak sama dengan replay_hash tahap BACA_HASIL_BACKEND (prefiks ${BACKEND_REPLAY_HASH:0:12})." >&2
      catat_kegagalan 1
    elif [ -z "$VERIFY_HASH_PREFIX" ] || [ "$VERIFY_HASH_PREFIX" != "${VB_HASH:0:12}" ]; then
      echo "VERIFY_BACKEND: GAGAL — prefiks hash berkas replay persisten yang diverifikasi VERIFY_CLI ('${VERIFY_HASH_PREFIX:-kosong}') tidak cocok dengan replay_hash akhir backend (prefiks ${VB_HASH:0:12}); berkas yang diverifikasi bukan hasil tersimpan yang terverifikasi." >&2
      catat_kegagalan 1
    else
      VERIFY_BACKEND_OK=1
      echo "VERIFY_BACKEND: LULUS (GET match A: status=finished verification_status=verified result_source=dedicated_server winner_id=$VB_WINNER replay_hash_prefix=${VB_HASH:0:12} cocok hash berkas persisten yang diverifikasi VERIFY_CLI dan hash tersimpan tahap BACA_HASIL_BACKEND; server keluar 0 alami lewat jalur exit-after-report pada tahap ORCHESTRATE_SERVER, bukan dibunuh harness)"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Ringkasan jujur + batas yang dinyatakan eksplisit. Exit akhir =
# kegagalan pertama yang tercatat di atas.
# ---------------------------------------------------------------------------
RUN_END_EPOCH="$(date +%s)"
RUN_END_LABEL="$(date '+%Y-%m-%d %H:%M:%S %Z')"
RUN_DURASI=$((RUN_END_EPOCH - RUN_START_EPOCH))
if [ "$RUN_DURASI" -lt 0 ]; then
  RUN_DURASI=0
fi
echo "=== Ringkasan tahap bukti orkestrasi ==="
echo "GODOT_IMPORT=$IMPORT_OK API_STACK=$API_OK SETUP_MATCH=$SETUP_OK BUAT_ASSIGNMENT=$ASSIGN_OK DETEKSI_OPENCUE_SELFPLAY=$SELFPLAY_OK DETEKSI_EXIT_AFTER_REPORT=$EXIT_AFTER_REPORT_OK DETEKSI_MATCH_DEADLINE=$MATCH_DEADLINE_OK DETEKSI_REPLAY_DIR=$REPLAY_DIR_CODE_OK DETEKSI_REPORT_DONE=$REPORT_DONE_CODE_OK DETEKSI_VERIFY_AFTER_REPORT=$VERIFY_AFTER_REPORT_OK DETEKSI_INSTANCE_ID=$INSTANCE_ID_OK DETEKSI_GERBANG_VERIFY_BACKEND=$BACKEND_VERIFY_GATE_OK ORCHESTRATE_SERVER=$ORCH_OK FIND_REPLAY=$REPLAY_OK BACA_HASIL_BACKEND=$BACKEND_RESULT_OK VERIFY_CLI=$VERIFY_CLI_OK VERIFY_BACKEND=$VERIFY_BACKEND_OK"
echo "Waktu run: mulai $RUN_START_LABEL selesai $RUN_END_LABEL durasi_total≈${RUN_DURASI} detik."
echo "KETERBATASAN DAN ADAPTASI PADA RUN INI (dinyatakan eksplisit):"
if [ "$SELFPLAY_OK" -eq 1 ]; then
  echo "- OPENCUE_SELFPLAY dibaca server_main.gd pada checkpoint ini dan disetel ke 1 pada tahap ORCHESTRATE_SERVER; hasil tahap itu di atas adalah bukti pada run ini."
else
  echo "- OPENCUE_SELFPLAY TIDAK dibaca server_main.gd pada checkpoint ini (bukti grep pada tahap ORCHESTRATE_SERVER); dedicated server SENGAJA tidak diluncurkan dan bukti pertandingan orkestrasi BELUM dicakup run ini selain pernyataan BLOCKED tersebut. Exit akhir karena blokir ini adalah 2 bila tidak ada kegagalan yang lebih dulu tercatat."
fi
if [ "$VERIFY_AFTER_REPORT_OK" -eq 1 ]; then
  echo "- OPENCUE_VERIFY_AFTER_REPORT dibaca server_main.gd pada checkpoint ini dan disetel ke 1 pada tahap ORCHESTRATE_SERVER; atestasi verify sesudah laporan adalah bagian jalur exit-after-report yang dibuktikan run ini (bila tahap itu lulus)."
else
  echo "- OPENCUE_VERIFY_AFTER_REPORT TIDAK dibaca server_main.gd pada checkpoint ini (bukti grep pada tahap ORCHESTRATE_SERVER); tahap terkait dinyatakan BLOCKED dan gerbang finished+verified BELUM dicakup run ini selain pernyataan BLOCKED tersebut."
fi
if [ "$INSTANCE_ID_OK" -eq 1 ]; then
  echo "- OPENCUE_INSTANCE_ID dibaca server_main.gd pada checkpoint ini dan disetel ke orchestrator-1 untuk proses server run ini."
else
  echo "- OPENCUE_INSTANCE_ID TIDAK dibaca server_main.gd pada checkpoint ini (bukti grep pada tahap ORCHESTRATE_SERVER); env tidak disuntikkan dan identitas instance atestasi tidak diklaim dari run ini."
fi
echo "- Atestasi gerbang verifikasi pada sprint ini dilakukan proses producer yang sama (self-attestation oleh server yang melaporkan, sesudah verifikasi lokal replay-nya sendiri); run ini membuktikan backend menyelesaikan match hanya sesudah atestasi itu (finished+verified pada VERIFY_BACKEND), bukan verifikasi independen pihak ketiga. Pemeriksaan independen pada run ini tetap verifier CLI (VERIFY_CLI) atas berkas persisten."
echo "- Mode selfplay memainkan kedua sisi oleh planner yang sama di satu proses server — bukan pertandingan dua klien jaringan; run ini tidak membuktikan jalur join token assignment/RPC klien sungguhan."
echo "- Backend tetap tidak memverifikasi isi replay terhadap berkasnya; pemeriksaan isi pada run ini adalah verifier CLI (VERIFY_CLI) sebagai tahap terpisah sesudah winner/hash dibaca dari backend."
echo "- Direktori replay $REPLAY_DIR ditinggalkan untuk pemeriksaan; token dan log sementara dihapus trap CLEANUP."
echo "- Tidak ada klaim performa yang diukur pada run ini."

echo "=== Uji bukti orkestrasi selesai (exit akhir = kegagalan pertama: $FINAL_EXIT) ==="
exit "$FINAL_EXIT"
