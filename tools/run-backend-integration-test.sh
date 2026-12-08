#!/usr/bin/env bash
# Uji integrasi backend OpenCue (Phase 6) secara nyata, per tahap:
#   1. GODOT_IMPORT : cari biner Godot (pola tools/run-loopback-test.sh),
#      lalu import headless proyek game/ (wajib sebelum probe GDScript).
#   2. DATABASE     : dari backend/, dengan COMPOSE_PROJECT_NAME=opencue_phase6
#      (network menjadi opencue_phase6_default) naikkan hanya postgres+redis:
#        docker compose up -d postgres redis
#      lalu tunggu postgres sehat via loop pg_isready
#      (docker compose exec -T postgres pg_isready, maks ~60 detik).
#      Nama layanan/port/kredensial dibaca dari docker-compose.yml aktual
#      dan dilaporkan; kata sandi TIDAK PERNAH dicetak oleh skrip ini.
#   3. GO_TEST      : uji Go terhadap Postgres dari dalam network compose:
#        docker run --rm --network opencue_phase6_default \
#          -v "$PWD/backend:/src" -w /src \
#          -e TEST_DATABASE_URL=<url ke host postgres, port internal 5432> \
#          golang:1.22-alpine go test ./...
#      Bila tidak ada berkas *_test.go, tahap ini dilaporkan BLOCKED
#      (go test tetap dijalankan apa adanya untuk kompilasi, tetapi
#      selesai tanpa uji integrasi tidak dinyatakan sebagai lulus).
#   4. API_HEALTH   : docker compose up -d --build api (proyek sama),
#      lalu tunggu GET http://127.0.0.1:<port api dari compose>/healthz
#      membalas 200 (loop curl maks ~60 detik). Bila port host default
#      compose sudah dipakai proses lain di host dan API_PORT tidak
#      diset pemanggil, port host bebas mulai 18080 dipilih melalui
#      variabel API_PORT compose dan dilaporkan pada output.
#   5. INTERNAL_AUTH: sesudah API_HEALTH lulus, POST \
#        http://127.0.0.1:<port api>/internal/matches/999999/result \
#        TANPA header token apa pun — termasuk tanpa header
#        X-Server-Token yang dipakai endpoint internal (nilai
#        env GODOT_SERVER_TOKEN pada layanan api). Skrip ini tidak
#        membaca, tidak menyimpan, dan tidak pernah mencetak nilai
#        token tersebut; request memang sengaja dikirim tanpa
#        token yang benar.
#        Tahap ini LULUS hanya bila status HTTP 401 atau 503.
#        Status 200 -> GAGAL; status 404 -> BLOCKED (endpoint internal
#        belum terdaftar/terimplementasi di backend yang diuji,
#        bukan lulus); status lain/tanpa balasan -> GAGAL.
#        PROBE hanya dijalankan bila tahap ini lulus kriteria ini.
#   6. PROBE        : OPENCUE_BACKEND_URL=http://127.0.0.1:<port api> \
#        timeout 180 godot --headless --path game \
#        <tests/backend/probe_backend_client.tscn absolut dari root repo>
#      Exit probe diteruskan. Scene yang belum ada dilaporkan BLOCKED.
#   7. CLEANUP      : trap EXIT selalu menjalankan
#        docker compose down -v   (proyek yang sama)
#      hanya bila stack memang dimulai oleh skrip ini.
#
# Output per tahap: DATABASE, GO_TEST, API_HEALTH, INTERNAL_AUTH, PROBE
# (plus GODOT_IMPORT dan CLEANUP). Exit code akhir adalah kegagalan
# pertama yang terjadi
# (kegagalan prasyarat/BLOCKED bernilai 2, mengikuti konvensi runner loopback;
# kegagalan perintah pada tahapnya diteruskan apa adanya).
# Semua pesan skrip berbahasa Indonesia.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
BACKEND_DIR="$ROOT/backend"
COMPOSE_FILE="$BACKEND_DIR/docker-compose.yml"
COMPOSE_PROJECT_NAME="opencue_phase6"
export COMPOSE_PROJECT_NAME
COMPOSE_NETWORK="${COMPOSE_PROJECT_NAME}_default"

FINAL_EXIT=0
STACK_STARTED=0

catat_kegagalan() {
  # Memakai argumen exit code kegagalan pertama; kegagalan berikutnya
  # tidak menimpa exit code akhir.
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
  exit "$rc"
}
trap cleanup EXIT

