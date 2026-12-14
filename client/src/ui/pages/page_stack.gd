class_name PageStack
extends RefCounted
## Which page is open (pure, unit-tested). A tab page starts a new stack; sub-pages
## (Sıralama, İlçeler, Ayarlar) stack on top and "Geri" pops them. Empty = the map.

## Pages reachable from the tab bar.
const TABS: Array[String] = ["properties", "market", "chat", "profile"]

var _ids: Array[String] = []


## Starts over with [param id] ("" = the map).
func reset(id: String) -> void:
	_ids.clear()
	if not id.is_empty():
		_ids.append(id)


## Opens [param id] on top (no duplicate when it is already on top).
func push(id: String) -> void:
	if top() != id:
		_ids.append(id)


## Closes the top page.
func pop() -> void:
	if not _ids.is_empty():
		_ids.pop_back()


func top() -> String:
	return _ids.back() if not _ids.is_empty() else ""


## The page under the top one ("" when the top page is the only one).
func below() -> String:
	return _ids[_ids.size() - 2] if _ids.size() >= 2 else ""


func is_empty() -> bool:
	return _ids.is_empty()


## The tab to highlight: the bottom of the stack, "map" when empty, "profile"
## for sub-pages opened from the map.
func tab() -> String:
	if _ids.is_empty():
		return "map"
	return _ids[0] if _ids[0] in TABS else "profile"
