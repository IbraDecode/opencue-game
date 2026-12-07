class_name EightBallRules
extends RefCounted
## Aturan 8-ball OpenCue (modul logika murni, tanpa scene/UI).
##
## Varian yang diimplementasikan (disederhanakan & deterministik untuk
## Phase 2; variasi WPA penuh menyusul bila didokumentasikan):
##  - Meja terbuka sampai ada bola grup yang masuk secara legal
##    (tanpa foul). Grup ditentukan bola grup pertama yang masuk
##    mengikuti urutan pocketed_ids.
##  - Foul: scratch, tidak menyentuh bola, bola pertama ilegal
##    (termasuk bola 8 di meja terbuka), atau kontak tanpa rail
##    sesudahnya dan tanpa bola masuk.
##  - Bola yang masuk saat foul tetap dihitung masuk (tidak di-spot),
##    tetapi grup tidak terbentuk pada tembakan foul.
##  - Bola 8 pada break (tanpa foul): ditempatkan ulang (respot).
##  - Bola 8 masuk sebelum grup habis = kalah. Bola 8 masuk legal
##    setelah grup habis tanpa foul = menang.
##  - Tembakan sah yang memasukkan bola sendiri = lanjut giliran.
## ID bola: 0 = cue, 1-7 solid, 8 = delapan, 9-15 stripe.

var current_player: int = 1
var groups_assigned: bool = false
var group_of_player: Dictionary = {1: "", 2: ""}
var pocketed: Dictionary = {}
var game_over: bool = false
var winner_player: int = 0


func _init() -> void:
	reset()


func reset() -> void:
	current_player = 1
	groups_assigned = false
	group_of_player = {1: "", 2: ""}
	pocketed = {}
	for id in range(1, 16):
		pocketed[id] = false
	game_over = false
	winner_player = 0


static func ball_group(ball_id: int) -> String:
	if ball_id >= 1 and ball_id <= 7:
		return "solid"
	if ball_id == 8:
		return "eight"
	if ball_id >= 9 and ball_id <= 15:
		return "stripe"
	return "cue"


func group_of(player_id: int) -> String:
	return str(group_of_player.get(player_id, ""))


func remaining_group(group: String) -> Array:
	var out: Array = []
	for id in range(1, 16):
		if ball_group(id) == group and not bool(pocketed.get(id, false)):
			out.append(id)
	return out


## Bola yang boleh menjadi kontak pertama yang legal bagi pemain aktif.
func legal_targets() -> Array:
	if game_over:
		return []
	if not groups_assigned:
		var out: Array = []
		for id in range(1, 16):
			if id != 8 and not bool(pocketed.get(id, false)):
				out.append(id)
		return out
	var mine := remaining_group(group_of(current_player))
	if not mine.is_empty():
		return mine
	if not bool(pocketed.get(8, false)):
		return [8]
	return []


## Nilai satu tembakan. summary dari gameplay:
##   pocketed_ids: Array[int] urut waktu masuk (tanpa cue)
##   cue_pocketed: bool, first_hit_id: int (0 = tidak ada kontak)
##   rail_after_contact: bool, is_break: bool
## Mengembalikan Dictionary hasil dan MEMUTAKHIRKAN state pertandingan.
func evaluate_shot(summary: Dictionary) -> Dictionary:
	var shooter := current_player
	var opponent := 3 - shooter
	var was_assigned := groups_assigned
	var was_on_eight := was_assigned and remaining_group(group_of(shooter)).is_empty()
	var legal := legal_targets()

	var pocketed_ids: Array = []
	for pid in summary.get("pocketed_ids", []):
		pocketed_ids.append(int(pid))
	var cue_pocketed := bool(summary.get("cue_pocketed", false))
	var first_hit := int(summary.get("first_hit_id", 0))
	var is_break := bool(summary.get("is_break", false))

	var reasons: Array[String] = []
	if cue_pocketed:
		reasons.append("bola putih masuk kantong (scratch)")
	if first_hit == 0:
		reasons.append("tidak ada bola objek yang terkena")
	elif not legal.has(first_hit):
		reasons.append("bola pertama bukan target legal")
	if first_hit != 0 and pocketed_ids.is_empty() \
			and not bool(summary.get("rail_after_contact", false)):
		reasons.append("tidak ada rel setelah kontak dan tidak ada bola masuk")

	var foul := not reasons.is_empty()
	var eight_in := pocketed_ids.has(8)
	var respot_eight := eight_in and is_break and not foul

	for pid in pocketed_ids:
		if respot_eight and int(pid) == 8:
			continue
		pocketed[int(pid)] = true

	var assigned_now := false
	if not was_assigned and not foul:
		for pid in pocketed_ids:
			var g := ball_group(int(pid))
			if g == "solid" or g == "stripe":
				group_of_player[shooter] = g
				group_of_player[opponent] = "stripe" if g == "solid" else "solid"
				groups_assigned = true
				assigned_now = true
				break

	var own_pocketed := 0
	if groups_assigned and not foul:
		for pid in pocketed_ids:
			if ball_group(int(pid)) == group_of(shooter):
				own_pocketed += 1

	var winner := 0
	var over := false
	if eight_in and not respot_eight:
		over = true
		winner = shooter if (was_on_eight and not foul) else opponent

	var next_player := shooter
	var ball_in_hand := false
	if over:
		next_player = winner
	elif foul:
		next_player = opponent
		ball_in_hand = true
	elif own_pocketed > 0:
		next_player = shooter
	else:
		next_player = opponent

	current_player = next_player
	if over:
		game_over = true
		winner_player = winner

	var messages: Array[String] = []
	if respot_eight:
		messages.append("Bola 8 masuk saat break: ditempatkan ulang.")
	if assigned_now:
		messages.append("Grup terbentuk: Pemain 1=%s, Pemain 2=%s."
			% [group_of_player.get(1, ""), group_of_player.get(2, "")])
	if foul:
		messages.append("Pelanggaran: " + "; ".join(reasons) + ".")
	if over:
		messages.append("Pemain %d memenangkan pertandingan." % winner)
	elif ball_in_hand:
		messages.append("Giliran Pemain %d dengan bola di tangan." % next_player)
	elif next_player == shooter and not foul:
		messages.append("Pemain %d lanjut." % shooter)
	else:
		messages.append("Giliran Pemain %d." % next_player)

	return {
		"shooter": shooter,
		"foul": foul,
		"foul_reasons": reasons,
		"assigned_now": assigned_now,
		"respot_eight": respot_eight,
		"own_pocketed": own_pocketed,
		"next_player": next_player,
		"ball_in_hand": ball_in_hand,
		"game_over": over,
		"winner": winner,
		"message": "\n".join(messages),
	}