echo "=== Uji integrasi backend OpenCue (proyek compose $COMPOSE_PROJECT_NAME, network $COMPOSE_NETWORK) ==="

# ---------------------------------------------------------------------------
# Prasyarat umum: docker + compose. Kegagalan di sini membuat tahap
# DATABASE/GO_TEST/API_HEALTH tidak dapat jalan (dilaporkan per tahap),
# sedangkan GODOT_IMPORT tetap diperiksa sendiri di tahapnya.
# ---------------------------------------------------------------------------
DOCKER_OK=1
if ! command -v docker >/dev/null 2>&1; then
  echo "PRASYARAT: BLOCKED — biner docker tidak ditemukan; tahap DATABASE, GO_TEST, dan API_HEALTH tidak dapat dijalankan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
elif ! (cd "$BACKEND_DIR" 2>/dev/null && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose version >/dev/null 2>&1); then
  echo "PRASYARAT: BLOCKED — 'docker compose' tidak dapat dijalankan dari folder backend/; tahap DATABASE, GO_TEST, dan API_HEALTH tidak dapat dijalankan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
fi
if [ ! -f "$COMPOSE_FILE" ]; then
  echo "PRASYARAT: BLOCKED — berkas $COMPOSE_FILE tidak ditemukan." >&2
  DOCKER_OK=0
  catat_kegagalan 2
fi

# ---------------------------------------------------------------------------
# Pembacaan nilai dari docker-compose.yml aktual.
# Nilai diambil berurutan dari: variabel lingkungan yang sudah ter-set
# (yang memang dipakai compose untuk interpolasi), default dalam bentuk
# ${VAR:-default} pada compose, lalu cadangan terakhir dari compose awal
# Phase 6. Kata sandi hanya dipakai untuk menyusun URL di memori dan
# TIDAK PERNAH dicetak.
# ---------------------------------------------------------------------------
ambil_nilai_compose() {
  local nama="$1" cadangan="$2" nilai=""
  if [ -n "${!nama:-}" ]; then
    printf '%s' "${!nama}"
    return
  fi
  if [ -f "$COMPOSE_FILE" ]; then
    nilai="$(grep -Eo "\\$\\{${nama}:[^}]+\\}" "$COMPOSE_FILE" 2>/dev/null | head -n 1 | sed -E 's/^.*:-//; s/\}$//')"
  fi
  if [ -n "$nilai" ]; then
    printf '%s' "$nilai"
  else
    printf '%s' "$cadangan"
  fi
}

url_encode() {
  # Persentase-encode ASCII untuk bagian user/password/db pada URL.
  local s="$1" i c hex out=""
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      [A-Za-z0-9._~-]) out+="$c" ;;
      *)
        printf -v hex '%%%02X' "'$c"
        out+="$hex"
        ;;
    esac
  done
  printf '%s' "$out"
}

POSTGRES_DB="$(ambil_nilai_compose POSTGRES_DB opencue)"
POSTGRES_USER="$(ambil_nilai_compose POSTGRES_USER opencue)"
POSTGRES_PASSWORD="$(ambil_nilai_compose POSTGRES_PASSWORD opencue_local_only_change_me)"
POSTGRES_PORT_HOST="$(ambil_nilai_compose POSTGRES_PORT 5432)"
API_PORT_EKSPLISIT=0
if [ -n "${API_PORT:-}" ]; then
  API_PORT_EKSPLISIT=1
fi
API_PORT="$(ambil_nilai_compose API_PORT 8080)"
case "$API_PORT" in
  ''|*[!0-9]*)
    echo "PRASYARAT: BLOCKED — port api dari compose tidak valid: '$API_PORT'." >&2
    API_PORT=8080
    catat_kegagalan 2
    ;;
esac

