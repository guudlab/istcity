extends GutTest
## BuildInfoLabel parsing and formatting.


func test_missing_file_is_dev() -> void:
	assert_eq(BuildInfoLabel.read_commit("user://does_not_exist.json"), "dev")


func test_reads_short_commit() -> void:
	var path := "user://test_build_info.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string('{"commit": "d1106009abcdef"}')
	f.close()
	assert_eq(BuildInfoLabel.read_commit(path), "d110600")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_invalid_json_is_dev() -> void:
	var path := "user://test_build_info_bad.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("not json")
	f.close()
	assert_eq(BuildInfoLabel.read_commit(path), "dev")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_format() -> void:
	assert_eq(BuildInfoLabel.format_info("0.1.0", "abc1234"), "iCityLive 0.1.0 (abc1234)")
