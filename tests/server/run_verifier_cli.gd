extends SceneTree
## CLI verifier replay mandiri untuk berkas replay server.
## Jalankan headless dengan --script berkas ini setelah import
## proyek, misalnya:
##   REPLAY_FILE=/tmp/replay.json VERIFY_KEY=... \
##   VERIFY_MATCH_ID=7 SIG_FILE=/tmp/replay.sig \
##   godot --headless --path game --script "$PWD/tests/server/run_verifier_cli.gd"
## (path absolut seperti wrapper tools/run-*-tests.sh; path relatif
## terhadap game/ tidak menemukan berkas ini.)
##
## Environment:
##   REPLAY_FILE       wajib; path berkas JSON replay (persis
##                     string yang di-hash producer).
##   VERIFY_KEY        kunci HMAC (byte UTF-8, di-strip di tepi
##                     seperti token server backend).
##   VERIFY_MATCH_ID   match_id bilangan bulat untuk tuple
##                     signature; kosong berarti 0, nilai bukan
##                     bilangan bulat membuat CLI gagal deskriptif.
##   SIG_FILE          opsional; bila terisi, berkas itu dibaca
##                     dan isinya di-trim sebagai
##                     expected_signature. Berkas yang tidak ada
##                     atau tidak dapat dibuka adalah kegagalan,
##                     bukan diam-diam diabaikan.
##
## Keluaran tepat satu baris penentu:
##   VERIFY_OK hash_prefix=<12> winner=<id> shots=<n>  (exit 0)
##   VERIFY_GAGAL alasan=<reason>                     (exit 1)
## Berkas tak ada, tak dapat dibuka, atau JSON rusak berakhir di
## VERIFY_GAGAL deskriptif dengan exit 1. Kunci dan signature
## penuh tidak pernah dicetak.


func _init() -> void:
	var replay_file := OS.get_environment("REPLAY_FILE").strip_edges()
	if replay_file == "":
		_fail("env REPLAY_FILE wajib dan tidak boleh kosong.")
		return
	if not FileAccess.file_exists(replay_file):
		_fail("berkas replay tidak ditemukan: " + replay_file)
		return
	var replay_handle := FileAccess.open(replay_file, FileAccess.READ)
	if replay_handle == null:
		_fail("berkas replay tidak dapat dibuka: %s (Error=%d)"
			% [replay_file, FileAccess.get_open_error()])
		return
	var replay_text := replay_handle.get_as_text()
	replay_handle.close()

	var verify_key := OS.get_environment("VERIFY_KEY").strip_edges()
	var match_raw := OS.get_environment("VERIFY_MATCH_ID").strip_edges()
	var match_id := 0
	if match_raw != "":
		if not match_raw.is_valid_int():
			_fail("env VERIFY_MATCH_ID harus bilangan bulat, ditemukan: "
				+ match_raw)
			return
		match_id = match_raw.to_int()

	var expected_signature := ""
	var sig_file := OS.get_environment("SIG_FILE").strip_edges()
	if sig_file != "":
		if not FileAccess.file_exists(sig_file):
			_fail("berkas signature tidak ditemukan: " + sig_file)
			return
		var sig_handle := FileAccess.open(sig_file, FileAccess.READ)
		if sig_handle == null:
			_fail("berkas signature tidak dapat dibuka: %s (Error=%d)"
				% [sig_file, FileAccess.get_open_error()])
			return
		expected_signature = sig_handle.get_as_text().strip_edges()
		sig_handle.close()

	var backend_winner_id := OS.get_environment(
		"VERIFY_WINNER_ID").strip_edges().to_int()
	var allow_in_progress := OS.get_environment(
		"VERIFY_ALLOW_IN_PROGRESS").strip_edges() == "1"
	var result := MatchRecorder.verify_replay_text(
		replay_text, match_id, verify_key, expected_signature,
		backend_winner_id, allow_in_progress)
	if bool(result.get("ok", false)):
		var hash_prefix := str(result.get("replay_hash", "")).substr(0, 12)
		print("VERIFY_OK hash_prefix=%s winner=%d shots=%d"
			% [hash_prefix, int(result.get("winner_id", 0)),
				int(result.get("shot_count", 0))])
		quit(0)
		return
	_fail(str(result.get("reason", "verifikasi gagal tanpa alasan")))


func _fail(reason: String) -> void:
	print("VERIFY_GAGAL alasan=" + reason.replace("\n", " "))
	quit(1)