# Adaptasi port host api: compose memakai ${API_PORT:-8080}. Bila port
# default dari compose sudah dipakai proses lain di host (terdeteksi
# sebelum stack dinaikkan; API_PORT eksplisit dari pemanggil selalu
# dihormati), pilih port host bebas pertama mulai 18080 dan export
# sebagai API_PORT agar interpolasi compose memakainya. Port yang
# dipakai dilaporkan pada baris konfigurasi terdeteksi di bawah.
if [ "$API_PORT_EKSPLISIT" -eq 0 ] && [ "$DOCKER_OK" -eq 1 ]; then
  if (exec 3<>"/dev/tcp/127.0.0.1/$API_PORT") 2>/dev/null; then
    echo "API_PORT: port host default compose $API_PORT sudah digunakan proses lain di host; mencari port host bebas mulai 18080 ..."
    API_PORT_PILIHAN=""
    for kandidat_port in $(seq 18080 18179); do
      if ! (exec 3<>"/dev/tcp/127.0.0.1/$kandidat_port") 2>/dev/null; then
        API_PORT_PILIHAN="$kandidat_port"
        break
      fi
    done
    if [ -n "$API_PORT_PILIHAN" ]; then
      echo "API_PORT: memakai port host $API_PORT_PILIHAN (melalui variabel lingkungan API_PORT pada compose) menggantikan port default $API_PORT yang sudah terpakai."
      API_PORT="$API_PORT_PILIHAN"
      export API_PORT
    else
      echo "API_PORT: BLOCKED — tidak ditemukan port host bebas pada rentang 18080-18179." >&2
      catat_kegagalan 2
    fi
  fi
fi

# Deteksi nama layanan dari compose aktual (gagal -> cadangan nama awal).
POSTGRES_SERVICE="postgres"
REDIS_SERVICE="redis"
API_SERVICE="api"
if [ "$DOCKER_OK" -eq 1 ]; then
  SERVICES_TERP=""
  SERVICES_TERP="$(cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose config --services 2>/dev/null)" || SERVICES_TERP=""
  if [ -n "$SERVICES_TERP" ]; then
    for kandidat in postgres postgresql db database; do
      if printf '%s\n' "$SERVICES_TERP" | grep -qx "$kandidat"; then
        POSTGRES_SERVICE="$kandidat"; break
      fi
    done
    REDIS_SERVICE=""
    for kandidat in redis cache; do
      if printf '%s\n' "$SERVICES_TERP" | grep -qx "$kandidat"; then
        REDIS_SERVICE="$kandidat"; break
      fi
    done
    for kandidat in api backend server app; do
      if printf '%s\n' "$SERVICES_TERP" | grep -qx "$kandidat"; then
        API_SERVICE="$kandidat"; break
      fi
    done
  fi
fi
echo "Konfigurasi terdeteksi dari compose aktual: layanan postgres=$POSTGRES_SERVICE redis=${REDIS_SERVICE:-<tidak ada>} api=$API_SERVICE; port host api=$API_PORT (postgres=$POSTGRES_PORT_HOST, hanya informasi); database=$POSTGRES_DB user=$POSTGRES_USER host-internal=$POSTGRES_SERVICE:5432."

# ---------------------------------------------------------------------------
# Tahap 1: GODOT_IMPORT — pola pencarian sama seperti run-loopback-test.sh,
# lalu import headless proyek (wajib sebelum probe GDScript).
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
  echo "GODOT_IMPORT: biner dipakai: $GODOT_BIN"
  if GODOT_SILENCE_ROOT_WARNING=1 "$GODOT_BIN" --headless --path "$ROOT/game" --import --quit >/dev/null 2>&1; then
    IMPORT_OK=1
    echo "GODOT_IMPORT: LULUS (import headless proyek game/ selesai)"
  else
    echo "GODOT_IMPORT: GAGAL — import headless proyek game/ gagal; probe GDScript tidak dapat dijalankan secara sah." >&2
    catat_kegagalan 2
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 2: DATABASE — naikkan postgres+redis, tunggu pg_isready.
# ---------------------------------------------------------------------------
echo "=== [DATABASE] Menaikkan postgres${REDIS_SERVICE:+ dan $REDIS_SERVICE} dan menunggu postgres sehat ==="
DATABASE_OK=0
if [ "$DOCKER_OK" -ne 1 ]; then
  echo "DATABASE: SKIPPED — prasyarat docker/compose tidak terpenuhi (lihat PRASYARAT di atas)." >&2
elif [ ! -f "$COMPOSE_FILE" ]; then
  echo "DATABASE: BLOCKED — docker-compose.yml tidak ditemukan." >&2
  catat_kegagalan 2
