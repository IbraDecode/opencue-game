class_name Lobby
extends RefCounted
## Lobby murni satu pertandingan loopback Phase 5 (dua pemain).
##
## Logika ini sengaja tanpa Node dan tanpa antrean/matchmaking:
## pemetaan peer_id jaringan ke slot pemain 1/2 saja. Peer pertama
## yang join menjadi slot 1 (host/break), peer kedua menjadi slot 2,
## dan join berikutnya ditolak dengan nilai 0 selama lobby penuh.
## Pemakaian jaringan/RPC ada di server_main.gd; berkas ini hanya
## menyimpan pemetaan slot sehingga dapat diuji tanpa ENet.
## Mode assignment backend memakai join_as() agar slot ditentukan
## oleh verifikasi token di server_main, bukan urutan peer datang;
## join() urutan-bebas tetap dipakai mode loopback lama.

## Pemetaan peer_id -> slot pemain (1 atau 2).
var _peer_to_slot: Dictionary = {}

## Pemetaan slot pemain (1 atau 2) -> peer_id.
var _slot_to_peer: Dictionary = {}

## Token reconnect terkini per slot (1 atau 2) -> token. Diisi
## issue_token() untuk peer yang sedang menempati slot.
var token_by_slot: Dictionary = {}

## Token reconnect terkini per peer_id -> token.
var token_by_peer: Dictionary = {}

## Token lama yang DICADANGKAN per slot setelah reserve_disconnect():
## slotnya kosong tetapi pemilik lamanya dapat mengklaim ulang slot
## dengan token ini (matches_reserved_token()) selama reservasi
## belum dibersihkan (clear_reserved()) atau diambil pendatang baru
## lewat join() yang menghapus reservasi slot tersebut.
var reserved_token_by_slot: Dictionary = {}

## Penghitung token per instance lobby (deterministik dalam satu
## proses); naik pada setiap issue_token() yang berhasil.
var _token_counter: int = 0


## Daftarkan peer_id ke slot bebas terendah (1 lalu 2).
## Mengembalikan 1 atau 2 bila mendapat slot, 0 bila peer_id tidak
## sah (<= 0), atau 0 bila lobby sudah penuh. Join ulang dengan
## peer_id yang sudah terdaftar bersifat idempotent: slot yang sama
## dikembalikan dan tidak ada slot baru yang terpakai. Bila slot
## bebas yang diambil masih memiliki token cadangan dari
## reserve_disconnect(), reservasi itu dihapus: pendatang baru
## menggantikan pemilik lama (token barunya diterbitkan server
## lewat issue_token(), bukan token cadangan lama).
func join(peer_id: int) -> int:
	if peer_id <= 0:
		return 0
	if _peer_to_slot.has(peer_id):
		return int(_peer_to_slot[peer_id])
	var slot := 0
	if not _slot_to_peer.has(1):
		slot = 1
	elif not _slot_to_peer.has(2):
		slot = 2
	else:
		return 0
	reserved_token_by_slot.erase(slot)
	token_by_slot.erase(slot)
	_peer_to_slot[peer_id] = slot
	_slot_to_peer[slot] = peer_id
	return slot


## Daftarkan peer_id ke slot tertentu (1 atau 2) dan kembalikan true
## hanya bila peer itu kini menempati slot yang diminta. Dipakai mode
## assignment backend: server_main memverifikasi hash token gabung
## dulu, baru memanggil ini dengan slot yang cocok. Penolakan tanpa
## mutasi apa pun bila: peer_id <= 0, slot di luar 1/2, slot sudah
## diisi peer lain, atau peer sudah terdaftar di slot lain. Pilihan
## idempoten yang disengaja: join_as dengan peer dan slot yang sama
## dua kali mengembalikan true (peer sudah menempati slot itu,
## sama seperti join() ulang yang idempotent). Bila slot bebas yang
## diambil masih memiliki token cadangan, reservasi dan token slot
## lama dihapus seperti pada join().
func join_as(peer_id: int, slot: int) -> bool:
	if peer_id <= 0:
		return false
	if slot != 1 and slot != 2:
		return false
	if _peer_to_slot.has(peer_id):
		return int(_peer_to_slot[peer_id]) == slot
	if _slot_to_peer.has(slot):
		return false
	reserved_token_by_slot.erase(slot)
	token_by_slot.erase(slot)
	_peer_to_slot[peer_id] = slot
	_slot_to_peer[slot] = peer_id
	return true


