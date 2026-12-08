#!/usr/bin/env python3
# Pembantu penyiapan uji pembuktian server-ke-backend OpenCue.
#
# Subcommand `setup` melakukan rantai setup match sungguhan terhadap
# backend yang sedang hidup, memakai hanya pustaka standar Python:
#   1. mendaftarkan dua pemain unik (suffix acak secrets.token_hex(4)),
#   2. kedua pemain POST /api/v1/matchmaking/queue mode "ranked",
#   3. polling GET /api/v1/matchmaking/status sampai keduanya matched
#      dengan match_id yang sama persis.
#
# Kontrak keluaran (dikunci runner tools/run-server-proof-test.sh):
#   - stdout HANYA satu baris JSON {"match_id": ..., "player_a_id": ...,
#     "player_b_id": ...} — token dan kata sandi TIDAK PERNAH dicetak;
#     semua diagnostik berbahasa Indonesia ke stderr.
#   - token kedua pemain disimpan setup ke berkas sementara lokal
#     (default /tmp/opencode/proof_tokens.json, mode 0600) agar runner
#     dapat memverifikasi akhir memakai token pemain A tanpa mencetaknya.
#     Berkas itu dihapus trap cleanup runner.
#   - exit bukan-nol bila penyiapan gagal pada langkah apa pun.
#
# Subcommand `assignment` / `assignment-b` (rantai match-binding):
#   - token autentikasi pemain A/B dibaca SENDIRI oleh skrip ini dari
#     berkas token sementara yang sama (bukan argumen CLI, agar tidak
#     tampil di daftar proses), lalu:
#       assignment   -> POST /api/v1/matches/{id}/assignment sebagai A
#       assignment-b -> GET  /api/v1/matches/{id}/assignment sebagai B
#   - `assignment` mencetak HANYA JSON {match_id, player1_id,
#     player2_id, join_token_a} ke stdout; bila backend mengembalikan
#     token B pada panggilan A, token B itu DIBUANG (tidak dicetak,
#     tidak disimpan). `assignment-b` mencetak JSON ids + join_token_b
#     yang hanya dimaksudkan ditangkap variabel runner (tidak pernah
#     di-echo runner ke log).
#   - Kedua join_token juga digabung ke berkas token sementara yang
#     sama (0600) sebagai join_token_a / join_token_b agar runner
#     dapat menyuplainya sebagai env OPENCUE_JOIN_TOKEN proses probe
#     anak tanpa mencetaknya. Nilai token hanya hidup di berkas
#     sementara lokal ini, tangkapan/variabel runner, dan env proses
#     anak; diagnostik stderr hanya menyebut panjang/keberadaan.
#   - Ekstraksi field toleran beberapa ejaan backend (join_token,
#     join_token_a/b, *_join_token, join_tokens{...}); match_id dan
#     player1/player2 tetap wajib terbaca dan konsisten.
#
# Subcommand `match-result` (dipakai tools/run-orchestrated-match-test.sh):
#   - token autentikasi pemain A dibaca SENDIRI oleh skrip ini dari
#     berkas token sementara yang sama (bukan argumen CLI/env), lalu
#     GET /api/v1/players/{player_a_id}/matches; dari daftar itu dicari
#     match_id yang diminta.
#   - stdout HANYA satu baris JSON {match_id, player_a_id, status,
#     winner_id, replay_hash, result_source, verification_status}
#     untuk dibaca runner;
#     winner_id/replay_hash boleh null pada match yang belum selesai
#     (penilaian akhir urusan runner). Diagnostik stderr hanya
#     menyebut status, winner_id, dan prefiks hash — token dan hash
#     penuh tidak pernah dicetak skrip ini.
import argparse
import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.request

TIMEOUT_HTTP_DETIK = 10


class SetupGagal(Exception):
    """Kegagalan penyiapan dengan pesan Indonesia dan status HTTP opsional."""

    def __init__(self, pesan, status=None):
        super().__init__(pesan)
        self.status = status