else
  UP_SERVICES=("$POSTGRES_SERVICE")
  if [ -n "$REDIS_SERVICE" ]; then
    UP_SERVICES+=("$REDIS_SERVICE")
    echo "DATABASE: menjalankan docker compose up -d $POSTGRES_SERVICE $REDIS_SERVICE ..."
  else
    echo "DATABASE: layanan redis/cache tidak ada di compose aktual; hanya postgres yang dinaikkan. Menjalankan docker compose up -d $POSTGRES_SERVICE ..."
  fi
  # Stack dianggap dimulai skrip ini sejak perintah up dijalankan, agar
  # trap cleanup membersihkan juga bila up berhenti di tengah.
  STACK_STARTED=1
  (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose up -d "${UP_SERVICES[@]}")
  UP_RC=$?
  if [ "$UP_RC" -ne 0 ]; then
    echo "DATABASE: GAGAL — docker compose up -d ${UP_SERVICES[*]} keluar dengan exit=$UP_RC." >&2
    catat_kegagalan "$UP_RC"
  else
    echo "DATABASE: menunggu pg_isready pada layanan $POSTGRES_SERVICE (maks ~60 detik) ..."
    SEHAT=""
    for _ in $(seq 1 60); do
      if (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose exec -T "$POSTGRES_SERVICE" pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1); then
        SEHAT="ya"
        break
      fi
      sleep 1
    done
    if [ -n "$SEHAT" ]; then
      DATABASE_OK=1
      echo "DATABASE: LULUS (postgres menerima koneksi; pg_isready berhasil untuk database $POSTGRES_DB)"
    else
      echo "DATABASE: GAGAL — pg_isready tidak berhasil dalam ~60 detik pada layanan $POSTGRES_SERVICE." >&2
      (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose ps "$POSTGRES_SERVICE" >&2) || true
      catat_kegagalan 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 3: GO_TEST — go test di dalam golang:1.22-alpine pada network
# compose, terhadap Postgres melalui TEST_DATABASE_URL. URL disusun dari
# nilai compose di atas dengan host internal layanan postgres dan port
# internal 5432; nilainya tidak dicetak (mengandung kata sandi).
# DATABASE_URL yang sama ikut diteruskan sebagai alias agar paket yang
# membaca nama variabel tersebut juga menerima URL yang sama.
# ---------------------------------------------------------------------------
echo "=== [GO_TEST] Menjalankan go test ./... terhadap Postgres di network compose ==="
if [ "$DATABASE_OK" -ne 1 ]; then
  echo "GO_TEST: SKIPPED — tahap DATABASE belum lulus, jadi uji integrasi Postgres tidak dapat dijalankan." >&2
else
  TEST_DATABASE_URL="postgres://$(url_encode "$POSTGRES_USER"):$(url_encode "$POSTGRES_PASSWORD")@${POSTGRES_SERVICE}:5432/$(url_encode "$POSTGRES_DB")?sslmode=disable"
  JUMLAH_TEST="$(find "$BACKEND_DIR" -type f -name '*_test.go' 2>/dev/null | wc -l)"
  JUMLAH_TEST="$(printf '%s' "$JUMLAH_TEST" | tr -d ' ')"
  echo "GO_TEST: ditemukan $JUMLAH_TEST berkas *_test.go di backend/. TEST_DATABASE_URL memakai host $POSTGRES_SERVICE:5432 (nilai URL tidak dicetak)."
  echo "GO_TEST: menjalankan docker run --rm --network $COMPOSE_NETWORK -v \"\$PWD/backend:/src\" -w /src golang:1.22-alpine go test ./... ..."
  docker run --rm --network "$COMPOSE_NETWORK" -v "$PWD/backend:/src" -w /src -e TEST_DATABASE_URL="$TEST_DATABASE_URL" -e DATABASE_URL="$TEST_DATABASE_URL" golang:1.22-alpine go test ./...
  GO_TEST_RC=$?
  if [ "$GO_TEST_RC" -ne 0 ]; then
    echo "GO_TEST: GAGAL exit=$GO_TEST_RC (output go test ditampilkan apa adanya di atas)" >&2
    catat_kegagalan "$GO_TEST_RC"
  elif [ "$JUMLAH_TEST" -eq 0 ]; then
    echo "GO_TEST: BLOCKED — tidak ada berkas *_test.go di backend/; go test ./... selesai tanpa uji integrasi, sehingga tahap ini tidak dinyatakan lulus." >&2
    catat_kegagalan 2
  else
    echo "GO_TEST: LULUS (go test ./... keluar dengan exit 0; TEST_DATABASE_URL dan DATABASE_URL diteruskan ke kontainer uji)"
  fi
  unset TEST_DATABASE_URL
fi

