class_name Sfx
extends RefCounted
## One call to ask for a sound cue from anywhere (services, UiFx, pages):
## [code]Sfx.play(&"coin")[/code]. It only emits [signal EventBus.sfx_requested];
## [GameAudio] decides what plays. Safe without a scene tree or EventBus (tests,
## headless scripts): then nothing happens.


## Requests [param cue] (an id from [constant AudioCatalog.CUES]).
static func play(cue: StringName) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	var bus: Node = tree.root.get_node_or_null(^"EventBus")
	if bus != null:
		bus.emit_signal(&"sfx_requested", cue)


## Cue for a server write's result: [param ok_cue] on "ok", "error" on a refusal,
## nothing when the request never reached the server ("offline").
static func for_result(result: String, ok_cue: StringName) -> StringName:
	if result == "ok":
		return ok_cue
	if result == "offline" or result.is_empty():
		return &""
	return &"error"


## Plays [method for_result] of [param r] (a service result dictionary).
static func play_result(r: Dictionary, ok_cue: StringName) -> void:
	var cue: StringName = for_result(str(r.get("result", "")), ok_cue)
	if cue != &"":
		play(cue)
