class_name AuthSession
extends RefCounted
## A Supabase Auth session (TECHNICAL_ARCHITECTURE.md §14.8). Pure data: building
## from an Auth response, expiry maths and save/load as a Dictionary.

## Refresh this many seconds before the access token expires.
const REFRESH_MARGIN_S: int = 120

var access_token: String = ""
var refresh_token: String = ""
## Unix seconds when [member access_token] expires.
var expires_at: int = 0
var user_id: String = ""
var is_anonymous: bool = true
var email: String = ""


## True when there is a refresh token to continue from.
func is_valid() -> bool:
	return not refresh_token.is_empty() and not user_id.is_empty()


## True when the access token is missing or expires within [constant REFRESH_MARGIN_S].
func needs_refresh(now_unix: int) -> bool:
	return access_token.is_empty() or now_unix >= expires_at - REFRESH_MARGIN_S


## Builds a session from a Supabase Auth token response; null when it lacks tokens or a user id.
static func from_auth_response(data: Variant, now_unix: int) -> AuthSession:
	if not (data is Dictionary):
		return null
	var d: Dictionary = data
	var s := AuthSession.new()
	s.access_token = str(d.get("access_token", ""))
	s.refresh_token = str(d.get("refresh_token", ""))
	if d.has("expires_at"):
		s.expires_at = int(d["expires_at"])
	else:
		s.expires_at = now_unix + int(d.get("expires_in", 0))
	var user: Variant = d.get("user")
	if user is Dictionary:
		var u: Dictionary = user
		s.user_id = str(u.get("id", ""))
		s.is_anonymous = bool(u.get("is_anonymous", false))
		s.email = str(u.get("email", "")) if u.get("email") != null else ""
	if s.access_token.is_empty() or s.refresh_token.is_empty() or s.user_id.is_empty():
		return null
	return s


## For saving; the access token is kept too so a restart within its lifetime needs no refresh.
func to_dict() -> Dictionary:
	return {
		"access_token": access_token, "refresh_token": refresh_token, "expires_at": expires_at,
		"user_id": user_id, "is_anonymous": is_anonymous, "email": email,
	}


## Restores a saved session; null when it is incomplete.
static func from_dict(d: Dictionary) -> AuthSession:
	var s := AuthSession.new()
	s.access_token = str(d.get("access_token", ""))
	s.refresh_token = str(d.get("refresh_token", ""))
	s.expires_at = int(d.get("expires_at", 0))
	s.user_id = str(d.get("user_id", ""))
	s.is_anonymous = bool(d.get("is_anonymous", true))
	s.email = str(d.get("email", ""))
	return s if s.is_valid() else null