# ---------------------------------------------------------------------------
# Tahap 4: API_HEALTH — bangun & jalankan api, tunggu GET /healthz == 200.
# ---------------------------------------------------------------------------
echo "=== [API_HEALTH] Membangun dan menjalankan api, lalu menunggu GET /healthz == 200 ==="
API_OK=0
if [ "$DATABASE_OK" -ne 1 ]; then
  echo "API_HEALTH: SKIPPED — tahap DATABASE belum lulus, jadi api tidak dinaikkan oleh skrip ini." >&2
else
  echo "API_HEALTH: menjalankan docker compose up -d --build $API_SERVICE (port host dari compose: $API_PORT) ..."
  (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose up -d --build "$API_SERVICE")
  API_UP_RC=$?
  if [ "$API_UP_RC" -ne 0 ]; then
    echo "API_HEALTH: GAGAL — docker compose up -d --build $API_SERVICE keluar dengan exit=$API_UP_RC." >&2
    catat_kegagalan "$API_UP_RC"
  else
    echo "API_HEALTH: menunggu GET http://127.0.0.1:$API_PORT/healthz membalas 200 (maks ~60 detik) ..."
    KODE_HTTP=""
    for _ in $(seq 1 60); do
      KODE_HTTP="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$API_PORT/healthz" 2>/dev/null)" || KODE_HTTP=""
      if [ "$KODE_HTTP" = "200" ]; then
        break
      fi
      sleep 1
    done
    if [ "$KODE_HTTP" = "200" ]; then
      API_OK=1
      echo "API_HEALTH: LULUS (GET http://127.0.0.1:$API_PORT/healthz -> 200)"
      ISI_BALASAN="$(curl -s --max-time 2 "http://127.0.0.1:$API_PORT/healthz" 2>/dev/null)" || ISI_BALASAN=""
      if [ -n "$ISI_BALASAN" ]; then
        echo "API_HEALTH: isi balasan /healthz: $ISI_BALASAN"
      fi
    else
      echo "API_HEALTH: GAGAL — GET /healthz tidak membalas 200 dalam ~60 detik (kode terakhir: '${KODE_HTTP:-tidak ada balasan}')." >&2
      # Sengaja hanya menampilkan status compose, bukan log layanan, agar
      # output skrip ini tidak berisiko membocorkan kredensial dari log.
      (cd "$BACKEND_DIR" && COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT_NAME" docker compose ps >&2) || true
      catat_kegagalan 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Tahap 5: INTERNAL_AUTH — endpoint internal server-to-server tidak boleh
# dapat diakses tanpa token server yang benar. Request di bawah sengaja
# dikirim TANPA header token apa pun (tanpa Authorization dan tanpa
# header X-Server-Token): skrip ini tidak tahu token server Compose
# (env GODOT_SERVER_TOKEN pada layanan api), tidak membaca variabel
# token itu, dan tidak pernah mencetaknya — nilai token tidak pernah
# masuk ke skrip ini sama sekali.
# Id 999999 hanya contoh; hasil yang diharapkan adalah penolakan di
# gerbang auth (401) atau token belum terkonfigurasi (503), BUKAN
# keberhasilan (200) dan bukan tidak-terdaftar (404). PROBE hanya
# diteruskan bila tahap ini lulus (401/503); 404 dilaporkan BLOCKED
# secara eksplisit (domain internal belum mendarat pada backend yang
# diuji), status 200/lainnya dilaporkan GAGAL. Isi balasan sengaja
# dibuang agar tidak ada risiko membocorkan data lewat log skrip.
# ---------------------------------------------------------------------------
echo "=== [INTERNAL_AUTH] POST /internal/matches/999999/result tanpa header token (harap 401/503) ==="
INTERNAL_AUTH_OK=0
if [ "$API_OK" -ne 1 ]; then
  echo "INTERNAL_AUTH: SKIPPED — tahap API_HEALTH belum lulus, jadi api belum terbukti sehat untuk diuji gerbang internalnya." >&2
elif ! command -v curl >/dev/null 2>&1; then
  echo "INTERNAL_AUTH: BLOCKED — biner curl tidak ditemukan; gerbang internal tidak dapat diuji dan tidak dinyatakan lulus." >&2
  catat_kegagalan 2
else
  echo "INTERNAL_AUTH: mengirim POST http://127.0.0.1:$API_PORT/internal/matches/999999/result tanpa header token apa pun ..."
  KODE_INTERNAL="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -X POST -H 'Content-Type: application/json' --data '{}' "http://127.0.0.1:$API_PORT/internal/matches/999999/result" 2>/dev/null)" || KODE_INTERNAL=""
  case "$KODE_INTERNAL" in
    401|503)
      INTERNAL_AUTH_OK=1
      echo "INTERNAL_AUTH: LULUS (POST tanpa token ditolak dengan status HTTP $KODE_INTERNAL)"
      ;;
    200)
      echo "INTERNAL_AUTH: GAGAL — POST /internal/matches/999999/result tanpa token membalas 200; endpoint internal dapat ditembus tanpa autentikasi server." >&2
      catat_kegagalan 1
      ;;
    404)
      echo "INTERNAL_AUTH: BLOCKED — POST /internal/matches/999999/result membalas 404; endpoint internal belum terdaftar/terimplementasi pada backend yang sedang diuji (domain internal/friends belum mendarat), sehingga tahap ini TIDAK dinyatakan lulus." >&2
      catat_kegagalan 2
      ;;
    *)
      echo "INTERNAL_AUTH: GAGAL — POST /internal/matches/999999/result tanpa token membalas status '${KODE_INTERNAL:-tidak ada balasan}', bukan 401/503 yang diharapkan." >&2
      catat_kegagalan 1
      ;;
  esac
