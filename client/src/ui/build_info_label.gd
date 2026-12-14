extends Label
class_name BuildInfoLabel
## Shows app version and build commit so testers can tell which build they run.
##
## CI writes res://build_info.json before exporting; local runs show "dev".

const BUILD_INFO_PATH: String = "res://build_info.json"


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	text = BuildInfoLabel.format_info(
		str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
		BuildInfoLabel.read_commit(BUILD_INFO_PATH))


## Returns the short commit from a build_info.json file, or "dev" if absent/invalid.
static func read_commit(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "dev"
	var json := JSON.new()  # instance parse: no engine error on bad input
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return "dev"
	var data: Variant = json.data
	if data is Dictionary and (data as Dictionary).has("commit"):
		return str((data as Dictionary)["commit"]).left(7)
	return "dev"


## Formats the label text, e.g. "iCityLive 0.1.0 (abc1234)".
static func format_info(version: String, commit: String) -> String:
	return "iCityLive %s (%s)" % [version, commit]
