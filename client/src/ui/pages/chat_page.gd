class_name ChatPage
extends UiPage
## "Sohbet" (all-screens mockup): Tümü / Mahalle / Özel / Lonca. Chat needs a
## moderated message service (Phase 6); until then the page says so. No invented
## conversations.


func _init() -> void:
	page_id = "chat"
	title = "Sohbet"


func build() -> void:
	body.add_child(UiKit.segmented(["Tümü", "Mahalle", "Özel", "Lonca"], func(_i: int) -> void: pass))
	body.add_child(UiKit.empty_state("message_01", "Sohbet yakında",
		"Mahalle sohbeti, özel mesajlar ve loncalar oyuncular arası ticaretle birlikte açılacak."))