fi

# ---------------------------------------------------------------------------
# Tahap 6: PROBE — probe GDScript backend terhadap api yang sedang jalan.
# Lokasi mengikuti kesepakatan probe server: scene di tests/backend/ root
# repo dijalankan sebagai path berkas absolut; bila scene berada di dalam
# proyek game/, bentuk res://-nya dipakai.
# ---------------------------------------------------------------------------
echo "=== [PROBE] Menjalankan probe GDScript backend ==="
if [ "$IMPORT_OK" -ne 1 ]; then
  echo "PROBE: SKIPPED — tahap GODOT_IMPORT belum lulus (biner/import Godot tidak tersedia)." >&2
elif [ "$DATABASE_OK" -ne 1 ]; then
  echo "PROBE: SKIPPED — tahap DATABASE belum lulus." >&2
elif [ "$API_OK" -ne 1 ]; then
  echo "PROBE: SKIPPED — tahap API_HEALTH belum lulus, jadi probe tidak dijalankan terhadap api yang belum terbukti sehat." >&2
elif [ "$INTERNAL_AUTH_OK" -ne 1 ]; then
  echo "PROBE: SKIPPED — tahap INTERNAL_AUTH belum lulus (harap 401/503 tanpa token), jadi probe tidak diteruskan." >&2
else
  PROBE_SCENE=""
  if [ -f "$ROOT/game/tests/backend/probe_backend_client.tscn" ]; then
    PROBE_SCENE="res://tests/backend/probe_backend_client.tscn"
  elif [ -f "$ROOT/tests/backend/probe_backend_client.tscn" ]; then
    PROBE_SCENE="$ROOT/tests/backend/probe_backend_client.tscn"
  fi
  if [ -z "$PROBE_SCENE" ]; then
    echo "PROBE: BLOCKED — scene probe_backend_client.tscn belum ditemukan (dicari di tests/backend/ root repo dan game/tests/backend/). Probe tidak dijalankan; ini bukan kegagalan probe." >&2
    if [ -f "$ROOT/tests/backend/probe_backend_client.gd" ]; then
      echo "PROBE: BLOCKED — berkas probe_backend_client.gd ada di tests/backend/, tetapi scene .tscn-nya belum ada sehingga probe belum dapat dijalankan." >&2
    fi
    catat_kegagalan 2
  else
    echo "PROBE: menjalankan OPENCUE_BACKEND_URL=http://127.0.0.1:$API_PORT timeout 180 godot --headless --path game $PROBE_SCENE ..."
    OPENCUE_BACKEND_URL="http://127.0.0.1:$API_PORT" timeout 180 "$GODOT_BIN" --headless --path "$ROOT/game" "$PROBE_SCENE"
    PROBE_RC=$?
    echo "PROBE_EXIT=$PROBE_RC"
    if [ "$PROBE_RC" -ne 0 ]; then
      echo "PROBE: GAGAL exit=$PROBE_RC (output probe ditampilkan apa adanya di atas)" >&2
      catat_kegagalan "$PROBE_RC"
    else
      echo "PROBE: LULUS (probe keluar dengan exit 0)"
    fi
  fi
fi

echo "=== Uji integrasi backend selesai (exit akhir = kegagalan pertama: $FINAL_EXIT) ==="
exit "$FINAL_EXIT"