## Lepaskan slot milik peer_id sepenuhnya (tanpa reservasi token:
## token peer dan cadangan slotnya ikut dibersihkan). Peer yang
## tidak terdaftar diabaikan tanpa mengubah apa pun, sehingga
## disconnect ganda aman. Reservasi token hanya dibuat lewat
## reserve_disconnect(), bukan lewat leave().
func leave(peer_id: int) -> void:
	if not _peer_to_slot.has(peer_id):
		return
	var slot := int(_peer_to_slot[peer_id])
	_peer_to_slot.erase(peer_id)
	_slot_to_peer.erase(slot)
	token_by_peer.erase(peer_id)
	token_by_slot.erase(slot)
	reserved_token_by_slot.erase(slot)


## Terbitkan token reconnect baru untuk peer yang sudah terdaftar
## di lobby: token berbentuk "slot<slot>-<counter>" dengan counter
## naik per instance lobby (deterministik dalam satu proses),
## disimpan di token_by_slot[slot] dan token_by_peer[peer_id].
## Peer yang tidak terdaftar mendapat "" dan tidak ada state yang
## berubah. Pemakaian: server menerbitkan token ini saat peer
## mendapat slot dan mengirimkannya ke klien untuk disimpan dan
## diserahkan kembali saat reconnect.
func issue_token(peer_id: int) -> String:
	var slot := player_of(peer_id)
	if slot == 0:
		return ""
	_token_counter += 1
	var token := "slot%d-%d" % [slot, _token_counter]
	token_by_slot[slot] = token
	token_by_peer[peer_id] = token
	return token


## Cadangkan slot peer yang pergi di tengah pertandingan: peer
## dilepas dari pemetaan (player_of(peer) menjadi 0, peer_of(slot)
## menjadi 0) tetapi token terakhirnya disimpan di
## reserved_token_by_slot[slot] agar pemilik lama dapat mengklaim
## ulang slot itu dengan token yang sama. Peer yang tidak
## terdaftar diabaikan tanpa mengubah apa pun. Bila peer belum
## pernah diterbitkan token, tidak ada reservasi yang dibuat.
func reserve_disconnect(peer_id: int) -> void:
	if not _peer_to_slot.has(peer_id):
		return
	var slot := int(_peer_to_slot[peer_id])
	var token := str(token_by_peer.get(peer_id, token_by_slot.get(slot, "")))
	_peer_to_slot.erase(peer_id)
	_slot_to_peer.erase(slot)
	token_by_peer.erase(peer_id)
	token_by_slot.erase(slot)
	if token != "":
		reserved_token_by_slot[slot] = token
	else:
		reserved_token_by_slot.erase(slot)


## True bila token cocok persis dengan token cadangan pada slot
## (1 atau 2). Token kosong, slot di luar 1/2, dan slot tanpa
## reservasi selalu false.
func matches_reserved_token(slot: int, token: String) -> bool:
	if slot != 1 and slot != 2:
		return false
	if token == "":
		return false
	return str(reserved_token_by_slot.get(slot, "")) == token


## Hapus reservasi token pada slot (dipakai sesudah reclaim yang
## cocok maupun saat slot diisi pendatang baru). Token terkini
## penghuni slot (token_by_slot/token_by_peer) tidak disentuh,
## sehingga token kandidat baru penghuni slot tetap berlaku dan
## dapat dicadangkan lewat reserve_disconnect() berikutnya.
func clear_reserved(slot: int) -> void:
	reserved_token_by_slot.erase(slot)


## Slot pemain milik peer_id, atau 0 bila tidak terdaftar.
func player_of(peer_id: int) -> int:
	return int(_peer_to_slot.get(peer_id, 0))


## peer_id milik slot pemain, atau 0 bila slot tidak terisi/sah.
func peer_of(player: int) -> int:
	if player != 1 and player != 2:
		return 0
	return int(_slot_to_peer.get(player, 0))


## True bila kedua slot (1 dan 2) sudah terisi.
func is_full() -> bool:
	return _slot_to_peer.has(1) and _slot_to_peer.has(2)


## True bila kedua pemain sudah terhubung (kedua slot terisi).
func both_connected() -> bool:
	return is_full()


## Kosongkan semua pemetaan peer/slot beserta token dan reservasi
## tokennya. Penghitung token TIDAK di-reset (tetap naik per
## instance lobby) agar token lama tidak diterbitkan ulang.
func reset() -> void:
	_peer_to_slot.clear()
	_slot_to_peer.clear()
	token_by_slot.clear()
	token_by_peer.clear()
	reserved_token_by_slot.clear()
