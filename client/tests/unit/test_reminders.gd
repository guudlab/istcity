extends GutTest
## Phase 7 phone reminders (architecture §20.5): ReminderPlanner (quiet hours, at most
## three, switches, streak time), ReminderSettings, PhoneNotifications against a test
## double of the plugin singleton, and the Ayarlar → Bildirimler section.

const CFG := "user://test_reminders.cfg"
## 2026-12-16 12:00 Istanbul (09:00 UTC).
const NOON := 1_797_411_600


## Stands in for the native NotificationSchedulerPlugin singleton.
class MockPlugin:
	extends Object
	signal post_notifications_permission_granted(permission_name: String)
	signal post_notifications_permission_denied(permission_name: String)
	var permitted: bool = true
	var requested: int = 0
	var scheduled: Array = []
	var cancelled: Array = []

	func initialize() -> void:
		pass

	func has_post_notifications_permission() -> bool:
		return permitted

	func request_post_notifications_permission() -> int:
		requested += 1
		return OK

	func schedule(d: Dictionary) -> int:
		scheduled.append(d)
		return OK

	func cancel(id: int) -> int:
		cancelled.append(id)
		return OK


var _plugins: Array = []


func after_each() -> void:
	UiFx.reduce_motion = false
	for p: Object in _plugins:
		p.free()
	_plugins.clear()
	if FileAccess.file_exists(CFG):
		DirAccess.remove_absolute(CFG)


func _phone(permitted: bool = true) -> PhoneNotifications:
	var m := MockPlugin.new()
	m.permitted = permitted
	_plugins.append(m)
	var p := PhoneNotifications.new()
	p.plugin = m
	p.settings_path = CFG
	p.settings = ReminderSettings.new()
	add_child_autofree(p)
	return p


func test_istanbul_day_and_quiet_hours() -> void:
	assert_eq(Time.get_datetime_string_from_unix_time(NOON + 3 * 3600), "2026-12-16T12:00:00", "test clock is noon Istanbul")
	var start: int = ReminderPlanner.istanbul_day_start(NOON)
	assert_eq(NOON - start, 12 * 3600)
	assert_eq(ReminderPlanner.out_of_quiet(NOON), NOON, "noon stays")
	assert_eq(ReminderPlanner.out_of_quiet(start + 23 * 3600 + 30 * 60), start + 86400 + 9 * 3600, "23:30 → 09:00 next day")
	assert_eq(ReminderPlanner.out_of_quiet(start + 2 * 3600), start + 9 * 3600, "02:00 → 09:00 same day")
	assert_eq(ReminderPlanner.out_of_quiet(start + 22 * 3600 + 59 * 60), start + 22 * 3600 + 59 * 60)


func test_streak_time() -> void:
	var start: int = ReminderPlanner.istanbul_day_start(NOON)
	assert_eq(ReminderPlanner.streak_time(NOON, 1, false), 0, "a one-day streak has nothing to lose")
	assert_eq(ReminderPlanner.streak_time(NOON, 3, false), start + 20 * 3600, "unclaimed: tonight 20:00")
	assert_eq(ReminderPlanner.streak_time(NOON, 3, true), start + 86400 + 20 * 3600, "claimed: tomorrow 20:00")
	assert_eq(ReminderPlanner.streak_time(start + 21 * 3600, 3, false), 0, "past 20:00 and unclaimed: too late tonight")


func test_plan_orders_skips_and_respects_switches() -> void:
	var start: int = ReminderPlanner.istanbul_day_start(NOON)
	var snap := {"now": NOON, "full_at": NOON + 2 * 3600, "next_event_at": NOON + 30 * 60, "streak_current": 4, "streak_claimed_today": false}
	var p: Array[Dictionary] = ReminderPlanner.plan(snap)
	assert_eq(p.map(func(r: Dictionary) -> String: return str(r["kind"])), ["event_ready", "income_full", "streak"])
	assert_eq(int(p[0]["delay"]), 30 * 60)
	assert_eq(int(p[2]["at"]), start + 20 * 3600)
	assert_eq(int(p[1]["id"]), 701)
	assert_eq(str(p[1]["title"]), "Kasan doldu")
	var off: Array[Dictionary] = ReminderPlanner.plan(snap, {"event_ready": false})
	assert_eq(off.size(), 2, "switched-off kind is left out")
	var past := {"now": NOON, "full_at": NOON - 10, "next_event_at": NOON + 30, "streak_current": 0}
	assert_eq(ReminderPlanner.plan(past).size(), 0, "full already, event due now, no streak")
	var night := {"now": NOON, "full_at": start + 23 * 3600 + 600}
	assert_eq(int(ReminderPlanner.plan(night)[0]["at"]), start + 86400 + 9 * 3600, "quiet hours move to 09:00")


