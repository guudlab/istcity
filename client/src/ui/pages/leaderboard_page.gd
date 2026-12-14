class_name LeaderboardPage
extends UiPage
## "Sıralama" (all-screens mockup): Sultanahmet / İstanbul / Arkadaşlar by net worth.
## Rankings need a server endpoint over all wallets (later phase); until then an
## empty state. Never shows made-up players.


func _init() -> void:
	page_id = "leaderboard"
	title = "Sıralama"
	has_back = true


func build() -> void:
	body.add_child(UiKit.segmented(["Sultanahmet", "İstanbul", "Arkadaşlar"], func(_i: int) -> void: pass))
	body.add_child(UiKit.empty_state("champion", "Sıralama yakında",
		"Haftalık net değer sıralaması sunucuya eklenince burada görünecek."))
