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
    args = parser.parse_args(argv)

    if args.subcommand == "setup":
        try:
            return cmd_setup(args)
        except SetupGagal as err:
            print("SETUP_MATCH: GAGAL — %s" % (err,), file=sys.stderr)
            return 1
    parser.error("subcommand tidak dikenal")  # pragma: no cover
    return 2


if __name__ == "__main__":
    sys.exit(main())