def http_json(base_url, metode, path, body=None, token=None):
    """Satu request HTTP JSON; mengembalikan (status, data_dict).

    Kesalahan HTTP dibangkitkan sebagai SetupGagal berisi status dan
    cuplikan badan balasan backend (pesan error backend, bukan rahasia:
    backend tidak pernah memantulkan token/kata sandi pada balasan).
    """
    url = base_url + path
    data = None
    headers = {"Accept": "application/json"}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(url, data=data, headers=headers,
                                       method=metode)
    try:
        with urllib.request.urlopen(
                request, timeout=TIMEOUT_HTTP_DETIK) as respons:
            status = respons.getcode()
            mentah = respons.read()
    except urllib.error.HTTPError as err:
        mentah = err.read() if err.fp is not None else b""
        cuplikan = mentah.decode("utf-8", "replace")[:400]
        raise SetupGagal(
            "%s %s membalas HTTP %d: %s" % (metode, path, err.code, cuplikan),
            status=err.code) from err
    except urllib.error.URLError as err:
        raise SetupGagal(
            "%s %s tidak dapat dihubungi: %s" % (metode, path, err.reason)
        ) from err
    if not mentah:
        return status, {}
    try:
        parsed = json.loads(mentah.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as err:
        raise SetupGagal(
            "%s %s membalas badan bukan-JSON (HTTP %d)"
            % (metode, path, status)) from err
    if not isinstance(parsed, dict):
        raise SetupGagal(
            "%s %s membalas JSON bukan-objek (HTTP %d)"
            % (metode, path, status))
    return status, parsed


def id_dari_player(data):
    """Ekstrak id pemain dari respons register ({"player": {...}})."""
    player = data.get("player")
    if not isinstance(player, dict):
        player = data
    nilai = player.get("id")
    if isinstance(nilai, bool) or not isinstance(nilai, int) or nilai <= 0:
        raise SetupGagal(
            "respons register tidak berisi id pemain yang valid: %r" % (data,))
    return nilai


def daftar_pemain(base_url, label, suffix_awal):
    """Register satu pemain unik; tabrakan unik (409) dicoba ulang.

    Mengembalikan (player_id, token). Kata sandi dibuat acak per
    percobaan dan dibuang sesudah register — tidak dicetak/disimpan.
    """
    suffix = suffix_awal
    for percobaan in range(3):
        username = "proof_%s_%s" % (label, suffix)
        email = "proof_%s_%s@example.com" % (label, suffix)
        password = secrets.token_urlsafe(18)
        try:
            status, data = http_json(
                base_url, "POST", "/api/v1/auth/register",
                {"email": email, "username": username,
                 "password": password})
        except SetupGagal as err:
            if err.status == 409 and percobaan < 2:
                suffix = secrets.token_hex(4)
                continue
            raise SetupGagal(
                "register pemain %s (%s) gagal: %s"
                % (label.upper(), username, err), status=err.status) from err
        if status not in (200, 201):
            raise SetupGagal(
                "register pemain %s membalas HTTP %d yang tak terduga"
                % (label.upper(), status), status=status)
        token = data.get("token")
        if not isinstance(token, str) or not token:
            raise SetupGagal(
                "register pemain %s membalas ok tetapi token kosong"
                % label.upper())
        return id_dari_player(data), token
    raise SetupGagal("register pemain %s gagal sesudah percobaan ulang"
                     % label.upper())


def match_id_dari(data):
    """match_id dari respons queue/status: kunci langsung atau match.id."""
    nilai = data.get("match_id")
    if isinstance(nilai, int) and not isinstance(nilai, bool) and nilai > 0:
        return nilai
    match = data.get("match")
    if isinstance(match, dict):
        nilai = match.get("id")
        if isinstance(nilai, int) and not isinstance(nilai, bool) \
                and nilai > 0:
            return nilai
    return 0


def tulis_berkas_token(path, player_a_id, token_a, player_b_id, token_b):
    """Simpan token kedua pemain ke berkas sementara mode 0600.

    Penulisan lewat berkas sementara + rename agar berkas setengah jadi
    tidak tertinggal; token hanya ada di berkas lokal ini dan tidak
    pernah dicetak oleh skrip.
    """
    direktori = os.path.dirname(os.path.abspath(path))
    os.makedirs(direktori, exist_ok=True)
    sementara = "%s.tmp.%s" % (path, secrets.token_hex(4))
    isi = {
        "player_a_id": player_a_id,
        "player_a_token": token_a,
        "player_b_id": player_b_id,
        "player_b_token": token_b,
    }
    try:
        fd = os.open(sementara, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as berkas:
            json.dump(isi, berkas)
            berkas.write("\n")
        os.replace(sementara, path)
        os.chmod(path, 0o600)
    except OSError as err:
        try:
            os.unlink(sementara)
        except OSError:
            pass
        raise SetupGagal(
            "gagal menyimpan berkas token sementara: %s" % (err,)) from err


def _int_valid(nilai):
    """True bila nilai int positif (bukan bool) yang sah sebagai id."""
    return isinstance(nilai, int) and not isinstance(nilai, bool) \
        and nilai > 0


def _cari_id(data, kunci_langsung, kunci_objek):
    """Cari id: kunci langsung, lalu objek bersarang, lalu objek pemain.

    Untuk player1/player2 backend boleh saja membalas scalar
    (player1_id) atau objek (player1: {"id": ...}); keduanya diterima.
    """
    for kunci in kunci_langsung:
        if _int_valid(data.get(kunci)):
            return data[kunci]
    for kunci in kunci_objek:
        nilai = data.get(kunci)
        if _int_valid(nilai):
            return nilai
        if isinstance(nilai, dict) and _int_valid(nilai.get("id")):
            return nilai["id"]
    return 0


def _cari_join_token(data, sisi):
    """Ekstrak join token milik sisi pemanggil ("a" atau "b") saja.

    Urutan toleran ejaan backend: kunci spesifik sisi, lalu
    join_token generik (kontrak pemanggil-spesifik: POST sebagai A
    membalas token A, GET sebagai B membalas token B), lalu kamus
    join_tokens{...}. Token sisi lawan TIDAK PERNAH dikembalikan
    fungsi ini sehingga tidak dapat terbuang ke stdout/berkas oleh
    pemanggil yang tidak berhak, apa pun bentuk balasan backend.
    """
    calon_kunci = []
    if sisi == "a":
        calon_kunci += ["join_token_a", "player1_join_token",
                        "join_token_player1", "player_a_join_token",
                        "join_token_player_a"]
    else:
        calon_kunci += ["join_token_b", "player2_join_token",
                        "join_token_player2", "player_b_join_token",
                        "join_token_player_b"]
    calon_kunci += ["join_token"]
    for kunci in calon_kunci:
        nilai = data.get(kunci)
        if isinstance(nilai, str) and nilai:
            return nilai
    join_tokens = data.get("join_tokens")
    if isinstance(join_tokens, dict):
        kunci_sisi = (["a", "player_a", "player1", "1", "player_1"]
                      if sisi == "a" else
                      ["b", "player_b", "player2", "2", "player_2"])
        for kunci in kunci_sisi:
            nilai = join_tokens.get(kunci)
            if isinstance(nilai, str) and nilai:
                return nilai
    return ""


def baca_berkas_token(path):
    """Baca berkas token sementara setup; gagal -> SetupGagal."""
    try:
        with open(path, encoding="utf-8") as berkas:
            data = json.load(berkas)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as err:
        raise SetupGagal(
            "berkas token sementara %s tidak terbaca: %s"
            % (path, err)) from err
    if not isinstance(data, dict):
        raise SetupGagal(
            "berkas token sementara %s bukan JSON objek" % path)
    return data


def gabung_berkas_token(path, tambahan):
    """Gabung kunci baru ke berkas token sementara (0600, atomik).

    Token auth setup dipertahankan; kunci assignment ditambahkan/
    ditimpa. Penulisan lewat berkas sementara + rename seperti
    tulis_berkas_token().
    """
    isi = baca_berkas_token(path)
    isi.update(tambahan)
    direktori = os.path.dirname(os.path.abspath(path))
    os.makedirs(direktori, exist_ok=True)
    sementara = "%s.tmp.%s" % (path, secrets.token_hex(4))
    try:
        fd = os.open(sementara, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as berkas:
            json.dump(isi, berkas)
            berkas.write("\n")
        os.replace(sementara, path)
        os.chmod(path, 0o600)
    except OSError as err:
        try:
            os.unlink(sementara)
        except OSError:
            pass
        raise SetupGagal(
            "gagal menyimpan berkas token sementara: %s" % (err,)) from err


def cmd_assignment(args, sisi):
    """Pembuatan/pengambilan assignment untuk satu sisi pemanggil."""
    label = "A" if sisi == "a" else "B"
    prefix = "ASSIGNMENT" if sisi == "a" else "ASSIGNMENT_B"
    base_url = args.base_url.rstrip("/")
    if not (base_url.startswith("http://")
            or base_url.startswith("https://")):
        raise SetupGagal("--base-url harus diawali http:// atau https://")
    if not _int_valid(args.match_id):
        raise SetupGagal("--match-id harus bilangan bulat positif")
    berkas_token = baca_berkas_token(args.tokens_file)
    kunci_auth = "player_a_token" if sisi == "a" else "player_b_token"
    token_auth = berkas_token.get(kunci_auth)
    if not isinstance(token_auth, str) or not token_auth:
        raise SetupGagal(
            "%s tidak tersedia di berkas token sementara "
            "(jalankan subcommand setup lebih dulu)" % kunci_auth)

    path_assignment = "/api/v1/matches/%d/assignment" % args.match_id
    metode_urutan = (["POST", "GET"] if sisi == "a"
                      else ["GET", "POST"])
    status = 0
    data = {}
    for indeks, metode in enumerate(metode_urutan):
        try:
            status, data = http_json(
                base_url, metode, path_assignment,
                {} if metode == "POST" else None, token=token_auth)
            break
        except SetupGagal as err:
            # Mundur ke metode cadangan HANYA bila endpoint metode
            # ini belum ada (404/405); kesalahan lain apa adanya.
            if err.status in (404, 405) \
                    and indeks < len(metode_urutan) - 1:
                print("%s: %s %s membalas HTTP %d; mencoba metode "
                      "cadangan %s" % (prefix, metode,
                                       path_assignment, err.status,
                                       metode_urutan[indeks + 1]),
                      file=sys.stderr)
                continue
            raise
    if status not in (200, 201):
        raise SetupGagal(
            "assignment pemain %s membalas HTTP %d yang tak terduga"
            % (label, status), status=status)

    match_id = _cari_id(data, ["match_id", "id"], ["match"])
    player1_id = _cari_id(
        data, ["player1_id", "player_1_id"], ["player1", "player_1"])
    player2_id = _cari_id(
        data, ["player2_id", "player_2_id"], ["player2", "player_2"])
    if not player1_id and _int_valid(berkas_token.get("player_a_id")):
        player1_id = berkas_token["player_a_id"]
    if not player2_id and _int_valid(berkas_token.get("player_b_id")):
        player2_id = berkas_token["player_b_id"]
    join_token = _cari_join_token(data, sisi)
    if not match_id or match_id != args.match_id:
        raise SetupGagal(
            "assignment pemain %s: match_id balasan %r bukan %d "
            "(kunci balasan: %s)"
            % (label, match_id, args.match_id, sorted(data.keys())))
    if not player1_id or not player2_id or player1_id == player2_id:
        raise SetupGagal(
            "assignment pemain %s: player1_id/player2_id balasan "
            "tidak sah (player1=%r player2=%r; kunci balasan: %s)"
            % (label, player1_id, player2_id, sorted(data.keys())))
    if len(join_token) < 8:
        raise SetupGagal(
            "assignment pemain %s: join_token sisi ini kosong/terlalu "
            "pendek pada balasan (kunci balasan: %s; nilai tidak "
            "dicetak)" % (label, sorted(data.keys())))

    kunci_join = "join_token_a" if sisi == "a" else "join_token_b"
    gabung_berkas_token(args.tokens_file, {
        "match_id": match_id,
        "player1_id": player1_id,
        "player2_id": player2_id,
        kunci_join: join_token,
    })
    print("%s: assignment pemain %s diterima match_id=%d "
          "player1_id=%d player2_id=%d panjang_join_token=%d "
          "(token hanya di berkas sementara 0600 dan tangkapan "
          "runner, tidak dicetak)"
          % (prefix, label, match_id, player1_id, player2_id,
             len(join_token)), file=sys.stderr)
    # Satu-satunya stdout: JSON yang dibaca runner bash. Untuk sisi A
    # token B tidak ikut serta; untuk sisi B hanya token B.
    sys.stdout.write(json.dumps({
        "match_id": match_id,
        "player1_id": player1_id,
        "player2_id": player2_id,
        kunci_join: join_token,
    }) + "\n")
    return 0


def cmd_match_result(args):
    """Baca hasil satu match dari GET /players/{A}/matches (token A).

    Token autentikasi A dibaca sendiri dari berkas token sementara,
    tidak pernah lewat argumen CLI/env dan tidak pernah dicetak.
    Stdout hanya JSON ids/status/winner/hash/source untuk runner;
    match yang belum ada di daftar pemain A adalah kegagalan, match
    yang belum selesai (winner_id/replay_hash null) tetap dilaporkan
    apa adanya agar runner yang menilai.
    """
    base_url = args.base_url.rstrip("/")
    if not (base_url.startswith("http://")
            or base_url.startswith("https://")):
        raise SetupGagal("--base-url harus diawali http:// atau https://")
    if not _int_valid(args.match_id):
        raise SetupGagal("--match-id harus bilangan bulat positif")
    berkas_token = baca_berkas_token(args.tokens_file)
    player_a_id = berkas_token.get("player_a_id")
    token_a = berkas_token.get("player_a_token")
    if not _int_valid(player_a_id):
        raise SetupGagal(
            "player_a_id tidak tersedia di berkas token sementara "
            "(jalankan subcommand setup lebih dulu)")
    if not isinstance(token_a, str) or not token_a:
        raise SetupGagal(
            "player_a_token tidak tersedia di berkas token sementara "
            "(jalankan subcommand setup lebih dulu)")

    path_matches = "/api/v1/players/%d/matches" % player_a_id
    status, data = http_json(base_url, "GET", path_matches, token=token_a)
    if status != 200:
        raise SetupGagal(
            "GET %s membalas HTTP %d yang tak terduga"
            % (path_matches, status), status=status)
    daftar = data.get("matches")
    if not isinstance(daftar, list):
        raise SetupGagal(
            "GET %s tidak berisi daftar matches (kunci balasan: %s)"
            % (path_matches, sorted(data.keys())))
    ditemukan = None
    for entri in daftar:
        if not isinstance(entri, dict):
            continue
        nilai_id = entri.get("id")
        if _int_valid(nilai_id) and nilai_id == args.match_id:
            ditemukan = entri
            break
        if isinstance(nilai_id, float) and nilai_id.is_integer() \
                and int(nilai_id) == args.match_id:
            ditemukan = entri
            break
    if ditemukan is None:
        raise SetupGagal(
            "match_id %d tidak ditemukan pada daftar match pemain A (id=%d, %d entri)"
            % (args.match_id, player_a_id, len(daftar)))

    winner_id = ditemukan.get("winner_id")
    if winner_id is not None and (
            isinstance(winner_id, bool) or not isinstance(winner_id, int)
            or winner_id < 0):
        raise SetupGagal(
            "winner_id match %d pada daftar pemain A tidak sah: %r"
            % (args.match_id, winner_id))
    replay_hash = ditemukan.get("replay_hash")
    if replay_hash is None:
        replay_hash = ""
    if not isinstance(replay_hash, str):
        raise SetupGagal(
            "replay_hash match %d pada daftar pemain A bukan string" % args.match_id)
    status_match = str(ditemukan.get("status", ""))
    result_source = str(ditemukan.get("result_source", ""))
    # Gerbang verifikasi dua fase: verification_status backend
    # (unverified/pending_verification/verified/rejected/
    # participant_confirmed). Kunci cadangan hanya dibaca bila kunci
    # utama absen; nilai apa adanya diteruskan ke runner untuk
    # dinilai (runner yang menuntut "verified" pada tahapnya).
    verification_status = ditemukan.get("verification_status")
    if verification_status is None:
        verification_status = ditemukan.get("verification_state")
    if verification_status is None:
        verification_status = ""
    if not isinstance(verification_status, str):
        verification_status = str(verification_status)

    print("MATCH_RESULT: match_id=%d status=%s winner_id=%s "
          "replay_hash_prefix=%s panjang_replay_hash=%d result_source=%s "
          "verification_status=%s "
          "(token A dari berkas sementara 0600, tidak dicetak)"
          % (args.match_id, status_match,
             winner_id if winner_id is not None else "null",
             replay_hash[:12], len(replay_hash), result_source,
             verification_status),
          file=sys.stderr)
    # Satu-satunya stdout: JSON yang dibaca runner bash (hash penuh di
    # sini hanya hidup di tangkapan runner, tidak di-echo runner).
    sys.stdout.write(json.dumps({
        "match_id": args.match_id,
        "player_a_id": player_a_id,
        "status": status_match,
        "winner_id": winner_id,
        "replay_hash": replay_hash,
        "result_source": result_source,
        "verification_status": verification_status,
    }) + "\n")
    return 0


def cmd_setup(args):
    base_url = args.base_url.rstrip("/")
    if not (base_url.startswith("http://")
            or base_url.startswith("https://")):
        raise SetupGagal("--base-url harus diawali http:// atau https://")

    suffix = secrets.token_hex(4)
    player_a_id, token_a = daftar_pemain(base_url, "a", suffix)
    print("SETUP_MATCH: pemain A terdaftar id=%d" % player_a_id,
          file=sys.stderr)
    player_b_id, token_b = daftar_pemain(base_url, "b", suffix)
    print("SETUP_MATCH: pemain B terdaftar id=%d" % player_b_id,
          file=sys.stderr)
    if player_a_id == player_b_id:
        raise SetupGagal(
            "register A dan B memberi id yang sama (%d)" % player_a_id)

    for label, token in (("A", token_a), ("B", token_b)):
        status, _ = http_json(base_url, "POST",
                              "/api/v1/matchmaking/queue",
                              {"mode": "ranked"}, token=token)
        if status != 200:
            raise SetupGagal(
                "queue ranked pemain %s membalas HTTP %d yang tak terduga"
                % (label, status), status=status)
        print("SETUP_MATCH: pemain %s masuk antrean ranked" % label,
              file=sys.stderr)

    # Polling status kedua pemain sampai keduanya matched dengan
    # match_id yang sama persis (maks 30 percobaan, jeda 0,5 detik).
    match_id = 0
    status_a = ""
    status_b = ""
    for percobaan in range(30):
        _, data_a = http_json(base_url, "GET",
                              "/api/v1/matchmaking/status", token=token_a)
        _, data_b = http_json(base_url, "GET",
                              "/api/v1/matchmaking/status", token=token_b)
        status_a = str(data_a.get("status", ""))
        status_b = str(data_b.get("status", ""))
        mid_a = match_id_dari(data_a)
        mid_b = match_id_dari(data_b)
        if mid_a and mid_b:
            if mid_a != mid_b:
                raise SetupGagal(
                    "match_id tidak sama: A=%d B=%d" % (mid_a, mid_b))
            match_id = mid_a
            break
        if percobaan < 29:
            time.sleep(0.5)
    if not match_id:
        raise SetupGagal(
            "kedua pemain tidak matched setelah 30x polling "
            "(status terakhir A=%r B=%r)" % (status_a, status_b))

    tulis_berkas_token(args.tokens_file, player_a_id, token_a,
                       player_b_id, token_b)
    print("SETUP_MATCH: matched match_id=%d (token disimpan ke berkas "
          "sementara mode 0600, tidak dicetak)" % match_id,
          file=sys.stderr)
    # Satu-satunya keluaran stdout: JSON yang dibaca runner bash.
    sys.stdout.write(json.dumps({
        "match_id": match_id,
        "player_a_id": player_a_id,
        "player_b_id": player_b_id,
    }) + "\n")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Penyiapan match backend untuk uji server proof "
                    "OpenCue (hanya pustaka standar Python).")
    sub = parser.add_subparsers(dest="subcommand", required=True)
    p_setup = sub.add_parser(
        "setup", help="daftar dua pemain, antre ranked, cetak JSON match")
    p_setup.add_argument(
        "--base-url", required=True,
        help="URL dasar backend, mis. http://127.0.0.1:18081")
    p_setup.add_argument(
        "--tokens-file", default="/tmp/opencode/proof_tokens.json",
        help="berkas sementara penyimpan token (default "
             "/tmp/opencode/proof_tokens.json; dihapus trap runner)")
    for nama, bantuan in (
            ("assignment",
             "POST assignment sebagai A; cetak JSON ids+join_token_a"),
            ("assignment-b",
             "GET assignment sebagai B; cetak JSON ids+join_token_b "
             "(hanya untuk ditangkap runner, tidak di-echo)")):
        p_assign = sub.add_parser(nama, help=bantuan)
        p_assign.add_argument(
            "--base-url", required=True,
            help="URL dasar backend, mis. http://127.0.0.1:18081")
        p_assign.add_argument(
            "--match-id", required=True, type=int,
            help="match_id dari subcommand setup")
        p_assign.add_argument(
            "--tokens-file", default="/tmp/opencode/proof_tokens.json",
            help="berkas token sementara setup (token auth dibaca dari "
                 "sini; join_token digabung kembali ke berkas yang sama)")
    p_result = sub.add_parser(
        "match-result",
        help="baca winner/hash satu match dari GET /players/{A}/matches "
             "pakai token A berkas sementara; cetak JSON hasil")
    p_result.add_argument(
        "--base-url", required=True,
        help="URL dasar backend, mis. http://127.0.0.1:18082")
    p_result.add_argument(
        "--match-id", required=True, type=int,
        help="match_id yang dibaca hasilnya")
    p_result.add_argument(
        "--tokens-file", default="/tmp/opencode/proof_tokens.json",
        help="berkas token sementara setup (player_a_id/player_a_token "
             "dibaca dari sini)")
    args = parser.parse_args(argv)

    if args.subcommand == "setup":
        try:
            return cmd_setup(args)
        except SetupGagal as err:
            print("SETUP_MATCH: GAGAL — %s" % (err,), file=sys.stderr)
            return 1
    if args.subcommand in ("assignment", "assignment-b"):
        sisi = "a" if args.subcommand == "assignment" else "b"
        prefix = "ASSIGNMENT" if sisi == "a" else "ASSIGNMENT_B"
        try:
            return cmd_assignment(args, sisi)
        except SetupGagal as err:
            print("%s: GAGAL — %s" % (prefix, err), file=sys.stderr)
            return 1
    if args.subcommand == "match-result":
        try:
            return cmd_match_result(args)
        except SetupGagal as err:
            print("MATCH_RESULT: GAGAL — %s" % (err,), file=sys.stderr)
            return 1
    parser.error("subcommand tidak dikenal")  # pragma: no cover
    return 2


if __name__ == "__main__":
    sys.exit(main())
