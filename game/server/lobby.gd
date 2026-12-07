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

## Pemetaan peer_id -> slot pemain (1 atau 2).
var _peer_to_slot: Dictionary = {}

## Pemetaan slot pemain (1 atau 2) -> peer_id.
var _slot_to_peer: Dictionary = {}


## Daftarkan peer_id ke slot bebas terendah (1 lalu 2).
## Mengembalikan 1 atau 2 bila mendapat slot, 0 bila peer_id tidak
## sah (<= 0), atau 0 bila lobby sudah penuh. Join ulang dengan
## peer_id yang sudah terdaftar bersifat idempotent: slot yang sama
## dikembalikan dan tidak ada slot baru yang terpakai.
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
	_peer_to_slot[peer_id] = slot
	_slot_to_peer[slot] = peer_id
	return slot


## Lepaskan slot milik peer_id. Peer yang tidak terdaftar diabaikan
## tanpa mengubah apa pun, sehingga disconnect ganda aman.
func leave(peer_id: int) -> void:
	if not _peer_to_slot.has(peer_id):
		return
	var slot := int(_peer_to_slot[peer_id])
	_peer_to_slot.erase(peer_id)
	_slot_to_peer.erase(slot)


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


## Kosongkan semua pemetaan peer/slot.
func reset() -> void:
	_peer_to_slot.clear()
	_slot_to_peer.clear()