func test_snapshot_from_answers() -> void:
	var s: Dictionary = ReminderPlanner.snapshot(NOON, NOON + 60, {"streak": {"current": 3, "claimed_today": true}, "next_event_at": "2026-12-16T10:00:00Z"})
	assert_eq(int(s["next_event_at"]), NOON + 3600)
	assert_eq(int(s["streak_current"]), 3)
	assert_true(bool(s["streak_claimed_today"]))
	var empty: Dictionary = ReminderPlanner.snapshot(NOON, 0, {"next_event_at": null})
	assert_eq(int(empty["next_event_at"]), 0)
	assert_eq(int(empty["streak_current"]), 0)


func test_settings_round_trip() -> void:
	var s := ReminderSettings.new()
	assert_true(s.is_on("streak"), "on by default")
	s.enabled["streak"] = false
	s.asked = true
	s.save(CFG)
	var l := ReminderSettings.load_from(CFG)
	assert_false(l.is_on("streak"))
	assert_true(l.is_on("income_full"))
	assert_true(l.asked)


func test_phone_without_plugin_is_a_no_op() -> void:
	var p := PhoneNotifications.new()
	p.settings_path = CFG
	add_child_autofree(p)
	assert_false(p.available(), "no plugin in the editor or CI")
	assert_eq(p.replan({"now": NOON, "full_at": NOON + 3600}).size(), 0)
	assert_false(p.ask_permission_once())
	assert_false(p.send_test())


func test_phone_schedules_and_cancels() -> void:
	var p := _phone()
	var m: MockPlugin = p.plugin
	var plan: Array[Dictionary] = p.replan({"now": NOON, "full_at": NOON + 3600, "next_event_at": NOON + 600})
	assert_eq(plan.size(), 2)
	assert_eq(m.cancelled.size(), 3, "old plan cancelled first")
	assert_eq(m.scheduled.size(), 2)
	assert_eq(int(m.scheduled[0]["notification_id"]), 702)
	assert_eq(int(m.scheduled[0]["delay"]), 600)
	assert_eq(str(m.scheduled[1]["content"]), ReminderPlanner.TEXTS["income_full"][1])
	p.cancel_all()
	assert_eq(m.cancelled.size(), 6)
	assert_eq(p.planned.size(), 0)
	assert_true(p.send_test())
	assert_eq(int(m.scheduled[2]["notification_id"]), PhoneNotifications.TEST_ID)


func test_permission_asked_once() -> void:
	var p := _phone(false)
	var m: MockPlugin = p.plugin
	assert_eq(p.replan({"now": NOON, "full_at": NOON + 3600}).size(), 0, "nothing without permission")
	assert_true(p.ask_permission_once())
	assert_false(p.ask_permission_once(), "only once")
	assert_eq(m.requested, 1)
	assert_true(ReminderSettings.load_from(CFG).asked, "remembered")
	watch_signals(p)
	m.post_notifications_permission_granted.emit("notifications")
	assert_signal_emitted_with_parameters(p, "permission_answered", [true])


func test_settings_page_section() -> void:
	UiFx.reduce_motion = true
	var none := SettingsPage.new()
	add_child_autofree(none)
	none.build()
	assert_null(none.find_child("Notify_streak", true, false), "hidden without the plugin")
	var p := _phone()
	var page := SettingsPage.new()
	page.phone = p
	add_child_autofree(page)
	page.build()
	var row: Control = page.find_child("Notify_streak", true, false)
	assert_not_null(row)
	var sw := row.find_child("Switch", true, false) as CheckButton
	assert_true(sw.button_pressed)
	sw.button_pressed = false
	assert_false(p.settings.is_on("streak"))
	assert_false(ReminderSettings.load_from(CFG).is_on("streak"), "saved")
	var test := page.find_child("NotifyTest", true, false) as Button
	test.pressed.emit()
	assert_eq((p.plugin as MockPlugin).scheduled.size(), 1, "test notification scheduled")
