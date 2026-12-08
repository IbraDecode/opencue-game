extends SceneTree
## Suite pengujian lobby loopback Phase 5 (game/server/lobby.gd)
## plus pemeriksaan tambahan snapshot data MatchSession yang
## dipakai protokol jaringan (snapshot_balls_data/load_snapshot_data).
## Jalankan lewat tools/run-lobby-tests.sh. Exit 0 bila semua lulus.

var _pass: int = 0
var _fail: int = 0


func _init() -> void:
	print("=== Suite lobby OpenCue (Phase 5 loopback) ===")
	_test_join_slot_order()
	_test_full_rejected_and_leave_frees_slot()
	_test_player_peer_lookup()
	_test_reset()
	_test_snapshot_data_roundtrip_and_rejection()
	_test_token_issue_reserve_reclaim()
	_test_token_join_newcomer_clears_reservation()
	_test_join_as_slot_tertentu()
	print("=== Hasil: %d lulus, %d gagal ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("LULUS: " + name)
	else:
		_fail += 1
		print("GAGAL: " + name + (" | " + detail if detail != "" else ""))


func _test_join_slot_order() -> void:
	var lobby := Lobby.new()
	var first := lobby.join(101)
	var second := lobby.join(202)
	_check("join pertama mendapat slot 1 dan kedua mendapat slot 2 (urutan slot)",
		first == 1 and second == 2
			and lobby.player_of(101) == 1 and lobby.player_of(202) == 2,
		"first=%d second=%d player101=%d player202=%d"
			% [first, second, lobby.player_of(101), lobby.player_of(202)])
	_check("kedua slot terisi: is_full dan both_connected true",
		lobby.is_full() and lobby.both_connected(),
		"full=%s both=%s" % [str(lobby.is_full()), str(lobby.both_connected())])
	_check("join ulang peer yang sama idempotent pada slot yang sama",
		lobby.join(101) == 1 and lobby.peer_of(1) == 101,
		"lagi=%d peer1=%d" % [lobby.join(101), lobby.peer_of(1)])
	_check("peer_id tidak sah (0 dan negatif) ditolak dengan 0",
		lobby.join(0) == 0 and lobby.join(-7) == 0
			and lobby.player_of(101) == 1,
		"join0=%d player101=%d" % [lobby.join(0), lobby.player_of(101)])


func _test_full_rejected_and_leave_frees_slot() -> void:
	var lobby := Lobby.new()
	lobby.join(11)
	lobby.join(22)
	var third := lobby.join(33)
	_check("join ketiga saat lobby penuh ditolak dengan 0 dan tidak terdaftar",
		third == 0 and lobby.player_of(33) == 0
			and lobby.peer_of(1) == 11 and lobby.peer_of(2) == 22,
		"third=%d player33=%d peer1=%d peer2=%d"
			% [third, lobby.player_of(33), lobby.peer_of(1), lobby.peer_of(2)])
	lobby.leave(11)
	_check("leave membebaskan slot 1: tidak penuh, lookup lama kosong",
		not lobby.is_full() and not lobby.both_connected()
			and lobby.player_of(11) == 0 and lobby.peer_of(1) == 0
			and lobby.player_of(22) == 2 and lobby.peer_of(2) == 22,
		"player11=%d peer1=%d player22=%d peer2=%d"
			% [lobby.player_of(11), lobby.peer_of(1),
				lobby.player_of(22), lobby.peer_of(2)])
	var rejoined := lobby.join(44)
	_check("peer baru sesudah leave menempati slot bebas terendah (slot 1)",
		rejoined == 1 and lobby.peer_of(1) == 44 and lobby.is_full()
			and lobby.both_connected(),
		"rejoined=%d peer1=%d" % [rejoined, lobby.peer_of(1)])
	lobby.leave(999)
	_check("leave peer tak dikenal tidak mengubah lobby",
		lobby.peer_of(1) == 44 and lobby.peer_of(2) == 22 and lobby.is_full(),
		"peer1=%d peer2=%d" % [lobby.peer_of(1), lobby.peer_of(2)])


func _test_player_peer_lookup() -> void:
	var lobby := Lobby.new()
	_check("lookup pada lobby kosong: player_of/peer_of semua 0",
		lobby.player_of(5) == 0 and lobby.peer_of(1) == 0
			and lobby.peer_of(2) == 0,
		"player5=%d peer1=%d peer2=%d"
			% [lobby.player_of(5), lobby.peer_of(1), lobby.peer_of(2)])
	lobby.join(777)
	_check("player_of dan peer_of saling berkebalikan untuk slot terisi",
		lobby.player_of(777) == 1 and lobby.peer_of(1) == 777
			and lobby.peer_of(lobby.player_of(777)) == 777,
		"player777=%d peer1=%d" % [lobby.player_of(777), lobby.peer_of(1)])
	_check("peer_of slot di luar 1/2 selalu 0",
		lobby.peer_of(0) == 0 and lobby.peer_of(3) == 0
			and lobby.peer_of(-1) == 0,
		"peer0=%d peer3=%d peer-1=%d"
			% [lobby.peer_of(0), lobby.peer_of(3), lobby.peer_of(-1)])
	lobby.leave(777)
	_check("sesudah leave semua lookup peer itu kembali 0",
		lobby.player_of(777) == 0 and lobby.peer_of(1) == 0
			and not lobby.is_full(),
		"player777=%d peer1=%d" % [lobby.player_of(777), lobby.peer_of(1)])


func _test_reset() -> void:
	var lobby := Lobby.new()
	lobby.join(1)
	lobby.join(2)
	lobby.reset()
	var first_after_reset := lobby.join(90)
	_check("reset mengosongkan lobby: penuh batal, join berikutnya mulai dari slot 1",
		not lobby.is_full() and not lobby.both_connected()
			and lobby.player_of(1) == 0 and lobby.player_of(2) == 0
			and first_after_reset == 1 and lobby.player_of(90) == 1,
		"player1=%d player2=%d first=%d"
			% [lobby.player_of(1), lobby.player_of(2), first_after_reset])


## Pemeriksaan tambahan (di luar cakupan lobby murni): API data
## snapshot yang menjadi muatan JSON protokol server. Roundtrip
## data dari sesi sumber ke sesi baru harus identik, termasuk
## lewat JSON string; data tidak valid ditolak tanpa mutasi.
func _test_snapshot_data_roundtrip_and_rejection() -> void:
	var source := MatchSession.new()
	var shot := source.submit_shot({
		"direction": Vector2.RIGHT, "speed": 6.0,
		"strike_offset": Vector2.ZERO,
	})
	var data := source.snapshot_balls_data()
	var shape_ok := bool(shot.get("ok", false)) and data.size() == 16
	if shape_ok:
		for entry in data:
			var e: Dictionary = entry
			if e.size() != 6 or not e.has("id") or not e.has("p") \
					or not e.has("v") or not e.has("s") \
					or not e.has("a") or not e.has("pocketed"):
				shape_ok = false
				break
			var p: Array = e["p"]
			var v: Array = e["v"]
			var s: Array = e["s"]
			if p.size() != 2 or v.size() != 2 or s.size() != 3 \
					or typeof(e["a"]) != TYPE_BOOL \
					or typeof(e["pocketed"]) != TYPE_BOOL:
				shape_ok = false
				break
	_check("snapshot_balls_data: 16 entri berkunci id/p/v/s/a/pocketed dengan ukuran benar",
		shape_ok, "ukuran=%d" % data.size())

	var target := MatchSession.new()
	var loaded_direct := target.load_snapshot_data(data)
	_check("load_snapshot_data memuat snapshot sesi lain secara identik",
		loaded_direct
			and JSON.stringify(target.snapshot_balls_data())
				== JSON.stringify(data),
		"loaded=%s" % str(loaded_direct))

	var parsed: Variant = JSON.parse_string(JSON.stringify(data))
	var via_json_ok := false
	var target_json := MatchSession.new()
	if parsed is Array:
		via_json_ok = target_json.load_snapshot_data(parsed) \
			and JSON.stringify(target_json.snapshot_balls_data()) \
				== JSON.stringify(data)
	_check("snapshot melewati JSON.stringify/parse_string tetap dapat dimuat identik",
		via_json_ok, "parsed_tipe=%d" % typeof(parsed))

	var before := JSON.stringify(target.snapshot_balls_data())
	var too_few: Array = data.duplicate(true)
	too_few.resize(15)
	var dup_id: Array = data.duplicate(true)
	var dup_entry: Dictionary = dup_id[1]
	dup_entry["id"] = 0
	var bad_pos: Array = data.duplicate(true)
	var bad_entry: Dictionary = bad_pos[0]
	bad_entry["p"] = [INF, 0.0]
	var bad_spin: Array = data.duplicate(true)
	var bad_spin_entry: Dictionary = bad_spin[3]
	bad_spin_entry["s"] = [0.0, 0.0]
	var missing_key: Array = data.duplicate(true)
	var missing_entry: Dictionary = missing_key[2]
	missing_entry.erase("v")
	_check("load_snapshot_data menolak 15 entri, id duplikat, posisi tak finite, spin kurang, dan kunci hilang tanpa mutasi",
		not target.load_snapshot_data(too_few)
			and not target.load_snapshot_data(dup_id)
			and not target.load_snapshot_data(bad_pos)
			and not target.load_snapshot_data(bad_spin)
			and not target.load_snapshot_data(missing_key)
			and JSON.stringify(target.snapshot_balls_data()) == before,
		"sesi berubah sesudah penolakan")


## Hardening Phase 5: token reconnect lobby — issue_token membuat
## token "slot<slot>-<counter>" yang unik dan tersimpan per slot
## dan per peer, reserve_disconnect mencadangkan token lama saat
## peer pergi, matches_reserved_token hanya cocok untuk token
## cadangan slot yang benar, dan clear_reserved menutup reservasi
## setelah reclaim. leave() tetap tanpa reservasi.
func _test_token_issue_reserve_reclaim() -> void:
	var lobby := Lobby.new()
	lobby.join(101)
	lobby.join(202)
	var token1 := lobby.issue_token(101)
	var token2 := lobby.issue_token(202)
	_check("issue_token: format slot<slot>-<counter>, unik per penerbitan, tersimpan per slot dan per peer",
		token1.begins_with("slot1-") and token2.begins_with("slot2-") \
			and token1 != "" and token2 != "" and token1 != token2 \
			and str(lobby.token_by_slot.get(1, "")) == token1 \
			and str(lobby.token_by_slot.get(2, "")) == token2 \
			and str(lobby.token_by_peer.get(101, "")) == token1 \
			and str(lobby.token_by_peer.get(202, "")) == token2,
		"token1=%s token2=%s" % [token1, token2])
	_check("issue_token peer tak terdaftar mengembalikan kosong tanpa menerbitkan token",
		lobby.issue_token(999) == "" and lobby.player_of(999) == 0
			and str(lobby.token_by_slot.get(1, "")) == token1,
		"token_peer999=%s" % lobby.issue_token(999))

	lobby.reserve_disconnect(101)
	_check("reserve_disconnect: peer lama terlepas dari slot, slot cadangan menyimpan token lama",
		lobby.player_of(101) == 0 and lobby.peer_of(1) == 0 \
			and lobby.player_of(202) == 2 and not lobby.is_full() \
			and lobby.matches_reserved_token(1, token1) \
			and not lobby.matches_reserved_token(1, token2) \
			and not lobby.matches_reserved_token(2, token1) \
			and not lobby.matches_reserved_token(1, "") \
			and not lobby.matches_reserved_token(0, token1),
		"player101=%d peer1=%d peer2=%d" \
			% [lobby.player_of(101), lobby.peer_of(1), lobby.peer_of(2)])

	lobby.clear_reserved(1)
	var rejoined := lobby.join(303)
	_check("clear_reserved sesudah reclaim menutup reservasi; peer berikutnya menempati slot yang sama",
		not lobby.matches_reserved_token(1, token1) and rejoined == 1 \
			and lobby.player_of(303) == 1 and lobby.peer_of(1) == 303,
		"rejoined=%d player303=%d" % [rejoined, lobby.player_of(303)])

	var lobby_leave := Lobby.new()
	lobby_leave.join(55)
	var leave_token := lobby_leave.issue_token(55)
	lobby_leave.leave(55)
	_check("leave tetap membebaskan slot sepenuhnya tanpa reservasi token",
		not lobby_leave.matches_reserved_token(1, leave_token) \
			and lobby_leave.player_of(55) == 0 and lobby_leave.peer_of(1) == 0,
		"leave_token=%s" % leave_token)


## Hardening Phase 5: pendatang baru yang join() mengambil slot
## yang dicadangkan menghapus reservasi token lamanya; token
## kandidat barunya diterbitkan server via issue_token dan dapat
## dicadangkan sendiri bila ia kemudian putus di tengah laga.
func _test_token_join_newcomer_clears_reservation() -> void:
	var lobby := Lobby.new()
	lobby.join(11)
	lobby.join(22)
	var old_token := lobby.issue_token(11)
	lobby.reserve_disconnect(11)
	var matched_before := lobby.matches_reserved_token(1, old_token)
	var newcomer := lobby.join(33)
	var new_token := lobby.issue_token(33)
	_check("join pendatang baru pada slot cadangan menghapus reservasi; token lama tidak lagi cocok",
		matched_before and newcomer == 1 \
			and not lobby.matches_reserved_token(1, old_token) \
			and lobby.player_of(33) == 1 and lobby.peer_of(1) == 33 \
			and new_token.begins_with("slot1-") and new_token != old_token \
			and not lobby.matches_reserved_token(1, new_token),
		"old=%s new=%s newcomer=%d" % [old_token, new_token, newcomer])
	lobby.reserve_disconnect(33)
	_check("token kandidat pendatang baru dapat dicadangkan sendiri sesudah ia putus",
		lobby.player_of(33) == 0 and lobby.peer_of(1) == 0 \
			and lobby.matches_reserved_token(1, new_token) \
			and not lobby.matches_reserved_token(1, old_token),
		"player33=%d peer1=%d" % [lobby.player_of(33), lobby.peer_of(1)])


## Mode assignment backend: join_as(peer, slot) menempatkan peer pada
## slot tertentu yang sudah diverifikasi server, bukan slot bebas
## terendah. Pilihan idempoten (dipilih dan dicatat di lobby.gd):
## peer yang sama join_as pada slot yang sama lagi mengembalikan
## true tanpa mengubah pemetaan; slot terisi peer lain, peer yang
## sudah di slot lain, dan peer/slot tidak sah ditolak tanpa mutasi.
func _test_join_as_slot_tertentu() -> void:
	var lobby := Lobby.new()
	var placed2 := lobby.join_as(101, 2)
	_check("join_as menempatkan peer langsung pada slot yang diminta (slot 2, bukan bebas terendah)",
		placed2 and lobby.player_of(101) == 2 and lobby.peer_of(2) == 101
			and lobby.peer_of(1) == 0,
		"placed=%s player101=%d peer1=%d peer2=%d"
			% [str(placed2), lobby.player_of(101), lobby.peer_of(1),
				lobby.peer_of(2)])
	_check("join_as peer sama pada slot yang sama idempoten (true, pemetaan tidak berubah)",
		lobby.join_as(101, 2) and lobby.player_of(101) == 2
			and lobby.peer_of(2) == 101 and lobby.peer_of(1) == 0,
		"player101=%d peer1=%d peer2=%d"
			% [lobby.player_of(101), lobby.peer_of(1), lobby.peer_of(2)])
	_check("join_as peer yang sudah terdaftar di slot lain ditolak tanpa mutasi",
		not lobby.join_as(101, 1) and lobby.player_of(101) == 2
			and lobby.peer_of(1) == 0 and lobby.peer_of(2) == 101,
		"player101=%d peer1=%d peer2=%d"
			% [lobby.player_of(101), lobby.peer_of(1), lobby.peer_of(2)])
	_check("join_as slot yang sudah terisi peer lain ditolak tanpa mutasi",
		not lobby.join_as(202, 2) and lobby.player_of(202) == 0
			and lobby.peer_of(2) == 101,
		"player202=%d peer2=%d" % [lobby.player_of(202), lobby.peer_of(2)])
	_check("join_as peer/slot tidak sah ditolak (peer 0 dan negatif, slot 0 dan 3)",
		not lobby.join_as(0, 1) and not lobby.join_as(-3, 1)
			and not lobby.join_as(303, 0) and not lobby.join_as(303, 3)
			and lobby.player_of(303) == 0,
		"player303=%d player101=%d"
			% [lobby.player_of(303), lobby.player_of(101)])
	var placed1 := lobby.join_as(202, 1)
	_check("join_as slot bebas lain mengisi lobby sampai penuh",
		placed1 and lobby.is_full() and lobby.both_connected()
			and lobby.player_of(202) == 1 and lobby.player_of(101) == 2,
		"placed=%s player202=%d player101=%d"
			% [str(placed1), lobby.player_of(202), lobby.player_of(101)])

	var lobby2 := Lobby.new()
	lobby2.join(11)
	lobby2.join(22)
	var old_token := lobby2.issue_token(11)
	lobby2.reserve_disconnect(11)
	var matched_before := lobby2.matches_reserved_token(1, old_token)
	var taken := lobby2.join_as(33, 1)
	_check("join_as pada slot cadangan menghapus reservasi token lama seperti join()",
		matched_before and taken
			and not lobby2.matches_reserved_token(1, old_token)
			and lobby2.player_of(33) == 1 and lobby2.peer_of(1) == 33,
		"taken=%s player33=%d" % [str(taken), lobby2.player_of(33)])
