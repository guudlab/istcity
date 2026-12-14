class_name BackendConfig
extends RefCounted
## Where the game server lives (TECHNICAL_ARCHITECTURE.md §14.8). CI writes
## res://backend.json from the repository variables SUPABASE_URL and
## SUPABASE_PUBLISHABLE_KEY; without it the game runs offline exactly as before.
## The publishable key is public by design: it cannot read any game table (§14.3).

const PATH: String = "res://backend.json"

var supabase_url: String = ""
var publishable_key: String = ""


## True when both values are present and the URL is https.
func is_configured() -> bool:
	return supabase_url.begins_with("https://") and not publishable_key.is_empty()


## Base URL of the game API (the `api` Edge Function), e.g. https://x.supabase.co/functions/v1/api.
func api_base() -> String:
	return supabase_url + "/functions/v1/api"


## Base URL of Supabase Auth.
func auth_base() -> String:
	return supabase_url + "/auth/v1"


## Reads [param path]; returns an unconfigured config when it is missing or invalid.
static func load_from(path: String = PATH) -> BackendConfig:
	var c := BackendConfig.new()
	if not FileAccess.file_exists(path):
		return c
	return BackendConfig.from_json_text(FileAccess.get_file_as_string(path))


## Parses the JSON text {"supabase_url": ..., "publishable_key": ...}.
static func from_json_text(text: String) -> BackendConfig:
	var c := BackendConfig.new()
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return c
	var d: Dictionary = json.data
	c.supabase_url = str(d.get("supabase_url", "")).strip_edges().trim_suffix("/")
	c.publishable_key = str(d.get("publishable_key", "")).strip_edges()
	return c
