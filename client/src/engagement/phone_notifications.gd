class_name PhoneNotifications
extends Node
## Local phone reminders (architecture §20.5) through the Notification Scheduler plugin
## (client/addons/NotificationSchedulerPlugin, ios/plugins). When the app goes to the
## background it schedules what [ReminderPlanner] plans; when it comes back it cancels
## them. Where the plugin's singleton is missing (editor, CI, desktop) everything is a
## no-op. Nothing here touches money or the server.

## Name of the native singleton the iOS plugin registers.
const SINGLETON: String = "NotificationSchedulerPlugin"
## Android channel (iOS ignores it).
const CHANNEL: String = "reminders"
## Id of the "Bildirim testi" notification (Ayarlar), outside the planner's ids.
const TEST_ID: int = 709
const TEST_DELAY_S: int = 10

## Emitted when the system answers the permission prompt.
signal permission_answered(granted: bool)

var settings: ReminderSettings
var settings_path: String = ReminderSettings.PATH
## The plugin singleton (or a test double); null = no-op.
var plugin: Object
## What was scheduled last (for tests and the debug line).
var planned: Array[Dictionary] = []


func _ready() -> void:
	if settings == null:
		settings = ReminderSettings.load_from(settings_path)
	if plugin == null and Engine.has_singleton(SINGLETON):
		plugin = Engine.get_singleton(SINGLETON)
	if plugin == null:
		return
	for sig: String in ["post_notifications_permission_granted", "post_notifications_permission_denied"]:
		if plugin.has_signal(sig):
			plugin.connect(sig, _on_permission.bind(sig.ends_with("granted")))
	plugin.call("initialize")


## True when the plugin is there (an iPhone build with the plugin enabled).
func available() -> bool:
	return plugin != null


## True when the system allows this app to show notifications.
func permitted() -> bool:
	return available() and bool(plugin.call("has_post_notifications_permission"))


## Shows the system permission prompt once (after the first streak claim or business,
## §20.5). Returns true when the prompt was shown now, so the caller can say why.
func ask_permission_once() -> bool:
	if not available() or settings.asked:
		return false
	settings.asked = true
	settings.save(settings_path)
	if permitted():
		return false
	plugin.call("request_post_notifications_permission")
	return true


## Cancels the old reminders and schedules the new plan for [param snap] (see
## [method ReminderPlanner.plan]). Returns what was scheduled.
func replan(snap: Dictionary) -> Array[Dictionary]:
	cancel_all()
	if not permitted():
		return planned
	planned = ReminderPlanner.plan(snap, settings.enabled)
	for r: Dictionary in planned:
		plugin.call("schedule", payload(int(r["id"]), str(r["title"]), str(r["body"]), int(r["delay"])))
	return planned


## Cancels every reminder this app may have scheduled.
func cancel_all() -> void:
	planned = []
	if not available():
		return
	for id: int in ReminderPlanner.IDS.values():
		plugin.call("cancel", id)


## "Bildirim testi": one notification in [constant TEST_DELAY_S] seconds. Returns false
## when there is no plugin or no permission.
func send_test() -> bool:
	if not permitted():
		return false
	plugin.call("schedule", payload(TEST_ID, "iCityLive", "Bildirimler çalışıyor.", TEST_DELAY_S))
	return true


## The dictionary the plugin's schedule() takes (its NotificationData raw keys).
static func payload(id: int, title: String, body: String, delay_s: int) -> Dictionary:
	return {"notification_id": id, "channel_id": CHANNEL, "title": title, "content": body,
		"small_icon_name": "ic_default_notification", "delay": maxi(1, delay_s)}


func _on_permission(_name: String, granted: bool) -> void:
	permission_answered.emit(granted)
