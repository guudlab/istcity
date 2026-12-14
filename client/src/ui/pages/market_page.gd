class_name MarketPage
extends UiPage
## "Pazar" (all-screens mockup): search, Satılık / Açık artırma / Tekliflerim. Player
## listings, auctions and offers come with trading (Phase 6), so each tab shows an
## honest empty state; "Satılık" points to the map, where the server's for-sale
## buildings already carry the yellow outline.

var _content: VBoxContainer


func _init() -> void:
	page_id = "market"
	title = "Pazar"


## Empty-state text for segment [param index].
static func empty_for(index: int) -> Array:
	match index:
		1:
			return ["Açık artırma yok", "Oyuncuların açık artırmaları oyuncular arası ticaretle açılacak."]
		2:
			return ["Teklifin yok", "Başka oyuncuların binalarına teklif verme oyuncular arası ticaretle gelecek."]
	return ["Oyuncu ilanları yakında", "Şimdilik satılık binalar haritada sarı çerçeveyle işaretli. Birine dokun, fiyatını gör."]


func build() -> void:
	var search := LineEdit.new()
	search.name = "Search"
	search.placeholder_text = "Sokak, bina ya da oyuncu ara"
	search.editable = false
	search.tooltip_text = "Arama oyuncu ilanlarıyla gelecek."
	search.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	search.add_theme_color_override("clear_button_color", UiTheme.SUBTLE)
	body.add_child(search)
	body.add_child(UiKit.segmented(["Satılık", "Açık artırma", "Tekliflerim"], _show))
	_content = VBoxContainer.new()
	_content.name = "Content"
	body.add_child(_content)
	_show(0)


func _show(index: int) -> void:
	UiPage.clear(_content)
	var t: Array = empty_for(index)
	var action: String = "Haritada satılıkları gör" if index == 0 else ""
	_content.add_child(UiKit.empty_state("store_01", t[0], t[1], action, func() -> void: navigate.emit("map")))
